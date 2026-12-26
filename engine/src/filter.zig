//! Filters: changes to stored pixels in which each pixel depends on its neighbours.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const paint = @import("paint.zig");
const warp = @import("warp.zig");
const Color = @import("adjust.zig").Color;
const validColor = @import("adjust.zig").validColor;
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
    /// Every pixel of a square counts the same.
    box_blur: struct { radius: i32 = 4 },
    /// Averages only colors that differ by less than `threshold`, in 0..255.
    surface_blur: struct { radius: i32 = 5, threshold: f32 = 40 },
    /// Turns or zooms around a point, given in percent of the area. `amount` is in degrees, or in percent of the
    /// distance to that point.
    radial_blur: struct { way: enum { spin, zoom } = .spin, amount: f32 = 20, x: f32 = 50, y: f32 = 50 },
    /// Spreads every pixel over a disc, as a lens does. With `glow`, in percent, bright spots outshine the rest.
    lens_blur: struct { radius: i32 = 8, glow: f32 = 40 },
    /// What a blur would take away, around middle gray.
    high_pass: struct { radius: f32 = 10 },
    /// Both in percent: `strength` for lightness, `color` for specks of other colors.
    reduce_noise: struct { strength: f32 = 40, color: f32 = 60 },
    /// Like `sharpen`, but colors go at most `halo`, in 0..255, beyond those right around them.
    smart_sharpen: struct { radius: f32 = 1.5, amount: f32 = 150, halo: f32 = 4 },
    /// Turns the middle clockwise. `radius` is in percent of the area.
    twirl: struct { angle: f32 = 90, radius: f32 = 100 },
    /// Pulls inward, or outward below 0. In percent.
    pinch: struct { amount: f32 = 50 },
    /// Bends over a ball, or into a bowl below 0. In percent.
    spherize: struct { amount: f32 = 100 },
    /// `length` from one crest to the next.
    wave: struct { height: f32 = 10, length: f32 = 80, angle: f32 = 0, phase: f32 = 0 },
    ripple: struct { height: f32 = 8, length: f32 = 40 },
    /// `wrap` bends the top edge into the middle and the bottom edge around the outside, and `unwrap` undoes it.
    polar: struct { way: enum { wrap, unwrap } = .wrap },
    /// Both in percent: positive values bend straight lines inward, and darken the corners.
    lens: struct { bend: f32 = 0, vignette: f32 = 0 },
    /// Moves pixels, and those that leave come back on the other side.
    offset: struct { x: i32 = 0, y: i32 = 0 },
    /// Replaces everything by a pattern that depends on the position in the document only.
    texture: struct { kind: enum { clouds, ridges, grain } = .clouds, size: f32 = 150, detail: i32 = 6, from: Color = .{ 0, 0, 0 }, to: Color = .{ 255, 255, 255 }, seed: u32 = 1 },
    /// Dots of `size` pixels, in black or in the colors of the image.
    halftone: struct { size: f32 = 8, angle: f32 = 45, color: bool = false },
    /// Few levels for each channel, in a pattern or a mix that looks like the levels in between.
    dither: struct { levels: i32 = 2, way: enum { pattern, noise } = .pattern },
    /// The most common of `levels` lightnesses around each pixel.
    oil: struct { radius: i32 = 4, levels: i32 = 24 },
    /// Oil with dark lines along edges. `strength` in percent.
    drawn_edges: struct { radius: i32 = 2, strength: f32 = 60 },
    /// Five rows of five weights around each pixel. The sum is divided by `divisor`, and then `add` is added.
    kernel: struct { weights: [25]f32 = @as([12]f32, @splat(0)) ++ [1]f32{1} ++ @as([12]f32, @splat(0)), divisor: f32 = 1, add: f32 = 0 },
    /// Light comes from `angle`. `amount` in percent.
    emboss: struct { angle: f32 = 135, height: f32 = 2, amount: f32 = 100 },

    pub fn valid(self: Filter) bool {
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
            .box_blur => |v| v.radius >= 1 and v.radius <= 250,
            .radial_blur => |v| in(v.amount, 0, 100) and in(v.x, 0, 100) and in(v.y, 0, 100),
            .lens_blur => |v| v.radius >= 1 and v.radius <= 100 and in(v.glow, 0, 100),
            .twirl => |v| in(v.angle, -1080, 1080) and in(v.radius, 1, 200),
            .pinch => |v| in(v.amount, -100, 100),
            .spherize => |v| in(v.amount, -100, 100),
            .wave => |v| in(v.height, 0, 500) and in(v.length, 2, 5000) and in(v.angle, -360, 360) and in(v.phase, -360, 360),
            .ripple => |v| in(v.height, 0, 500) and in(v.length, 2, 5000),
            .polar => true,
            .lens => |v| in(v.bend, -100, 100) and in(v.vignette, -100, 100),
            .offset => |v| @abs(@as(i64, v.x)) <= doc.max_side and @abs(@as(i64, v.y)) <= doc.max_side,
            .texture => |v| validColor(v.from) and validColor(v.to) and in(v.size, 1, 4000) and v.detail >= 1 and v.detail <= 8,
            .halftone => |v| in(v.size, 3, 200) and in(v.angle, -360, 360),
            .dither => |v| v.levels >= 2 and v.levels <= 64,
            .oil => |v| v.radius >= 1 and v.radius <= 20 and v.levels >= 2 and v.levels <= 64,
            .drawn_edges => |v| v.radius >= 1 and v.radius <= 20 and in(v.strength, 0, 100),
            .high_pass => |v| in(v.radius, 0.1, 250),
            .reduce_noise => |v| in(v.strength, 0, 100) and in(v.color, 0, 100),
            .smart_sharpen => |v| in(v.radius, 0.1, 250) and in(v.amount, 0, 500) and in(v.halo, 0, 255),
            .kernel => |v| {
                for (v.weights) |w| if (!in(w, -1000, 1000)) return false;
                return in(@abs(v.divisor), 0.001, 100_000) and in(v.add, -255, 255);
            },
            .surface_blur => |v| v.radius >= 1 and v.radius <= 50 and in(v.threshold, 1, 255),
            .emboss => |v| in(v.angle, -360, 360) and in(v.height, 1, 20) and in(v.amount, 0, 500),
        };
    }

    /// Whether pixels next to the content change too.
    fn spreads(f: Filter) bool {
        return switch (f) {
            .gaussian_blur, .motion_blur, .pixelate, .box_blur, .lens_blur, .wave => true,
            else => false,
        };
    }

    /// Whether a pixel can depend on any other. These can also draw anywhere on the canvas.
    pub fn anywhere(f: Filter) bool {
        return switch (f) {
            .radial_blur, .twirl, .pinch, .spherize, .ripple, .polar, .lens, .offset, .texture => true,
            else => false,
        };
    }

    /// Whether neighbours are compared by their straight colors, so that those are stored.
    fn compares(f: Filter) bool {
        return switch (f) {
            .median, .surface_blur, .reduce_noise, .kernel, .oil, .drawn_edges => true,
            else => false,
        };
    }

    /// Whether it matters where the content begins and ends.
    pub fn frames(f: Filter) bool {
        return f.anywhere() or f == .wave;
    }

    /// Roughly how much longer a pixel takes than one that is only copied.
    pub fn weight(f: Filter) i64 {
        return switch (f) {
            .surface_blur => |v| @as(i64, v.radius * 2 + 1) * (v.radius * 2 + 1),
            .reduce_noise => 49,
            .kernel => 25,
            .motion_blur => |v| @intFromFloat(@ceil(v.distance)),
            .median => |v| 8 * @as(i64, v.radius) + 8,
            inline .oil, .lens_blur => |v| 4 * @as(i64, v.radius) + 8,
            .drawn_edges => |v| 4 * @as(i64, v.radius) + 16,
            .gaussian_blur, .box_blur, .sharpen, .smart_sharpen, .high_pass, .shadows_highlights => 6,
            else => 4,
        };
    }

    /// How far away a pixel can matter.
    pub fn reach(f: Filter) i32 {
        return switch (f) {
            .gaussian_blur => |v| Box.of(v.radius).reach(),
            .motion_blur => |v| @intFromFloat(@ceil(v.distance / 2) + 1),
            .sharpen => |v| Box.of(v.radius).reach(),
            .shadows_highlights => |v| Box.of(v.radius).reach(),
            .noise => 0,
            .median => |v| v.radius,
            .pixelate => |v| v.size,
            .find_edges => 1,
            .box_blur => |v| v.radius,
            .radial_blur, .twirl, .pinch, .spherize, .ripple, .polar, .lens, .offset, .texture, .halftone, .dither => 0,
            .wave => |v| @intFromFloat(@ceil(v.height) + 1),
            .oil => |v| v.radius,
            .drawn_edges => |v| v.radius,
            .high_pass => |v| Box.of(v.radius).reach(),
            .smart_sharpen => |v| @max(1, Box.of(v.radius).reach()),
            .reduce_noise => 3,
            .kernel => 2,
            .lens_blur => |v| v.radius,
            .surface_blur => |v| v.radius,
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

/// From 16 bits. The steps of a `Px` are nearly as fine, and 8-bit values give the same as in `load`.
pub fn loadWide(c: [4]u16) Px {
    const a: u64 = c[3];
    var o: Px = undefined;
    for (o[0..3], c[0..3]) |*q, v| q.* = @intCast((v * a + 257 * 257 / 2) / (257 * 257));
    o[3] = @intCast((a * 255 + 128) / 257);
    return o;
}

/// From values in 0..255 with fractions.
fn loadFine(c: [4]f32) Px {
    var o: Px = undefined;
    for (o[0..3], c[0..3]) |*q, v| q.* = @intFromFloat(@round(std.math.clamp(v, 0, 255) * c[3]));
    o[3] = @intFromFloat(@round(c[3] * 255));
    return o;
}

/// The color without its alpha, times 255 like everything else; see `Filter.compares`.
fn compared(c: [4]u16) Px {
    if (c[3] == 0) return @splat(0);
    var o: Px = undefined;
    for (&o, c) |*q, v| q.* = @intCast((@as(u32, v) * 255 + 128) / 257);
    return o;
}

fn fractions(c: [4]u16) [4]f32 {
    return .{ tile.value(c[0]), tile.value(c[1]), tile.value(c[2]), tile.value(c[3]) };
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

/// A box average that is repeated; three of them approximate a Gaussian. The two pixels just outside the
/// box count with weight `edge`, which allows any standard deviation.
pub const Box = struct {
    half: usize,
    edge: f32,
    /// An odd number.
    passes: u8 = 3,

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
        return @intCast(b.passes * (b.half + 1));
    }
};

/// Averages a line as often as the box says. `line` and `spare` have the same length. Past the ends, the last pixel
/// repeats when `clamp` is set, and otherwise there is nothing.
fn blurLine(b: Box, line: []V, spare: []V, clamp: bool) void {
    const n = line.len;
    const scale: F = @splat(1 / (@as(f32, @floatFromInt(2 * b.half + 1)) + 2 * b.edge));
    const edge: F = @splat(b.edge);
    const zero: V = @splat(0);
    var from = line;
    var to = spare;
    for (0..b.passes) |_| {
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
    // An odd number of passes leaves the result in `spare`.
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

    pub fn init(gpa: Allocator, px: []Px, w: usize, h: usize, b: Box, clamp: bool) !Blur {
        return .{ .px = px, .w = w, .h = h, .b = b, .clamp = clamp, .lines = try gpa.alloc(V, @max(2 * w, (batch + 1) * h)) };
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
    var b: Blur = try .init(gpa, px, w, h, .of(sigma), clamp);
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
    /// The same before a blur, for filters that need both.
    before: []Px = &.{},
    /// Whether the edge repeats outward. Otherwise everything outside is transparent.
    clamp: bool,

    /// The mix of the four pixels around a point, where whole numbers lie between pixels. Not rounded.
    fn sample(s: *const Source, x: f32, y: f32) F {
        const fx = @floor(x - 0.5);
        const fy = @floor(y - 0.5);
        const kx = x - 0.5 - fx;
        const ky = y - 0.5 - fy;
        const ix: i32 = @intFromFloat(std.math.clamp(fx, -1e6, 1e6));
        const iy: i32 = @intFromFloat(std.math.clamp(fy, -1e6, 1e6));
        var sum: F = @splat(0);
        for ([4]f32{ (1 - kx) * (1 - ky), kx * (1 - ky), (1 - kx) * ky, kx * ky }, 0..) |k, i| {
            if (k == 0) continue;
            const q = s.at(ix + @as(i32, @intCast(i & 1)), iy + @as(i32, @intCast(i >> 1)));
            sum += @as(F, @floatFromInt(@as(@Vector(4, u16), q))) * @as(F, @splat(k));
        }
        return sum;
    }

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

fn inFrame(r: Rect, x: i32, y: i32) bool {
    return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
}

fn rounded(v: F) Px {
    return @as(@Vector(4, u16), @intFromFloat(@min(@as(F, @splat(65025)), v + @as(F, @splat(0.5)))));
}

pub fn unite(a: Rect, b: Rect) Rect {
    const x = @min(a.x, b.x);
    const y = @min(a.y, b.y);
    return .{ .x = x, .y = y, .w = @max(a.x + a.w, b.x + b.w) - x, .h = @max(a.y + a.h, b.y + b.h) - y };
}

pub fn grow(r: Rect, by: i32) Rect {
    return .{ .x = r.x - by, .y = r.y - by, .w = r.w + 2 * by, .h = r.h + 2 * by };
}

/// A filter at work on one layer, in steps of a few milliseconds.
/// Where the filter of a list runs, in the layer's own coordinates.
pub const Place = struct {
    /// What the layer holds.
    content: Rect,
    canvas: Rect,
    /// Whether the content covers the canvas. Then its edges repeat, and nothing gets transparent there.
    full: bool,
    /// Where the layer is, for patterns that belong to the document.
    origin: [2]i32,

    /// Whether a filter does the same in both places, apart from pixels that changed.
    pub fn same(a: Place, b: Place, f: Filter) bool {
        if (a.full != b.full or !std.meta.eql(a.canvas, b.canvas) or !std.meta.eql(a.origin, b.origin)) return false;
        return !(a.full or f.frames()) or std.meta.eql(a.content, b.content);
    }
};

pub const Run = struct {
    layer: u32 = 0,
    which: paint.Target = .pixels,
    origin: [2]i32,
    f: Filter,
    /// What changes, in the layer's own coordinates like everything else here.
    area: Rect,
    /// What positions in percent refer to: the selection, or else the content on the canvas.
    frame: Rect,
    src: Source,
    stage: enum { read, prepare, write } = .read,
    /// The next row or block of the current stage.
    at: usize = 0,
    /// The next part to write.
    x: i32,
    y: i32,
    blur: ?Blur = null,
    taps: std.ArrayList(Tap) = .empty,
    /// The layer before, when its transparency has to stay.
    before: ?Plane = null,

    /// Returns null when there is nothing to change.
    pub fn init(gpa: Allocator, d: *Document, id: u32, which: paint.Target, f: Filter) doc.Error!?Run {
        if (!f.valid()) return error.InvalidParams;
        if (which == .selection) return error.InvalidParams;
        const p = try paint.target(d, id, which);
        const n = try d.node(id);
        const canvas: Rect = .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h };
        // A pattern needs nothing to start from.
        const content = if (which != .pixels or f == .texture) canvas else transform.content(p) orelse return null;
        const inside = canvas.intersect(content);
        const full = inside.w == canvas.w and inside.h == canvas.h;
        var area = if (full or !f.spreads()) content else grow(content, f.reach());
        if (f.anywhere()) area = unite(content, canvas);
        var frame = if (inside.empty()) canvas else inside;
        if (d.selection) |*s| {
            var r = transform.content(s) orelse return null;
            r.x -= n.x;
            r.y -= n.y;
            area = area.intersect(r);
            frame = r;
        }
        if (f == .offset and d.selection == null) frame = canvas;
        if (area.empty()) return null;
        var from = if (f.anywhere()) content else grow(area, f.reach());
        if (full) from = from.intersect(content);
        if (@as(i64, from.w) * from.h > doc.max_pixels) return error.TooLarge;
        return .{
            .layer = id,
            .which = which,
            .before = if (which == .pixels and n.lock_alpha) try p.clone(gpa) else null,
            .origin = .{ n.x, n.y },
            .f = f,
            .area = area,
            .frame = frame,
            .x = area.x,
            .y = area.y,
            .src = .{ .r = from, .px = try gpa.alloc(Px, @as(usize, @intCast(from.w)) * @as(usize, @intCast(from.h))), .clamp = full },
        };
    }

    /// Runs a filter of a list, for all it can change or for `part` of that. Returns null when that is nothing.
    pub fn over(gpa: Allocator, f: Filter, place: Place, part: ?Rect) doc.Error!?Run {
        const content = place.content;
        if (content.empty()) return null;
        var area = if (place.full or !f.spreads()) content else grow(content, f.reach());
        if (f == .texture or f == .offset) area = unite(content, place.canvas);
        if (part) |p| area = area.intersect(p);
        if (area.empty()) return null;
        var from = if (f.anywhere()) content else grow(area, f.reach());
        if (place.full) from = from.intersect(content);
        if (@as(i64, from.w) * from.h > doc.max_pixels) return error.TooLarge;
        return .{
            .f = f,
            .origin = place.origin,
            .area = area,
            .frame = if (f == .offset) place.canvas else content,
            .x = area.x,
            .y = area.y,
            .src = .{ .r = from, .px = try gpa.alloc(Px, @as(usize, @intCast(from.w)) * @as(usize, @intCast(from.h))), .clamp = place.full },
        };
    }

    pub fn deinit(r: *Run, gpa: Allocator) void {
        gpa.free(r.src.px);
        gpa.free(r.src.before);
        if (r.blur) |*b| b.deinit(gpa);
        r.taps.deinit(gpa);
        if (r.before) |*b| b.deinit(gpa);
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
        if (!try r.on(gpa, p, p, if (d.selection) |*s| s else null)) return false;
        if (r.before) |*b| try paint.keepAlpha(gpa, p, b, r.area);
        return true;
    }

    /// The same for any plane. Where the filter writes, `p` holds the same as `from` at the start.
    pub fn on(r: *Run, gpa: Allocator, from: *const Plane, p: *Plane, selection: ?*const Plane) doc.Error!bool {
        switch (r.stage) {
            .read => {
                try r.read(gpa, from);
                if (r.at < r.src.r.h) return false;
                r.at = 0;
                r.stage = .prepare;
            },
            .prepare => {
                if (!try r.prepare(gpa)) return false;
                r.stage = .write;
            },
            .write => {
                // One loop per kind, so that the kind is not looked up for every pixel.
                switch (r.f) {
                    inline else => |settings, kind| try write(kind, gpa, selection, r.origin, p, r.piece(), settings, &r.src, r.taps.items, r.frame),
                }
                if (r.next()) return false;
                if (p.bpp == 4) p.trim(gpa);
                return true;
            },
        }
        return false;
    }

    fn read(r: *Run, gpa: Allocator, p: *const Plane) !void {
        const from = r.src.r;
        const w: usize = @intCast(from.w);
        const bpp: usize = p.bpp;
        const row = try gpa.alloc(u16, w * bpp);
        defer gpa.free(row);
        const rows = advance(&r.at, @intCast(from.h), w);
        for (rows[0]..rows[1]) |y| {
            p.readWide(.{ .x = from.x, .y = from.y + @as(i32, @intCast(y)), .w = from.w, .h = 1 }, row);
            for (r.src.px[y * w ..][0..w], 0..) |*o, x| {
                const v = row[x * bpp];
                const c: [4]u16 = if (bpp == 1) .{ v, v, v, 65535 } else row[x * 4 ..][0..4].*;
                o.* = if (r.f.compares()) compared(c) else loadWide(c);
            }
        }
    }

    /// Does what has to happen before the first pixel is written. Returns whether that is all.
    fn prepare(r: *Run, gpa: Allocator) !bool {
        const src = &r.src;
        switch (r.f) {
            .gaussian_blur, .sharpen, .shadows_highlights, .box_blur, .high_pass, .smart_sharpen => {
                if (r.f == .smart_sharpen and src.before.len == 0) src.before = try gpa.dupe(Px, src.px);
                const box: Box = switch (r.f) {
                    inline .gaussian_blur, .sharpen, .shadows_highlights, .high_pass, .smart_sharpen => |v| .of(v.radius),
                    .box_blur => |v| .{ .half = @intCast(v.radius), .edge = 0, .passes = 1 },
                    else => unreachable,
                };
                if (r.blur == null) r.blur = try .init(gpa, src.px, @intCast(src.r.w), @intCast(src.r.h), box, src.clamp);
                return r.blur.?.step();
            },
            .pixelate => |v| {
                const x0 = @divFloor(r.area.x + r.origin[0], v.size) * v.size - r.origin[0];
                const y0 = @divFloor(r.area.y + r.origin[1], v.size) * v.size - r.origin[1];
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
            .surface_blur, .radial_blur, .lens_blur, .reduce_noise => 16,
            .oil, .drawn_edges => 16,
            .texture, .twirl, .pinch, .spherize, .ripple, .polar, .lens, .wave => 32,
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
fn write(comptime kind: Kind, gpa: Allocator, selection: ?*const Plane, origin: [2]i32, p: *Plane, r: Rect, settings: anytype, src: *const Source, taps: []const Tap, frame: Rect) !void {
    const bpp: usize = p.bpp;
    const work = try gpa.create(struct { px: [tile.size * tile.size * 4]u16, sel: [tile.size * tile.size]u8 });
    defer gpa.destroy(work);
    const count: usize = @intCast(r.w * r.h);
    p.readWide(r, work.px[0 .. count * bpp]);
    if (selection) |s| {
        s.read(.{ .x = r.x + origin[0], .y = r.y + origin[1], .w = r.w, .h = r.h }, work.sel[0..count]);
        if (std.mem.allEqual(u8, work.sel[0..count], 0)) return;
    } else @memset(work.sel[0..count], 255);
    var state: State(kind) = .{};
    for (0..@intCast(r.h)) |yi| for (0..@intCast(r.w)) |xi| {
        const i = yi * @as(usize, @intCast(r.w)) + xi;
        const x = r.x + @as(i32, @intCast(xi));
        const y = r.y + @as(i32, @intCast(yi));
        if (@hasDecl(State(kind), "move")) state.move(src, x, y, settings, xi == 0);
        const k = work.sel[i];
        if (k == 0) continue;
        const v = work.px[i * bpp];
        const was: [4]u16 = if (bpp == 1) .{ v, v, v, 65535 } else work.px[i * 4 ..][0..4].*;
        const new = result(kind, settings, src, taps, &state, fractions(was), x, y, origin[0], origin[1], frame);
        const out = if (k == 255) unloadWide(new) else mixWide(loadWide(was), new, k);
        if (bpp == 1) work.px[i] = out[0] else work.px[i * 4 ..][0..4].* = out;
    };
    try p.writeWide(gpa, r, work.px[0 .. count * bpp]);
}

pub fn unload(p: Px) [4]u8 {
    const s = straight(p);
    return .{ byte(s[0]), byte(s[1]), byte(s[2]), byte(s[3] * 255) };
}

pub fn unloadWide(p: Px) [4]u16 {
    const s = straight(p);
    return .{ tile.stored(s[0]), tile.stored(s[1]), tile.stored(s[2]), tile.stored(s[3] * 255) };
}

/// `k` of `b` and the rest of `a`.
pub fn mix(a: Px, b: Px, k: u8) [4]u8 {
    return unload(between(a, b, k));
}

pub fn mixWide(a: Px, b: Px, k: u8) [4]u16 {
    return unloadWide(between(a, b, k));
}

fn between(a: Px, b: Px, k: u8) Px {
    var o: Px = undefined;
    for (&o, a, b) |*q, x, y| q.* = @intCast((@as(u32, x) * (255 - k) + @as(u32, y) * k + 127) / 255);
    return o;
}

/// A color with the alpha of `old`.
fn colored(c: [3]f32, old: [4]f32) Px {
    return loadFine(.{ c[0], c[1], c[2], old[3] });
}

inline fn result(comptime kind: Kind, v: anytype, src: *const Source, taps: []const Tap, state: *const State(kind), old: [4]f32, x: i32, y: i32, ox: i32, oy: i32, frame: Rect) Px {
    switch (kind) {
        .gaussian_blur, .box_blur, .pixelate => return src.px[src.index(x, y)],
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
                const b = q;
                o.* = if (@abs(b - s) < v.threshold) b else b + (b - s) * v.amount / 100;
            }
            return colored(c, old);
        },
        .twirl, .pinch, .spherize, .ripple, .polar, .lens, .wave => {
            const fx = @as(f32, @floatFromInt(x)) + 0.5;
            const fy = @as(f32, @floatFromInt(y)) + 0.5;
            var out = loadFine(old);
            if ((kind == .wave or inFrame(frame, x, y)) and warp.from(kind, v, frame, fx, fy) != null) {
                // Several samples, because pixels can come from far apart.
                var sum: F = @splat(0);
                for ([4][2]f32{ .{ -0.25, -0.25 }, .{ 0.25, -0.25 }, .{ -0.25, 0.25 }, .{ 0.25, 0.25 } }) |q| {
                    const at = warp.from(kind, v, frame, fx + q[0], fy + q[1]) orelse .{ fx + q[0], fy + q[1] };
                    sum += src.sample(at[0], at[1]);
                }
                out = rounded(sum / @as(F, @splat(4)));
            }
            if (kind == .lens and v.vignette != 0) {
                const k = warp.vignette(v.vignette, frame, fx, fy);
                const c = straight(out);
                out = loadFine(.{ c[0] * k, c[1] * k, c[2] * k, c[3] * 255 });
            }
            return out;
        },
        .offset => {
            if (!inFrame(frame, x, y)) return loadFine(old);
            return src.at(frame.x + @mod(x - frame.x - v.x, frame.w), frame.y + @mod(y - frame.y - v.y, frame.h));
        },
        .texture => {
            const at = [2]i32{ x + ox, y + oy };
            const k = if (v.kind == .grain) warp.random(@divFloor(at[0], @as(i32, @intFromFloat(@max(1, v.size / 100)))), @divFloor(at[1], @as(i32, @intFromFloat(@max(1, v.size / 100)))), v.seed) else warp.clouds(@as(f32, @floatFromInt(at[0])) / v.size, @as(f32, @floatFromInt(at[1])) / v.size, v.detail, v.kind == .ridges, v.seed);
            var c: [3]f32 = undefined;
            for (&c, v.from, v.to) |*o, a, b| o.* = @as(f32, @floatFromInt(a)) + (@as(f32, @floatFromInt(b)) - @as(f32, @floatFromInt(a))) * k;
            return loadFine(.{ c[0], c[1], c[2], 255 });
        },
        .halftone => {
            const fx = @as(f32, @floatFromInt(x + ox)) + 0.5;
            const fy = @as(f32, @floatFromInt(y + oy)) + 0.5;
            const own: @Vector(3, f32) = old[0..3].*;
            const light: @Vector(3, f32) = if (v.color) own else @splat(@reduce(.Add, own * @Vector(3, f32){ 0.3, 0.59, 0.11 }));
            var c: [3]f32 = undefined;
            for (&c, @as([3]f32, light), 0..) |*o, l, i| {
                if (i > 0 and !v.color) {
                    o.* = c[0];
                    continue;
                }
                // Turned against each other, so that the dots of the channels do not cover the same places.
                const a = std.math.degreesToRadians(v.angle + 30 * @as(f32, @floatFromInt(i)));
                o.* = 255 * (1 - warp.dot((fx * @cos(a) - fy * @sin(a)) / v.size, (fx * @sin(a) + fy * @cos(a)) / v.size, v.size, 1 - l / 255));
            }
            return colored(c, old);
        },
        .dither => {
            const k = if (v.way == .pattern) warp.order(x + ox, y + oy) else warp.random(x + ox, y + oy, 1);
            const top: f32 = @floatFromInt(v.levels - 1);
            var c: [3]f32 = undefined;
            for (&c, old[0..3]) |*o, q| o.* = @min(top, @floor(q / 255 * top + k)) * 255 / top;
            return colored(c, old);
        },
        .oil => return colored(state.common() orelse return loadFine(old), old),
        .drawn_edges => {
            var c = state.common() orelse return loadFine(old);
            var g: [2]f32 = .{ 0, 0 };
            for ([_][4]i32{ .{ -1, -1, 1, 1 }, .{ 0, -1, 0, 2 }, .{ 1, -1, -1, 1 }, .{ -1, 0, 2, 0 }, .{ 1, 0, -2, 0 }, .{ -1, 1, 1, -1 }, .{ 0, 1, 0, -2 }, .{ 1, 1, -1, -1 } }) |q| {
                const p = src.at(x + q[0], y + q[1]);
                const l = if (p[3] == 0) 0 else gray(p) / 255;
                g[0] += l * @as(f32, @floatFromInt(q[2]));
                g[1] += l * @as(f32, @floatFromInt(q[3]));
            }
            // Weak edges, such as noise, get no line.
            const line = std.math.clamp((@sqrt(g[0] * g[0] + g[1] * g[1]) * 255 - 60) / 300, 0, 1) * v.strength / 100;
            for (&c) |*o| o.* *= 1 - line;
            return colored(c, old);
        },
        .smart_sharpen => {
            const soft = straight(src.at(x, y));
            const was: Source = .{ .r = src.r, .px = src.before, .clamp = src.clamp };
            var lo: F = @splat(255);
            var hi: F = @splat(0);
            for (0..9) |i| {
                const q = was.at(x + @as(i32, @intCast(i % 3)) - 1, y + @as(i32, @intCast(i / 3)) - 1);
                if (q[3] == 0) continue;
                const c: F = straight(q);
                lo = @min(lo, c);
                hi = @max(hi, c);
            }
            const least: [4]f32 = lo;
            const most: [4]f32 = hi;
            var c: [3]f32 = undefined;
            for (&c, old[0..3], soft[0..3], 0..) |*o, q, s, i| {
                const b = q;
                o.* = std.math.clamp(b + (b - s) * v.amount / 100, @min(b, least[i] - v.halo), @max(b, most[i] + v.halo));
            }
            return colored(c, old);
        },
        .high_pass => {
            const soft = straight(src.at(x, y));
            var c: [3]f32 = undefined;
            for (&c, old[0..3], soft[0..3]) |*o, q, s| o.* = 128 + q - s;
            return colored(c, old);
        },
        .kernel => {
            var sum: @Vector(3, f32) = @splat(0);
            for (v.weights, 0..) |w, i| {
                if (w == 0) continue;
                const q = src.at(x + @as(i32, @intCast(i % 5)) - 2, y + @as(i32, @intCast(i / 5)) - 2);
                // Nothing has no color, so the pixel's own takes its place.
                sum += (if (q[3] == 0) @as(@Vector(3, f32), old[0..3].*) else plain(q)) * @as(@Vector(3, f32), @splat(w));
            }
            return colored(sum / @as(@Vector(3, f32), @splat(v.divisor)) + @as(@Vector(3, f32), @splat(v.add)), old);
        },
        .reduce_noise => {
            // Lightness is averaged where it is similar, and color over a wider range of lightness.
            const shares: @Vector(3, f32) = .{ 0.3, 0.59, 0.11 };
            const own: @Vector(3, f32) = old[0..3].*;
            const light = @reduce(.Add, own * shares);
            const near = @max(0.01, v.strength);
            var sum: f32 = 0;
            var total: f32 = 0;
            var tint: @Vector(3, f32) = @splat(0);
            var tints: f32 = 0;
            for (0..49) |i| {
                const q = src.at(x + @as(i32, @intCast(i % 7)) - 3, y + @as(i32, @intCast(i / 7)) - 3);
                if (q[3] == 0) continue;
                const c = plain(q);
                const l = @reduce(.Add, c * shares);
                const far = @abs(l - light);
                const k = @max(0, 1 - far / near);
                sum += k * l;
                total += k;
                const m = @max(0, 1 - far / 80);
                tint += (c - @as(@Vector(3, f32), @splat(l))) * @as(@Vector(3, f32), @splat(m));
                tints += m;
            }
            if (total == 0) return loadFine(old);
            const mine = own - @as(@Vector(3, f32), @splat(light));
            const calm = tint / @as(@Vector(3, f32), @splat(tints));
            return colored(@as(@Vector(3, f32), @splat(sum / total)) + mine + (calm - mine) * @as(@Vector(3, f32), @splat(v.color / 100)), old);
        },
        .shadows_highlights => {
            const around = straight(src.at(x, y));
            const m = (0.3 * around[0] + 0.59 * around[1] + 0.11 * around[2]) / 255;
            const dark = @max(0, 1 - 2 * m);
            const bright = @max(0, 2 * m - 1);
            // Powers leave black and white as they are, and keep the order of tones.
            const up = 1 / (1 + 1.5 * dark * dark * v.shadows / 100);
            const down = 1 / (1 + 1.5 * bright * bright * v.highlights / 100);
            if (up == 1 and down == 1) return loadFine(old);
            var c: [3]f32 = undefined;
            for (&c, old[0..3]) |*o, q| {
                const lifted = std.math.pow(f32, q / 255, up);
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
                o.* = q + (@as(f32, @floatFromInt(part)) / 65535 - 0.5) * 5.1 * v.amount;
            }
            return colored(c, old);
        },
        .surface_blur => {
            // Wide areas are sampled, because every pixel would take too long.
            const skip = @divFloor(v.radius, 10) + 1;
            const around = @divFloor(v.radius, skip) * skip;
            var sum: @Vector(3, f32) = @splat(0);
            var total: f32 = 0;
            const own: @Vector(3, f32) = old[0..3].*;
            var j = -around;
            while (j <= around) : (j += skip) {
                var i = -around;
                while (i <= around) : (i += skip) {
                    const q = src.at(x + i, y + j);
                    if (q[3] == 0) continue;
                    const c = plain(q);
                    const k = 1 - @reduce(.Max, @abs(c - own)) / v.threshold;
                    if (k <= 0) continue;
                    sum += c * @as(@Vector(3, f32), @splat(k));
                    total += k;
                }
            }
            return if (total == 0) loadFine(old) else colored(sum / @as(@Vector(3, f32), @splat(total)), old);
        },
        .median => return if (state.count == 0) loadFine(old) else colored(state.middle(), old),
        .lens_blur => return state.mean(),
        .radial_blur => {
            const cx = @as(f32, @floatFromInt(frame.x)) + @as(f32, @floatFromInt(frame.w)) * v.x / 100;
            const cy = @as(f32, @floatFromInt(frame.y)) + @as(f32, @floatFromInt(frame.h)) * v.y / 100;
            const dx = @as(f32, @floatFromInt(x)) + 0.5 - cx;
            const dy = @as(f32, @floatFromInt(y)) + 0.5 - cy;
            const all = if (v.way == .spin) std.math.degreesToRadians(v.amount) else v.amount / 100;
            const length = @sqrt(dx * dx + dy * dy) * all;
            if (length < 0.5) return src.at(x, y);
            const count = @min(64, @ceil(length));
            var sum: F = @splat(0);
            for (0..@intFromFloat(count)) |i| {
                const part = (@as(f32, @floatFromInt(i)) + 0.5) / count;
                if (v.way == .zoom) {
                    const k = 1 - part * all;
                    sum += src.sample(cx + dx * k, cy + dy * k);
                } else {
                    const a = (part - 0.5) * all;
                    sum += src.sample(cx + dx * @cos(a) - dy * @sin(a), cy + dx * @sin(a) + dy * @cos(a));
                }
            }
            return rounded(sum / @as(F, @splat(count)));
        },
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

/// The color of a pixel as `Filter.compares` wants it, in 0..255.
fn plain(p: Px) @Vector(3, f32) {
    return @as(@Vector(3, f32), @floatFromInt(@as(@Vector(3, u16), p[0..3].*))) / @as(@Vector(3, f32), @splat(255));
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

/// What a filter keeps from one pixel of a row to the next.
fn State(comptime kind: Kind) type {
    return switch (kind) {
        .median => Histogram,
        .lens_blur => Disc,
        .oil, .drawn_edges => Common,
        else => struct {},
    };
}

/// Colors around a pixel, sorted by lightness.
const Common = struct {
    count: [64]u32 = @splat(0),
    sum: [64][3]u32 = @splat(@splat(0)),

    fn put(s: *Common, q: Px, levels: u32, comptime add: bool) void {
        if (q[3] == 0) return;
        const l = (@as(u32, q[0]) * 30 + @as(u32, q[1]) * 59 + @as(u32, q[2]) * 11) / 25500;
        const i = l * levels / 256;
        if (add) s.count[i] += 1 else s.count[i] -= 1;
        for (&s.sum[i], q[0..3]) |*o, c| {
            if (add) o.* += c else o.* -= c;
        }
    }

    fn move(s: *Common, src: *const Source, x: i32, y: i32, settings: anytype, start: bool) void {
        const r = settings.radius;
        const levels: u32 = if (@hasField(@TypeOf(settings), "levels")) @intCast(settings.levels) else 24;
        if (start) s.* = .{};
        var j = -r;
        while (j <= r) : (j += 1) {
            if (start) {
                var i = -r;
                while (i <= r) : (i += 1) s.put(src.at(x + i, y + j), levels, true);
            } else {
                s.put(src.at(x - r - 1, y + j), levels, false);
                s.put(src.at(x + r, y + j), levels, true);
            }
        }
    }

    /// The average color of the most common lightness.
    fn common(s: *const Common) ?[3]f32 {
        var best: usize = 0;
        for (s.count, 0..) |n, i| if (n > s.count[best]) {
            best = i;
        };
        if (s.count[best] == 0) return null;
        var c: [3]f32 = undefined;
        for (&c, s.sum[best]) |*o, v| o.* = @as(f32, @floatFromInt(v)) / @as(f32, @floatFromInt(s.count[best] * 255));
        return c;
    }
};

/// The sum of a disc around a pixel, updated at its edge while moving along a row.
const Disc = struct {
    sum: @Vector(4, u64) = @splat(0),
    weight: u64 = 0,

    fn put(s: *Disc, q: Px, glow: f32, comptime add: bool) void {
        // Counted in sixteenths, so that sums are exact.
        var k: u64 = 16;
        if (glow > 0) {
            const light = (0.3 * @as(f32, @floatFromInt(q[0])) + 0.59 * @as(f32, @floatFromInt(q[1])) + 0.11 * @as(f32, @floatFromInt(q[2]))) / 65025;
            if (light > 0.7) k += @intFromFloat(glow * 9.6 * (light - 0.7) / 0.3);
        }
        const v = @as(@Vector(4, u64), @as(@Vector(4, u16), q)) * @as(@Vector(4, u64), @splat(k));
        if (add) {
            s.sum += v;
            s.weight += k;
        } else {
            s.sum -= v;
            s.weight -= k;
        }
    }

    fn move(s: *Disc, src: *const Source, x: i32, y: i32, settings: anytype, start: bool) void {
        const r = settings.radius;
        if (start) s.* = .{};
        const reach = (@as(f32, @floatFromInt(r)) + 0.5) * (@as(f32, @floatFromInt(r)) + 0.5);
        var j = -r;
        while (j <= r) : (j += 1) {
            const half: i32 = @intFromFloat(@sqrt(reach - @as(f32, @floatFromInt(j * j))));
            if (start) {
                var i = -half;
                while (i <= half) : (i += 1) s.put(src.at(x + i, y + j), settings.glow, true);
            } else {
                s.put(src.at(x - half - 1, y + j), settings.glow, false);
                s.put(src.at(x + half, y + j), settings.glow, true);
            }
        }
    }

    fn mean(s: *const Disc) Px {
        return @as(@Vector(4, u16), @intCast((s.sum + @as(@Vector(4, u64), @splat(s.weight / 2))) / @as(@Vector(4, u64), @splat(s.weight))));
    }
};

/// Counts of the straight colors around a pixel, updated while moving along a row. Transparent pixels
/// do not count.
const Histogram = struct {
    bins: [3][256]u16 = @splat(@splat(0)),
    /// What the values in each bin add up to, because they are finer than the bins.
    sums: [3][256]u32 = @splat(@splat(0)),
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
                const bin = (@as(usize, c[i]) + 127) / 255;
                if (add) h.bins[i][bin] += 1 else h.bins[i][bin] -= 1;
                if (add) h.sums[i][bin] += c[i] else h.sums[i][bin] -= c[i];
                if (bin < h.mid[i]) {
                    if (add) h.below[i] += 1 else h.below[i] -= 1;
                }
            }
            if (add) h.count += 1 else h.count -= 1;
        }
    }

    fn move(h: *Histogram, src: *const Source, x: i32, y: i32, settings: anytype, start: bool) void {
        const r = settings.radius;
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
        var c: [3]f32 = undefined;
        for (&c, &h.bins, &h.sums, h.mid) |*o, *b, *s, m| o.* = @as(f32, @floatFromInt(s[m])) / @as(f32, @floatFromInt(@as(u32, b[m]) * 255));
        return c;
    }
};
