//! Filters: changes to stored pixels in which each pixel depends on its neighbours.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const paint = @import("paint.zig");
const transform = @import("transform.zig");

pub const Filter = union(enum) {
    /// `radius` is the standard deviation in pixels.
    gaussian_blur: struct { radius: f32 = 4 },
    /// `angle` in degrees, counterclockwise from the right.
    motion_blur: struct { distance: f32 = 20, angle: f32 = 0 },
    /// `amount` in percent. Differences below `threshold`, in 0..255, stay as they are.
    sharpen: struct { radius: f32 = 1.5, amount: f32 = 80, threshold: f32 = 0 },
    /// `amount` in percent of the full range.
    noise: struct { amount: f32 = 10, gray: bool = true, seed: u32 = 1 },
    median: struct { radius: i32 = 2 },
    pixelate: struct { size: i32 = 12 },
    find_edges: struct {},
    /// Brightens dark areas and darkens bright ones, in percent. `radius` says how large an area is.
    shadows_highlights: struct { shadows: f32 = 35, highlights: f32 = 0, radius: f32 = 30 },
    /// Light comes from `angle`. `amount` in percent.
    emboss: struct { angle: f32 = 135, height: f32 = 2, amount: f32 = 100 },

    fn valid(self: Filter) bool {
        const in = struct {
            fn f(v: f32, lo: f32, hi: f32) bool {
                return v >= lo and v <= hi; // false for NaN
            }
        }.f;
        return switch (self) {
            .gaussian_blur => |v| in(v.radius, 0.1, 250),
            .motion_blur => |v| in(v.distance, 1, 250) and in(v.angle, -360, 360),
            .sharpen => |v| in(v.radius, 0.1, 250) and in(v.amount, 0, 500) and in(v.threshold, 0, 255),
            .shadows_highlights => |v| in(v.shadows, 0, 100) and in(v.highlights, 0, 100) and in(v.radius, 0.1, 250),
            .noise => |v| in(v.amount, 0, 100),
            .median => |v| v.radius >= 1 and v.radius <= 20,
            .pixelate => |v| v.size >= 2 and v.size <= 1000,
            .find_edges => true,
            .emboss => |v| in(v.angle, -360, 360) and in(v.height, 1, 20) and in(v.amount, 0, 500),
        };
    }

    /// How far away a pixel can matter.
    fn reach(f: Filter) i32 {
        return switch (f) {
            .gaussian_blur => |v| Box.of(v.radius).reach(),
            .motion_blur => |v| @intFromFloat(@ceil(v.distance / 2) + 1),
            .sharpen => |v| Box.of(v.radius).reach(),
            .shadows_highlights => |v| Box.of(v.radius).reach(),
            .noise => 0,
            .median => |v| v.radius,
            .pixelate => |v| v.size,
            .find_edges => 1,
            .emboss => |v| @intFromFloat(@ceil(v.height)),
        };
    }
};
pub const Kind = std.meta.Tag(Filter);

/// Color times alpha, and alpha times 255. This holds 8-bit pixels exactly, and averages correctly.
pub const Px = [4]u16;
const V = @Vector(4, u32);
const F = @Vector(4, f32);

pub fn load(c: [4]u8) Px {
    const a: u16 = c[3];
    return .{ @as(u16, c[0]) * a, @as(u16, c[1]) * a, @as(u16, c[2]) * a, a * 255 };
}

/// Straight color in 0..255 and alpha in 0..1.
fn straight(p: Px) [4]f32 {
    if (p[3] == 0) return .{ 0, 0, 0, 0 };
    const a = @as(f32, @floatFromInt(p[3])) / 255;
    return .{ @as(f32, @floatFromInt(p[0])) / a, @as(f32, @floatFromInt(p[1])) / a, @as(f32, @floatFromInt(p[2])) / a, a / 255 };
}

fn byte(v: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(v, 0, 255)));
}

