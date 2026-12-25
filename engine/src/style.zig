//! Layer styles: shadow, glow, outline and color overlay. They are drawn into planes next to the stored
//! pixels, tile by tile, and both compositors use those planes. Stored pixels never change.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const source = @import("source.zig");
const doc = @import("document.zig");
const filter = @import("filter.zig");
const list = @import("kept.zig");
const Color = @import("adjust.zig").Color;
const validColor = @import("adjust.zig").validColor;

pub const Style = struct {
    /// `angle` is where the light comes from, in degrees counterclockwise from the right.
    shadow: ?struct { color: Color = .{ 0, 0, 0 }, opacity: f32 = 0.6, angle: f32 = 120, distance: f32 = 8, size: f32 = 12 } = null,
    glow: ?struct { color: Color = .{ 255, 240, 170 }, opacity: f32 = 0.8, size: f32 = 20 } = null,
    /// Around the outside of the pixels.
    stroke: ?struct { color: Color = .{ 0, 0, 0 }, opacity: f32 = 1, width: f32 = 3 } = null,
    overlay: ?struct { color: Color = .{ 200, 60, 40 }, opacity: f32 = 1 } = null,

    pub fn valid(s: Style) bool {
        const in = struct {
            fn f(v: f32, lo: f32, hi: f32) bool {
                return v >= lo and v <= hi; // false for NaN
            }
        }.f;
        inline for (std.meta.fields(Style)) |f| if (@field(s, f.name)) |v| if (!validColor(v.color) or !in(v.opacity, 0, 1)) return false;
        if (s.shadow) |v| if (!in(v.angle, -360, 360) or !in(v.distance, 0, 500) or !in(v.size, 0, 250)) return false;
        if (s.glow) |v| if (!in(v.size, 0, 250)) return false;
        if (s.stroke) |v| if (!in(v.width, 0, 100)) return false;
        return true;
    }

    /// How far beyond the pixels anything can appear.
    fn reach(s: Style) i32 {
        var r: i32 = 0;
        if (s.shadow) |v| r = @max(r, @as(i32, @intFromFloat(@ceil(v.distance))) + softness(v.size));
        if (s.glow) |v| r = @max(r, softness(v.size));
        if (s.stroke) |v| r = @max(r, @as(i32, @intFromFloat(@ceil(v.width))) + 1);
        return r;
    }

    fn softness(size: f32) i32 {
        return if (size < 0.5) 0 else filter.Box.of(size / 2).reach();
    }
};

/// What a style adds to a layer.
pub const Drawn = struct {
    behind: Plane = .{ .bpp = 4 },
    /// Replaces the pixels when there is an overlay.
    face: ?Plane = null,
    /// What this was drawn from.
    pixels: Plane = .{ .bpp = 4 },
    style: Style,
    /// The fill opacity that `face` was drawn with.
    fill: f32,

    pub fn deinit(d: *Drawn, gpa: Allocator) void {
        d.behind.deinit(gpa);
        d.pixels.deinit(gpa);
        if (d.face) |*f| f.deinit(gpa);
    }

    pub fn clone(d: *const Drawn, gpa: Allocator) !Drawn {
        var c: Drawn = .{ .style = d.style, .fill = d.fill };
        errdefer c.deinit(gpa);
        c.behind = try d.behind.clone(gpa);
        c.pixels = try d.pixels.clone(gpa);
        if (d.face) |*f| c.face = try f.clone(gpa);
        return c;
    }
};

const Keys = std.AutoArrayHashMapUnmanaged(tile.Key, void);

/// How much of the effects shows behind a pixel of alpha `a`, of which `left` is drawn. Together with what the
/// pixel then covers, this hides as much of them as a pixel that has not faded.
pub fn behindShare(a: f32, left: f32) f32 {
    return if (left >= a or a <= 0) 1 else (1 - a) / (1 - left);
}

/// Brings what is drawn from filters and styles up to date in every layer, redrawing only what changed.
pub fn refresh(gpa: Allocator, d: *doc.Document) doc.Error!void {
    try source.refresh(gpa, d);
    for (d.nodes.items) |*n| try update(gpa, d, n, false);
}