/// One of three box averages that together approximate a Gaussian. The two pixels just outside the
/// box count with weight `edge`, which allows any standard deviation.
pub const Box = struct {
    half: usize,
    edge: f32,

    pub fn of(sigma: f32) Box {
        const v = sigma * sigma / 3;
        const half = @floor((@sqrt(12 * v + 1) - 1) / 2);
        const n = 2 * half + 1;
        return .{
            .half = @intFromFloat(half),
            .edge = (v * n - half * (half + 1) * n / 3) / (2 * ((half + 1) * (half + 1) - v)),
        };
    }

    pub fn reach(b: Box) i32 {
        return @intCast(3 * (b.half + 1));
    }
};

/// Averages a line three times. `line` and `spare` have the same length. Past the ends, the last pixel
/// repeats when `clamp` is set, and otherwise there is nothing.
fn blurLine(b: Box, line: []V, spare: []V, clamp: bool) void {
    const n = line.len;
    const scale: F = @splat(1 / (@as(f32, @floatFromInt(2 * b.half + 1)) + 2 * b.edge));
    const edge: F = @splat(b.edge);
    const zero: V = @splat(0);
    var from = line;
    var to = spare;
    for (0..3) |_| {
        const first: V = if (clamp) from[0] else zero;
        const last: V = if (clamp) from[n - 1] else zero;
        // Whole numbers, so that nothing accumulates along the line.
        var sum: V = first * @as(V, @splat(@intCast(b.half + 1)));
        for (0..b.half) |i| sum += if (i < n) from[i] else last;
        for (0..n) |i| {
            sum += if (i + b.half < n) from[i + b.half] else last;
            sum -= if (i > b.half) from[i - b.half - 1] else first;
            const out = (if (i > b.half) from[i - b.half - 1] else first) + (if (i + b.half + 1 < n) from[i + b.half + 1] else last);
            to[i] = @intFromFloat((@as(F, @floatFromInt(sum)) + @as(F, @floatFromInt(out)) * edge) * scale + @as(F, @splat(0.5)));
        }
        std.mem.swap([]V, &from, &to);
    }
    // Three passes leave the result in `spare`.
}

/// About how many pixels one step of longer work covers.
pub const portion = 1 << 16;

/// Moves a position in `total` rows of `width` pixels on by one step, and returns the rows to do.
pub fn advance(at: *usize, total: usize, width: usize) [2]usize {
    const from = at.*;
    at.* = @min(total, from + @max(1, portion / @max(1, width)));
    return .{ from, at.* };
}

/// Blurs a dense image in place, a few lines at a time.
pub const Blur = struct {
    px: []Px,
    w: usize,
    h: usize,
    b: Box,
    clamp: bool,
    lines: []V,
    y: usize = 0,
    x: usize = 0,

    const batch = 16;

    pub fn init(gpa: Allocator, px: []Px, w: usize, h: usize, sigma: f32, clamp: bool) !Blur {
        return .{ .px = px, .w = w, .h = h, .b = .of(sigma), .clamp = clamp, .lines = try gpa.alloc(V, @max(2 * w, (batch + 1) * h)) };
    }

    pub fn deinit(s: *Blur, gpa: Allocator) void {
        gpa.free(s.lines);
    }

    pub fn progress(s: *const Blur) f64 {
        return (ratio(s.y, s.h) + ratio(s.x, s.w)) / 2;
    }

    /// Returns whether the image is finished.
    pub fn step(s: *Blur) bool {
        const w = s.w;
        const h = s.h;
        const lines = s.lines;
        if (s.y < h) {
            const half = lines.len / 2;
            const rows = advance(&s.y, h, w);
            for (rows[0]..rows[1]) |y| {
                const row = s.px[y * w ..][0..w];
                for (lines[0..w], row) |*o, p| o.* = @as(@Vector(4, u16), p);
                blurLine(s.b, lines[0..w], lines[half..][0..w], s.clamp);
                for (row, lines[half..][0..w]) |*o, v| o.* = @as(@Vector(4, u16), @intCast(v));
            }
            return false;
        }
        // Columns are read several at a time, because neighbours in a row share a cache line.
        const x = s.x;
        const n = @min(batch, w - x);
        for (0..h) |y| for (0..n) |i| {
            lines[(i + 1) * h + y] = @as(@Vector(4, u16), s.px[y * w + x + i]);
        };
        // Each result goes where the previous column was.
        for (0..n) |i| blurLine(s.b, lines[(i + 1) * h ..][0..h], lines[i * h ..][0..h], s.clamp);
        for (0..h) |y| for (0..n) |i| {
            s.px[y * w + x + i] = @as(@Vector(4, u16), @intCast(lines[i * h + y]));
        };
        s.x += n;
        return s.x == w;
    }
};

pub fn blur(gpa: Allocator, px: []Px, w: usize, h: usize, sigma: f32, clamp: bool) !void {
    var b: Blur = try .init(gpa, px, w, h, sigma, clamp);
    defer b.deinit(gpa);
    while (!b.step()) {}
}

pub fn ratio(at: usize, of: usize) f64 {
    return if (of == 0) 1 else @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(of));
}

/// The pixels a filter reads.
const Source = struct {
    r: Rect,
    px: []Px,
    /// Whether the edge repeats outward. Otherwise everything outside is transparent.
    clamp: bool,

    /// Whether everything within `by` of a pixel is stored.
    fn holds(s: *const Source, x: i32, y: i32, by: i32) bool {
        return x - by >= s.r.x and y - by >= s.r.y and x + by < s.r.x + s.r.w and y + by < s.r.y + s.r.h;
    }

    fn index(s: *const Source, x: i32, y: i32) usize {
        return @as(usize, @intCast(y - s.r.y)) * @as(usize, @intCast(s.r.w)) + @as(usize, @intCast(x - s.r.x));
    }

    fn at(s: *const Source, x: i32, y: i32) Px {
        var i = x - s.r.x;
        var j = y - s.r.y;
        if (i < 0 or j < 0 or i >= s.r.w or j >= s.r.h) {
            if (!s.clamp) return .{ 0, 0, 0, 0 };
            i = std.math.clamp(i, 0, s.r.w - 1);
            j = std.math.clamp(j, 0, s.r.h - 1);
        }
        return s.px[@as(usize, @intCast(j)) * @as(usize, @intCast(s.r.w)) + @as(usize, @intCast(i))];
    }
};

fn grow(r: Rect, by: i32) Rect {
    return .{ .x = r.x - by, .y = r.y - by, .w = r.w + 2 * by, .h = r.h + 2 * by };
}