/// Does nothing when the planes are up to date.
pub fn update(gpa: Allocator, d: *const doc.Document, n: *doc.Node, rough: bool) doc.Error!void {
    var u: Update = .{ .rough = rough };
    defer u.deinit(gpa);
    while (!try u.step(gpa, d, n)) {}
}

/// The same as `refresh`, in steps of a few milliseconds.
pub const Refresh = struct {
    node: usize = 0,
    first: bool = true,
    update: Update = .{},

    pub fn deinit(r: *Refresh, gpa: Allocator) void {
        r.update.deinit(gpa);
    }

    pub fn progress(r: *const Refresh, d: *const doc.Document) f64 {
        const n: f64 = @floatFromInt(@max(1, d.nodes.items.len));
        return (@as(f64, @floatFromInt(r.node)) + (if (r.node < d.nodes.items.len) r.update.progress(&d.nodes.items[r.node]) else 0)) / n;
    }

    /// Returns whether every layer is up to date.
    pub fn step(r: *Refresh, gpa: Allocator, d: *doc.Document) doc.Error!bool {
        if (r.first) try source.refresh(gpa, d);
        r.first = false;
        if (r.node >= d.nodes.items.len) return true;
        if (!try r.update.step(gpa, d, &d.nodes.items[r.node])) return false;
        r.update.deinit(gpa);
        r.update = .{};
        r.node += 1;
        return r.node == d.nodes.items.len;
    }
};

/// Brings one layer up to date in steps. The layer must not change in between.
pub const Update = struct {
    stage: enum { filters, start, overlay, compare, draw } = .filters,
    filters: list.Update = .{},
    /// During a stroke, slow filters can wait.
    rough: bool = false,
    at: usize = 0,
    /// Tiles whose pixels changed.
    changed: Keys = .empty,
    /// What has to be drawn again in each block, as one area.
    dirty: std.AutoArrayHashMapUnmanaged(tile.Key, Rect) = .empty,
    area: ?Area = null,

    pub fn deinit(u: *Update, gpa: Allocator) void {
        u.filters.deinit(gpa);
        u.changed.deinit(gpa);
        u.dirty.deinit(gpa);
        if (u.area) |*a| a.deinit();
    }

    fn progress(u: *const Update, n: *const doc.Node) f64 {
        const share: f64 = if (n.filters.len == 0) 0 else if (n.style == null) 1 else 0.7;
        if (u.stage == .filters) return share * u.filters.progress(n);
        return share + (1 - share) * if (u.stage == .draw) filter.ratio(u.at, u.dirty.count()) else 0;
    }

    /// Returns whether the layer is up to date.
    pub fn step(u: *Update, gpa: Allocator, d: *const doc.Document, n: *doc.Node) doc.Error!bool {
        if (u.stage == .filters) {
            if (try u.filters.step(gpa, d, n, u.rough)) u.stage = .start;
            return false;
        }
        const s = n.style orelse {
            if (n.drawn) |*old| old.deinit(gpa);
            n.drawn = null;
            return true;
        };
        const pad = s.reach();
        switch (u.stage) {
            .filters => unreachable,
            .start => {
                if (n.drawn) |*old| if (old.fill != faded(n) or !std.meta.eql(old.style, s)) {
                    old.deinit(gpa);
                    n.drawn = null;
                };
                if (n.drawn == null) n.drawn = .{ .style = s, .fill = faded(n), .face = if (s.overlay != null) .{ .bpp = 4 } else null };
                const drawn = &n.drawn.?;
                for ([2][2]*const Plane{ .{ n.shown(), &drawn.pixels }, .{ &drawn.pixels, n.shown() } }) |p| {
                    var it = p[0].tiles.iterator();
                    while (it.next()) |e| {
                        const other = p[1].tiles.get(e.key_ptr.*);
                        if (other == null or other.?.gen != e.value_ptr.*.gen) try u.changed.put(gpa, e.key_ptr.*, {});
                    }
                }
                if (u.changed.count() == 0) return true;
                u.stage = if (drawn.face != null) .overlay else .compare;
                return false;
            },
            .overlay => {
                try overlay(gpa, n, &n.drawn.?.face.?, u.changed.keys()[u.at], s);
                u.at += 1;
                if (u.at < u.changed.count()) return false;
                u.at = 0;
                u.stage = .compare;
                return false;
            },
            .compare => {
                if (pad > 0) {
                    const until = @min(u.changed.count(), u.at + 8);
                    for (u.changed.keys()[u.at..until]) |k| try u.compare(gpa, n, k, pad);
                    u.at = until;
                    if (u.at < u.changed.count()) return false;
                }
                u.at = 0;
                u.stage = .draw;
            },
            .draw => {},
        }
        if (u.at < u.dirty.count()) {
            if (u.area == null) u.area = try .init(gpa, u.dirty.values()[u.at], pad);
            if (try u.area.?.step(gpa, n, &n.drawn.?.behind, s)) {
                u.area.?.deinit();
                u.area = null;
                u.at += 1;
            }
            if (u.at < u.dirty.count()) return false;
        }
        const now = try n.shown().clone(gpa);
        n.drawn.?.pixels.deinit(gpa);
        n.drawn.?.pixels = now;
        return true;
    }

    fn compare(u: *Update, gpa: Allocator, n: *const doc.Node, k: tile.Key, pad: i32) !void {
        const c = difference(n.shown(), &n.drawn.?.pixels, k) orelse return;
        const r: Rect = .{ .x = c.x - pad, .y = c.y - pad, .w = c.w + 2 * pad, .h = c.h + 2 * pad };
        var y = @divFloor(r.y, block);
        while (y * block < r.y + r.h) : (y += 1) {
            var x = @divFloor(r.x, block);
            while (x * block < r.x + r.w) : (x += 1) {
                const part = r.intersect(.{ .x = x * block, .y = y * block, .w = block, .h = block });
                const e = try u.dirty.getOrPut(gpa, .{ .x = x, .y = y });
                e.value_ptr.* = if (e.found_existing) join(e.value_ptr.*, part) else part;
            }
        }
    }
};