/// A filter at work on one layer, in steps of a few milliseconds.
pub const Run = struct {
    layer: u32,
    which: paint.Target,
    f: Filter,
    /// What changes, in the layer's own coordinates like everything else here.
    area: Rect,
    src: Source,
    stage: enum { read, prepare, write } = .read,
    /// The next row or block of the current stage.
    at: usize = 0,
    /// The next part to write.
    x: i32,
    y: i32,
    blur: ?Blur = null,
    taps: std.ArrayList(Tap) = .empty,

    /// Returns null when there is nothing to change.
    pub fn init(gpa: Allocator, d: *Document, id: u32, which: paint.Target, f: Filter) doc.Error!?Run {
        if (!f.valid()) return error.InvalidParams;
        const p = try paint.target(d, id, which);
        const n = try d.node(id);
        const canvas: Rect = .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h };
        const content = if (which == .mask) canvas else transform.content(p) orelse return null;
        const inside = canvas.intersect(content);
        const full = inside.w == canvas.w and inside.h == canvas.h;
        const spreads = f == .gaussian_blur or f == .motion_blur or f == .pixelate;
        var area = if (full or !spreads) content else grow(content, f.reach());
        if (d.selection) |*s| {
            var r = transform.content(s) orelse return null;
            r.x -= n.x;
            r.y -= n.y;
            area = area.intersect(r);
        }
        if (area.empty()) return null;
        var from = grow(area, f.reach());
        if (full) from = from.intersect(content);
        if (@as(i64, from.w) * from.h > doc.max_pixels) return error.TooLarge;
        return .{
            .layer = id,
            .which = which,
            .f = f,
            .area = area,
            .x = area.x,
            .y = area.y,
            .src = .{ .r = from, .px = try gpa.alloc(Px, @as(usize, @intCast(from.w)) * @as(usize, @intCast(from.h))), .clamp = full },
        };
    }

    pub fn deinit(r: *Run, gpa: Allocator) void {
        gpa.free(r.src.px);
        if (r.blur) |*b| b.deinit(gpa);
        r.taps.deinit(gpa);
    }

    pub fn progress(r: *const Run) f64 {
        return switch (r.stage) {
            .read => 0.05 * ratio(r.at, @intCast(r.src.r.h)),
            .prepare => 0.05 + if (r.blur) |*b| 0.75 * b.progress() else 0,
            .write => blk: {
                const from: f64 = if (r.blur != null) 0.8 else 0.05;
                break :blk from + (1 - from) * ratio(@intCast(@max(0, r.y - r.area.y)), @intCast(r.area.h));
            },
        };
    }

    /// Returns whether the filter is finished.
    pub fn step(r: *Run, gpa: Allocator, d: *Document) doc.Error!bool {
        const p = try paint.target(d, r.layer, r.which);
        const n = try d.node(r.layer);
        switch (r.stage) {
            .read => {
                try r.read(gpa, p);
                if (r.at < r.src.r.h) return false;
                r.at = 0;
                r.stage = .prepare;
            },
            .prepare => {
                if (!try r.prepare(gpa, n)) return false;
                r.stage = .write;
            },
            .write => {
                // One loop per kind, so that the kind is not looked up for every pixel.
                switch (r.f) {
                    inline else => |settings, kind| try write(kind, gpa, d, n, p, r.piece(), settings, &r.src, r.taps.items),
                }
                if (r.next()) return false;
                if (r.which == .pixels) p.trim(gpa);
                return true;
            },
        }
        return false;
    }

    fn read(r: *Run, gpa: Allocator, p: *const Plane) !void {
        const from = r.src.r;
        const w: usize = @intCast(from.w);
        const bpp: usize = p.bpp;
        const row = try gpa.alloc(u8, w * bpp);
        defer gpa.free(row);
        const rows = advance(&r.at, @intCast(from.h), w);
        for (rows[0]..rows[1]) |y| {
            p.read(.{ .x = from.x, .y = from.y + @as(i32, @intCast(y)), .w = from.w, .h = 1 }, row);
            for (r.src.px[y * w ..][0..w], 0..) |*o, x| {
                const v = row[x * bpp];
                o.* = load(if (bpp == 1) .{ v, v, v, 255 } else row[x * 4 ..][0..4].*);
                // The histogram counts straight colors.
                if (r.f == .median) {
                    const c = unload(o.*);
                    o.* = .{ c[0], c[1], c[2], c[3] };
                }
            }
        }
    }

    /// Does what has to happen before the first pixel is written. Returns whether that is all.
    fn prepare(r: *Run, gpa: Allocator, n: *const doc.Node) !bool {
        const src = &r.src;
        switch (r.f) {
            .gaussian_blur, .sharpen, .shadows_highlights => {
                const radius = switch (r.f) {
                    inline .gaussian_blur, .sharpen, .shadows_highlights => |v| v.radius,
                    else => unreachable,
                };
                if (r.blur == null) r.blur = try .init(gpa, src.px, @intCast(src.r.w), @intCast(src.r.h), radius, src.clamp);
                return r.blur.?.step();
            },
            .pixelate => |v| {
                const x0 = @divFloor(r.area.x + n.x, v.size) * v.size - n.x;
                const y0 = @divFloor(r.area.y + n.y, v.size) * v.size - n.y;
                const across: usize = @intCast(@divFloor(r.area.x + r.area.w - 1 - x0, v.size) + 1);
                const down: usize = @intCast(@divFloor(r.area.y + r.area.h - 1 - y0, v.size) + 1);
                const blocks = advance(&r.at, across * down, @intCast(v.size * v.size));
                for (blocks[0]..blocks[1]) |i|
                    even(src, .{ .x = x0 + @as(i32, @intCast(i % across)) * v.size, .y = y0 + @as(i32, @intCast(i / across)) * v.size, .w = v.size, .h = v.size });
                return blocks[1] == across * down;
            },
            .motion_blur => |v| {
                const a = std.math.degreesToRadians(v.angle);
                const count: usize = @intFromFloat(@ceil(v.distance));
                for (0..count) |i| {
                    const s = @as(f32, @floatFromInt(i)) - @as(f32, @floatFromInt(count - 1)) / 2;
                    const x: i32 = @intFromFloat(@round(s * @cos(a)));
                    const y: i32 = @intFromFloat(@round(-s * @sin(a)));
                    try r.taps.append(gpa, .{ .x = x, .y = y, .offset = @as(isize, y) * src.r.w + x });
                }
                return true;
            },
            else => return true,
        }
    }

    /// The next part to write: some rows of one tile.
    fn piece(r: *const Run) Rect {
        const rows: i32 = switch (r.f) {
            .motion_blur => |v| if (v.distance > 40) 16 else 64,
            .median => |v| if (v.radius > 4) 8 else 32,
            else => 128,
        };
        return r.area.intersect(.{
            .x = @divFloor(r.x, tile.size) * tile.size,
            .y = @divFloor(r.y, rows) * rows,
            .w = tile.size,
            .h = rows,
        });
    }

    fn next(r: *Run) bool {
        const c = r.piece();
        r.x = c.x + c.w;
        if (r.x < r.area.x + r.area.w) return true;
        r.x = r.area.x;
        r.y = c.y + c.h;
        return r.y < r.area.y + r.area.h;
    }
};

/// One sample of a motion blur, relative to the pixel.
const Tap = struct { x: i32, y: i32, offset: isize };

/// Writes the result in `r`, which lies within one tile.
fn write(comptime kind: Kind, gpa: Allocator, d: *const Document, n: *const doc.Node, p: *Plane, r: Rect, settings: anytype, src: *const Source, taps: []const Tap) !void {
    const bpp: usize = p.bpp;
    const work = try gpa.create(struct { px: [tile.size * tile.size * 4]u8, sel: [tile.size * tile.size]u8 });
    defer gpa.destroy(work);
    const count: usize = @intCast(r.w * r.h);
    p.read(r, work.px[0 .. count * bpp]);
    if (d.selection) |*s| {
        s.read(.{ .x = r.x + n.x, .y = r.y + n.y, .w = r.w, .h = r.h }, work.sel[0..count]);
        if (std.mem.allEqual(u8, work.sel[0..count], 0)) return;
    } else @memset(work.sel[0..count], 255);
    var hist: Histogram = .{};
    for (0..@intCast(r.h)) |yi| for (0..@intCast(r.w)) |xi| {
        const i = yi * @as(usize, @intCast(r.w)) + xi;
        const x = r.x + @as(i32, @intCast(xi));
        const y = r.y + @as(i32, @intCast(yi));
        if (kind == .median) hist.move(src, x, y, settings.radius, xi == 0);
        const k = work.sel[i];
        if (k == 0) continue;
        const v = work.px[i * bpp];
        const old: [4]u8 = if (bpp == 1) .{ v, v, v, 255 } else work.px[i * 4 ..][0..4].*;
        const new = result(kind, settings, src, taps, &hist, old, x, y, n.x, n.y);
        const out = if (k == 255) unload(new) else mix(load(old), new, k);
        if (bpp == 1) work.px[i] = out[0] else work.px[i * 4 ..][0..4].* = out;
    };
    try p.write(gpa, r, work.px[0 .. count * bpp]);
}

pub fn unload(p: Px) [4]u8 {
    const s = straight(p);
    return .{ byte(s[0]), byte(s[1]), byte(s[2]), byte(s[3] * 255) };
}