fn drop(gpa: Allocator, p: *Plane, key: tile.Key) void {
    if (p.tiles.fetchRemove(key)) |e| tile.release(gpa, e.value);
}

fn faded(n: *const doc.Node) f32 {
    return if (n.style.?.overlay != null) n.fill else 1;
}

/// The share of a pixel's alpha that is left with this fill opacity. The overlay does not fade.
pub fn kept(s: Style, fill: f32) f32 {
    if (fill == 1) return 1;
    const o = if (s.overlay) |v| v.opacity else 0;
    return o + (1 - o) * fill;
}

fn overlay(gpa: Allocator, n: *const doc.Node, face: *Plane, key: tile.Key, s: Style) !void {
    const from = n.shown().tiles.get(key) orelse return drop(gpa, face, key);
    const to = try face.writable(gpa, key);
    const v = s.overlay.?;
    for (std.mem.bytesAsSlice([4]u8, to.data), std.mem.bytesAsSlice([4]u8, from.data)) |*o, p| {
        const all = kept(s, n.fill);
        o[3] = if (all == 1) p[3] else @intFromFloat(@round(@as(f32, @floatFromInt(p[3])) * all));
        if (o[3] == 0) {
            o.* = @splat(0);
            continue;
        }
        for (0..3) |i| {
            const a: f32 = @floatFromInt(p[i]);
            o[i] = @intFromFloat(@round(a + (@as(f32, @floatFromInt(v.color[i])) - a) * v.opacity / all));
        }
    }
}

/// Effects are drawn in blocks of this size, because the area around each block is read as well.
const block = 4 * tile.size;

fn join(a: Rect, b: Rect) Rect {
    const x = @min(a.x, b.x);
    const y = @min(a.y, b.y);
    return .{ .x = x, .y = y, .w = @max(a.x + a.w, b.x + b.w) - x, .h = @max(a.y + a.h, b.y + b.h) - y };
}