/// `k` of `b` and the rest of `a`.
pub fn mix(a: Px, b: Px, k: u8) [4]u8 {
    var o: Px = undefined;
    for (&o, a, b) |*q, x, y| q.* = @intCast((@as(u32, x) * (255 - k) + @as(u32, y) * k + 127) / 255);
    return unload(o);
}

/// A color with the alpha of `old`.
fn colored(c: [3]f32, old: [4]u8) Px {
    return load(.{ byte(c[0]), byte(c[1]), byte(c[2]), old[3] });
}

inline fn result(comptime kind: Kind, v: anytype, src: *const Source, taps: []const Tap, hist: *const Histogram, old: [4]u8, x: i32, y: i32, ox: i32, oy: i32) Px {
    switch (kind) {
        .gaussian_blur, .pixelate => return src.px[src.index(x, y)],
        .motion_blur => {
            const n: u32 = @intCast(taps.len);
            var sum: V = @splat(n / 2);
            if (src.holds(x, y, @intFromFloat(@ceil(v.distance / 2) + 1))) {
                const at: isize = @intCast(src.index(x, y));
                for (taps) |q| sum += @as(@Vector(4, u16), src.px[@intCast(at + q.offset)]);
            } else for (taps) |q| sum += @as(@Vector(4, u16), src.at(x + q.x, y + q.y));
            return @as(@Vector(4, u16), @intCast(sum / @as(V, @splat(n))));
        },
        .sharpen => {
            const soft = straight(src.at(x, y));
            var c: [3]f32 = undefined;
            for (&c, old[0..3], soft[0..3]) |*o, q, s| {
                const b: f32 = @floatFromInt(q);
                o.* = if (@abs(b - s) < v.threshold) b else b + (b - s) * v.amount / 100;
            }
            return colored(c, old);
        },
        .shadows_highlights => {
            const around = straight(src.at(x, y));
            const m = (0.3 * around[0] + 0.59 * around[1] + 0.11 * around[2]) / 255;
            const dark = @max(0, 1 - 2 * m);
            const bright = @max(0, 2 * m - 1);
            // Powers leave black and white as they are, and keep the order of tones.
            const up = 1 / (1 + 1.5 * dark * dark * v.shadows / 100);
            const down = 1 / (1 + 1.5 * bright * bright * v.highlights / 100);
            if (up == 1 and down == 1) return load(old);
            var c: [3]f32 = undefined;
            for (&c, old[0..3]) |*o, q| {
                const lifted = std.math.pow(f32, @as(f32, @floatFromInt(q)) / 255, up);
                o.* = 255 * (1 - std.math.pow(f32, 1 - lifted, down));
            }
            return colored(c, old);
        },
        .noise => {
            // Depends on the position in the document only, so that it repeats exactly.
            const bits = std.hash.int((@as(u64, v.seed) << 32 | @as(u32, @bitCast((y + oy) *% 65599 +% (x + ox)))));
            var c: [3]f32 = undefined;
            for (&c, old[0..3], 0..) |*o, q, i| {
                const part: u16 = @truncate(bits >> @intCast(if (v.gray) 0 else i * 16));
                o.* = @as(f32, @floatFromInt(q)) + (@as(f32, @floatFromInt(part)) / 65535 - 0.5) * 5.1 * v.amount;
            }
            return colored(c, old);
        },
        .median => return if (hist.count == 0) load(old) else colored(hist.middle(), old),
        .find_edges => {
            var c: [3]f32 = undefined;
            for (&c, 0..) |*o, i| {
                var g: [2]f32 = .{ 0, 0 };
                for ([_][4]i32{ .{ -1, -1, 1, 1 }, .{ 0, -1, 0, 2 }, .{ 1, -1, -1, 1 }, .{ -1, 0, 2, 0 }, .{ 1, 0, -2, 0 }, .{ -1, 1, 1, -1 }, .{ 0, 1, 0, -2 }, .{ 1, 1, -1, -1 } }) |q| {
                    const s = @as(f32, @floatFromInt(src.at(x + q[0], y + q[1])[i])) / 255;
                    g[0] += s * @as(f32, @floatFromInt(q[2]));
                    g[1] += s * @as(f32, @floatFromInt(q[3]));
                }
                o.* = 255 - @sqrt(g[0] * g[0] + g[1] * g[1]);
            }
            return colored(c, old);
        },
        .emboss => {
            const a = std.math.degreesToRadians(v.angle);
            const dx: i32 = @intFromFloat(@round(@cos(a) * v.height));
            const dy: i32 = @intFromFloat(@round(-@sin(a) * v.height));
            const l = gray(src.at(x - dx, y - dy)) - gray(src.at(x + dx, y + dy));
            return colored(@splat(128 + l * v.amount / 100), old);
        },
    }
}

fn gray(p: Px) f32 {
    return (0.3 * @as(f32, @floatFromInt(p[0])) + 0.59 * @as(f32, @floatFromInt(p[1])) + 0.11 * @as(f32, @floatFromInt(p[2]))) / 255;
}

/// Gives one block its average. Outside a layer that fills the canvas there is nothing to average, but
/// next to other layers the transparent surroundings count.
fn even(src: *const Source, block: Rect) void {
    const r = block.intersect(src.r);
    if (r.empty()) return;
    var sum: @Vector(4, u64) = @splat(0);
    const w: usize = @intCast(r.w);
    for (0..@intCast(r.h)) |y| for (src.px[src.index(r.x, r.y + @as(i32, @intCast(y)))..][0..w]) |q| {
        sum += @as(@Vector(4, u16), q);
    };
    const n: u64 = @intCast(if (src.clamp) r.w * r.h else block.w * block.h);
    const mean: Px = @as(@Vector(4, u16), @intCast((sum + @as(@Vector(4, u64), @splat(n / 2))) / @as(@Vector(4, u64), @splat(n))));
    for (0..@intCast(r.h)) |y| @memset(src.px[src.index(r.x, r.y + @as(i32, @intCast(y)))..][0..w], mean);
}

/// Counts of the straight colors around a pixel, updated while moving along a row. Transparent pixels
/// do not count.
const Histogram = struct {
    bins: [3][256]u16 = @splat(@splat(0)),
    count: u32 = 0,
    /// The last middle of each channel, and how many counts lie below it.
    mid: [3]usize = @splat(0),
    below: [3]u32 = @splat(0),

    fn column(h: *Histogram, src: *const Source, x: i32, y: i32, r: i32, comptime add: bool) void {
        const inside = src.holds(x, y, r);
        var j = y - r;
        while (j <= y + r) : (j += 1) {
            const c = if (inside) src.px[src.index(x, j)] else src.at(x, j);
            if (c[3] == 0) continue;
            for (0..3) |i| {
                if (add) h.bins[i][c[i]] += 1 else h.bins[i][c[i]] -= 1;
                if (c[i] < h.mid[i]) {
                    if (add) h.below[i] += 1 else h.below[i] -= 1;
                }
            }
            if (add) h.count += 1 else h.count -= 1;
        }
    }

    fn move(h: *Histogram, src: *const Source, x: i32, y: i32, r: i32, start: bool) void {
        if (!start) {
            h.column(src, x - r - 1, y, r, false);
            h.column(src, x + r, y, r, true);
        } else {
            h.* = .{};
            var i = x - r;
            while (i <= x + r) : (i += 1) h.column(src, i, y, r, true);
        }
        if (h.count == 0) return;
        const half = h.count / 2;
        for (&h.bins, &h.mid, &h.below) |*b, *m, *below| {
            while (below.* > half) {
                m.* -= 1;
                below.* -= b[m.*];
            }
            while (below.* + b[m.*] <= half) {
                below.* += b[m.*];
                m.* += 1;
            }
        }
    }

    fn middle(h: *const Histogram) [3]f32 {
        return .{ @floatFromInt(h.mid[0]), @floatFromInt(h.mid[1]), @floatFromInt(h.mid[2]) };
    }
};