/// The part of a tile where the alpha of two planes differs.
fn difference(a: *const Plane, b: *const Plane, key: tile.Key) ?Rect {
    const size = tile.size;
    const p = a.tiles.get(key);
    const q = b.tiles.get(key);
    var lo: [2]usize = @splat(size);
    var hi: [2]usize = @splat(0);
    for (0..size) |y| {
        const from = y * size * 4;
        const u: ?[]const u8 = if (p) |t| t.data[from..][0 .. size * 4] else null;
        const v: ?[]const u8 = if (q) |t| t.data[from..][0 .. size * 4] else null;
        if (u != null and v != null and std.mem.eql(u8, u.?, v.?)) continue;
        for (0..size) |x| {
            if ((if (u) |r| r[x * 4 + 3] else 0) == (if (v) |r| r[x * 4 + 3] else 0)) continue;
            lo = .{ @min(lo[0], x), @min(lo[1], y) };
            hi = .{ @max(hi[0], x + 1), y + 1 };
        }
    }
    if (hi[0] == 0) return null;
    return .{
        .x = key.x * size + @as(i32, @intCast(lo[0])),
        .y = key.y * size + @as(i32, @intCast(lo[1])),
        .w = @intCast(hi[0] - lo[0]),
        .h = @intCast(hi[1] - lo[1]),
    };
}

const Effect = enum { shadow, glow, stroke };

/// Draws the effects behind a layer again inside one area, which is at most one block in size.
const Area = struct {
    memory: std.heap.ArenaAllocator,
    r: Rect,
    pad: i32,
    /// Size with the surroundings.
    w: usize,
    h: usize,
    /// Size of the area itself.
    inner: [2]usize,
    stage: enum { read, spread, blur, columns, rows, turn, add, finish, store } = .read,
    effect: Effect = .shadow,
    /// The next row, or column, of the current stage.
    at: usize = 0,
    /// Whether every pixel has the same alpha, which makes most steps trivial.
    even: bool = true,
    alpha: []u8,
    bytes: []u8,
    px: []filter.Px = &.{},
    out: [][4]f32 = &.{},
    /// Squared distances, and memory for one line of them.
    dist: []f32 = &.{},
    line: []f32 = &.{},
    blur: ?filter.Blur = null,

    fn init(gpa: Allocator, r: Rect, pad: i32) !Area {
        var memory = std.heap.ArenaAllocator.init(gpa);
        errdefer memory.deinit();
        const w: usize = @intCast(r.w + 2 * pad);
        const h: usize = @intCast(r.h + 2 * pad);
        const inner: [2]usize = .{ @intCast(r.w), @intCast(r.h) };
        const alpha = try memory.allocator().alloc(u8, w * h);
        const bytes = try memory.allocator().alloc(u8, inner[0] * inner[1] * 4);
        return .{ .memory = memory, .r = r, .pad = pad, .w = w, .h = h, .inner = inner, .alpha = alpha, .bytes = bytes };
    }

    fn deinit(a: *Area) void {
        a.memory.deinit();
    }

    /// Goes to the first stage of the next effect that is on, or to the last stages.
    fn begin(a: *Area, s: Style, from: usize) !void {
        a.at = 0;
        for ([_]Effect{ .shadow, .glow, .stroke }, 0..) |e, i| {
            const on = switch (e) {
                .shadow => s.shadow != null,
                .glow => s.glow != null,
                .stroke => if (s.stroke) |v| v.width > 0 else false,
            };
            if (i < from or !on) continue;
            a.effect = e;
            a.stage = .spread;
            if (e == .stroke) {
                a.dist = try a.memory.allocator().alloc(f32, a.w * a.h);
                a.line = try a.memory.allocator().alloc(f32, @max(a.w, a.h) * 3 + 1);
            }
            return;
        }
        a.stage = .finish;
    }

    /// Returns whether the area is finished.
    fn step(a: *Area, gpa: Allocator, n: *const doc.Node, plane: *Plane, s: Style) !bool {
        const w = a.w;
        switch (a.stage) {
            .read => {
                const row = try gpa.alloc(u8, w * 4);
                defer gpa.free(row);
                const rows = filter.advance(&a.at, a.h, w);
                for (rows[0]..rows[1]) |y| {
                    n.shown().read(.{ .x = a.r.x - a.pad, .y = a.r.y - a.pad + @as(i32, @intCast(y)), .w = @intCast(w), .h = 1 }, row);
                    for (a.alpha[y * w ..][0..w], 0..) |*o, x| o.* = row[x * 4 + 3];
                    a.even = a.even and std.mem.allEqual(u8, a.alpha[y * w ..][0..w], a.alpha[0]);
                }
                if (a.at < a.h) return false;
                if (a.even and a.alpha[0] == 0) {
                    @memset(a.bytes, 0);
                    a.at = 0;
                    a.stage = .store;
                    return false;
                }
                a.px = try a.memory.allocator().alloc(filter.Px, w * a.h);
                a.out = try a.memory.allocator().alloc([4]f32, a.inner[0] * a.inner[1]);
                @memset(a.out, @splat(0));
                try a.begin(s, 0);
            },
            // Puts the alpha in the last channel of `px`, or the start of the distances in `dist`.
            .spread => {
                const rows = filter.advance(&a.at, a.h, w);
                const alpha = a.alpha[rows[0] * w .. rows[1] * w];
                if (a.effect == .stroke) {
                    for (a.dist[rows[0] * w .. rows[1] * w], alpha) |*o, v| {
                        // A partly covered pixel counts as that much further away.
                        const gap = 1 - @as(f32, @floatFromInt(v)) / 255;
                        o.* = if (v == 0) 1e12 else gap * gap;
                    }
                } else {
                    for (a.px[rows[0] * w .. rows[1] * w], alpha) |*o, v| o.* = .{ 0, 0, 0, @as(u16, v) * 255 };
                }
                if (a.at < a.h) return false;
                a.at = 0;
                const size = switch (a.effect) {
                    .shadow => s.shadow.?.size,
                    .glow => s.glow.?.size,
                    .stroke => {
                        a.stage = if (a.even) .turn else .columns;
                        return false;
                    },
                };
                if (size >= 0.5 and !a.even) {
                    a.blur = try .init(a.memory.allocator(), a.px, w, a.h, .of(size / 2), false);
                    a.stage = .blur;
                } else a.stage = .add;
            },
            .blur => if (a.blur.?.step()) {
                a.stage = .add;
            },
            // Squared distance to the nearest solid pixel (Felzenszwalb and Huttenlocher).
            .columns => {
                const columns = filter.advance(&a.at, w, a.h);
                for (columns[0]..columns[1]) |x| parabolas(a.dist[x..], w, a.h, a.line);
                if (a.at < w) return false;
                a.at = 0;
                a.stage = .rows;
            },
            .rows => {
                const rows = filter.advance(&a.at, a.h, w);
                for (rows[0]..rows[1]) |y| parabolas(a.dist[y * w ..], 1, w, a.line);
                if (a.at < a.h) return false;
                a.at = 0;
                a.stage = .turn;
            },
            .turn => {
                const rows = filter.advance(&a.at, a.h, w);
                const width = s.stroke.?.width;
                for (a.px[rows[0] * w .. rows[1] * w], a.dist[rows[0] * w .. rows[1] * w]) |*p, q|
                    p.* = .{ 0, 0, 0, @intFromFloat(std.math.clamp(width + 1 - @sqrt(q), 0, 1) * 65025) };
                if (a.at < a.h) return false;
                a.at = 0;
                a.stage = .add;
            },
            .add => {
                switch (a.effect) {
                    .shadow => {
                        const v = s.shadow.?;
                        const angle = std.math.degreesToRadians(v.angle);
                        a.add(.{ @intFromFloat(@round(-@cos(angle) * v.distance)), @intFromFloat(@round(@sin(angle) * v.distance)) }, v.color, v.opacity);
                    },
                    .glow => a.add(.{ 0, 0 }, s.glow.?.color, s.glow.?.opacity),
                    .stroke => a.add(.{ 0, 0 }, s.stroke.?.color, s.stroke.?.opacity),
                }
                if (a.at == a.inner[1]) try a.begin(s, @as(usize, @intFromEnum(a.effect)) + 1);
            },
            .finish => {
                const width = a.inner[0];
                const rows = filter.advance(&a.at, a.inner[1], width);
                for (std.mem.bytesAsSlice([4]u8, a.bytes)[rows[0] * width .. rows[1] * width], a.out[rows[0] * width .. rows[1] * width]) |*o, p| {
                    for (0..3) |i| o[i] = if (p[3] > 0) @intFromFloat(@round(@min(255, p[i] / p[3]))) else 0;
                    o[3] = @intFromFloat(@round(@min(1, p[3]) * 255));
                    if (o[3] == 0) o.* = @splat(0);
                }
                if (a.at < a.inner[1]) return false;
                a.at = 0;
                a.stage = .store;
            },
            .store => {
                try a.store(gpa, plane);
                return true;
            },
        }
        return false;
    }

    /// Puts a color, through the last channel of `px` moved by `by`, over what is there.
    fn add(a: *Area, by: [2]i32, color: Color, opacity: f32) void {
        const rows = filter.advance(&a.at, a.inner[1], a.inner[0]);
        for (rows[0]..rows[1]) |y| for (0..a.inner[0]) |x| {
            const sx: usize = @intCast(@as(i32, @intCast(x)) + a.pad - by[0]);
            const sy: usize = @intCast(@as(i32, @intCast(y)) + a.pad - by[1]);
            const k = @as(f32, @floatFromInt(a.px[sy * a.w + sx][3])) / 65025 * opacity;
            if (k <= 0) continue;
            const o = &a.out[y * a.inner[0] + x];
            for (0..3) |i| o[i] = @as(f32, @floatFromInt(color[i])) * k + o[i] * (1 - k);
            o[3] = k + o[3] * (1 - k);
        };
    }

    /// Tiles without anything in them are not kept.
    fn store(a: *const Area, gpa: Allocator, plane: *Plane) !void {
        const r = a.r;
        var ty = @divFloor(r.y, tile.size);
        while (ty * tile.size < r.y + r.h) : (ty += 1) {
            var tx = @divFloor(r.x, tile.size);
            while (tx * tile.size < r.x + r.w) : (tx += 1) {
                const key: tile.Key = .{ .x = tx, .y = ty };
                const part = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
                const from = (@as(usize, @intCast(part.y - r.y)) * a.inner[0] + @as(usize, @intCast(part.x - r.x))) * 4;
                const n4 = @as(usize, @intCast(part.w)) * 4;
                var empty = true;
                for (0..@intCast(part.h)) |y| empty = empty and std.mem.allEqual(u8, a.bytes[from + y * a.inner[0] * 4 ..][0..n4], 0);
                if (empty and !plane.tiles.contains(key)) continue;
                const t = try plane.writable(gpa, key);
                const at = (@as(usize, @intCast(part.y - ty * tile.size)) * tile.size + @as(usize, @intCast(part.x - tx * tile.size))) * 4;
                for (0..@intCast(part.h)) |y| @memcpy(t.data[at + y * tile.size * 4 ..][0..n4], a.bytes[from + y * a.inner[0] * 4 ..][0..n4]);
                if (empty and std.mem.allEqual(u8, t.data, 0)) drop(gpa, plane, key);
            }
        }
    }
};

fn parabolas(d: []f32, step: usize, n: usize, memory: []f32) void {
    const f = memory[0..n];
    const v = memory[n..][0..n];
    const z = memory[2 * n ..][0 .. n + 1];
    for (f, 0..) |*o, i| o.* = d[i * step];
    var k: usize = 0;
    v[0] = 0;
    z[0] = -std.math.inf(f32);
    z[1] = std.math.inf(f32);
    for (1..n) |q| {
        const at: f32 = @floatFromInt(q);
        while (true) {
            const p = v[k];
            const s = ((f[q] - f[@intFromFloat(p)]) + at * at - p * p) / (2 * (at - p));
            if (s <= z[k] and k > 0) {
                k -= 1;
                continue;
            }
            k += 1;
            v[k] = at;
            z[k] = s;
            z[k + 1] = std.math.inf(f32);
            break;
        }
    }
    k = 0;
    for (0..n) |q| {
        const at: f32 = @floatFromInt(q);
        while (z[k + 1] < at) k += 1;
        d[q * step] = (at - v[k]) * (at - v[k]) + f[@intFromFloat(v[k])];
    }
}
