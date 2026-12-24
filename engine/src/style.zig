//! Layer styles: shadow, glow, outline and color overlay. They are drawn into planes next to the stored
//! pixels, tile by tile, and both compositors use those planes. Stored pixels never change.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const filter = @import("filter.zig");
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

    pub fn deinit(d: *Drawn, gpa: Allocator) void {
        d.behind.deinit(gpa);
        d.pixels.deinit(gpa);
        if (d.face) |*f| f.deinit(gpa);
    }

    pub fn clone(d: *const Drawn, gpa: Allocator) !Drawn {
        var c: Drawn = .{ .style = d.style };
        errdefer c.deinit(gpa);
        c.behind = try d.behind.clone(gpa);
        c.pixels = try d.pixels.clone(gpa);
        if (d.face) |*f| c.face = try f.clone(gpa);
        return c;
    }
};

const Keys = std.AutoArrayHashMapUnmanaged(tile.Key, void);

/// Brings the planes of every styled layer up to date, redrawing only what changed.
pub fn refresh(gpa: Allocator, d: *doc.Document) error{OutOfMemory}!void {
    for (d.nodes.items) |*n| try update(gpa, n);
}

/// Does nothing when the planes are up to date.
pub fn update(gpa: Allocator, n: *doc.Node) error{OutOfMemory}!void {
    const s = n.style orelse {
        if (n.drawn) |*old| old.deinit(gpa);
        n.drawn = null;
        return;
    };
    if (n.drawn) |*old| if (!std.meta.eql(old.style, s)) {
        old.deinit(gpa);
        n.drawn = null;
    };
    if (n.drawn == null) n.drawn = .{ .style = s, .face = if (s.overlay != null) .{ .bpp = 4 } else null };
    const drawn = &n.drawn.?;
    var changed: Keys = .empty;
    defer changed.deinit(gpa);
    for ([2][2]*const Plane{ .{ &n.pixels, &drawn.pixels }, .{ &drawn.pixels, &n.pixels } }) |p| {
        var it = p[0].tiles.iterator();
        while (it.next()) |e| {
            const other = p[1].tiles.get(e.key_ptr.*);
            if (other == null or other.?.gen != e.value_ptr.*.gen) try changed.put(gpa, e.key_ptr.*, {});
        }
    }
    if (changed.count() == 0) return;
    if (drawn.face) |*face| for (changed.keys()) |k| try overlay(gpa, n, face, k, s);
    const pad = s.reach();
    if (pad > 0) {
        // What has to be drawn again in each block, as one area.
        var dirty: std.AutoArrayHashMapUnmanaged(tile.Key, Rect) = .empty;
        defer dirty.deinit(gpa);
        for (changed.keys()) |k| {
            const c = difference(&n.pixels, &drawn.pixels, k) orelse continue;
            const r: Rect = .{ .x = c.x - pad, .y = c.y - pad, .w = c.w + 2 * pad, .h = c.h + 2 * pad };
            var y = @divFloor(r.y, block);
            while (y * block < r.y + r.h) : (y += 1) {
                var x = @divFloor(r.x, block);
                while (x * block < r.x + r.w) : (x += 1) {
                    const part = r.intersect(.{ .x = x * block, .y = y * block, .w = block, .h = block });
                    const e = try dirty.getOrPut(gpa, .{ .x = x, .y = y });
                    e.value_ptr.* = if (e.found_existing) join(e.value_ptr.*, part) else part;
                }
            }
        }
        for (dirty.values()) |r| try behind(gpa, n, &drawn.behind, r, s, pad);
    }
    const now = try n.pixels.clone(gpa);
    drawn.pixels.deinit(gpa);
    drawn.pixels = now;
}

fn drop(gpa: Allocator, p: *Plane, key: tile.Key) void {
    if (p.tiles.fetchRemove(key)) |e| tile.release(gpa, e.value);
}

fn overlay(gpa: Allocator, n: *const doc.Node, face: *Plane, key: tile.Key, s: Style) !void {
    const from = n.pixels.tiles.get(key) orelse return drop(gpa, face, key);
    const to = try face.writable(gpa, key);
    const v = s.overlay.?;
    for (std.mem.bytesAsSlice([4]u8, to.data), std.mem.bytesAsSlice([4]u8, from.data)) |*o, p| {
        o[3] = p[3];
        for (0..3) |i| {
            const a: f32 = @floatFromInt(p[i]);
            o[i] = @intFromFloat(@round(a + (@as(f32, @floatFromInt(v.color[i])) - a) * v.opacity));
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

/// Memory for one area and what lies around it.
const Work = struct {
    /// With the surroundings.
    w: usize,
    h: usize,
    /// Size of the area itself.
    inner: [2]usize,
    /// Whether every pixel has the same alpha, which makes most steps trivial.
    even: bool,
    alpha: []u8,
    px: []filter.Px,
    out: [][4]f32,
};

/// Draws the effects behind a layer again inside `r`, which is at most one block in size.
fn behind(gpa: Allocator, n: *const doc.Node, out: *Plane, r: Rect, s: Style, pad: i32) !void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const width: usize = @intCast(r.w + 2 * pad);
    const height: usize = @intCast(r.h + 2 * pad);
    const inner: [2]usize = .{ @intCast(r.w), @intCast(r.h) };
    const alpha = try arena.alloc(u8, width * height);
    const row = try arena.alloc(u8, width * 4);
    for (0..height) |y| {
        n.pixels.read(.{ .x = r.x - pad, .y = r.y - pad + @as(i32, @intCast(y)), .w = @intCast(width), .h = 1 }, row);
        for (alpha[y * width ..][0..width], 0..) |*a, x| a.* = row[x * 4 + 3];
    }
    const even = std.mem.allEqual(u8, alpha, alpha[0]);
    const bytes = try arena.alloc(u8, inner[0] * inner[1] * 4);
    if (even and alpha[0] == 0) @memset(bytes, 0) else {
        const w: Work = .{
            .w = width,
            .h = height,
            .inner = inner,
            .even = even,
            .alpha = alpha,
            .px = try arena.alloc(filter.Px, width * height),
            .out = try arena.alloc([4]f32, inner[0] * inner[1]),
        };
        @memset(w.out, @splat(0));
        if (s.shadow) |v| {
            const a = std.math.degreesToRadians(v.angle);
            const dx: i32 = @intFromFloat(@round(-@cos(a) * v.distance));
            const dy: i32 = @intFromFloat(@round(@sin(a) * v.distance));
            try soft(gpa, w, v.size);
            add(w, pad, .{ dx, dy }, v.color, v.opacity);
        }
        if (s.glow) |v| {
            try soft(gpa, w, v.size);
            add(w, pad, .{ 0, 0 }, v.color, v.opacity);
        }
        if (s.stroke) |v| if (v.width > 0) {
            const dist = try arena.alloc(f32, width * height);
            distances(w, dist, try arena.alloc(f32, @max(width, height) * 3 + 1));
            for (w.px, dist) |*p, q| p.* = .{ 0, 0, 0, @intFromFloat(std.math.clamp(v.width + 1 - @sqrt(q), 0, 1) * 65025) };
            add(w, pad, .{ 0, 0 }, v.color, v.opacity);
        };
        for (std.mem.bytesAsSlice([4]u8, bytes), w.out) |*o, p| {
            for (0..3) |i| o[i] = if (p[3] > 0) @intFromFloat(@round(@min(255, p[i] / p[3]))) else 0;
            o[3] = @intFromFloat(@round(@min(1, p[3]) * 255));
            if (o[3] == 0) o.* = @splat(0);
        }
    }
    // Tiles without anything in them are not kept.
    var ty = @divFloor(r.y, tile.size);
    while (ty * tile.size < r.y + r.h) : (ty += 1) {
        var tx = @divFloor(r.x, tile.size);
        while (tx * tile.size < r.x + r.w) : (tx += 1) {
            const key: tile.Key = .{ .x = tx, .y = ty };
            const part = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
            const from = (@as(usize, @intCast(part.y - r.y)) * inner[0] + @as(usize, @intCast(part.x - r.x))) * 4;
            const n4 = @as(usize, @intCast(part.w)) * 4;
            var empty = true;
            for (0..@intCast(part.h)) |y| empty = empty and std.mem.allEqual(u8, bytes[from + y * inner[0] * 4 ..][0..n4], 0);
            if (empty and !out.tiles.contains(key)) continue;
            const t = try out.writable(gpa, key);
            const at = (@as(usize, @intCast(part.y - ty * tile.size)) * tile.size + @as(usize, @intCast(part.x - tx * tile.size))) * 4;
            for (0..@intCast(part.h)) |y| @memcpy(t.data[at + y * tile.size * 4 ..][0..n4], bytes[from + y * inner[0] * 4 ..][0..n4]);
            if (empty and std.mem.allEqual(u8, t.data, 0)) drop(gpa, out, key);
        }
    }
}

/// Puts the blurred alpha in the last channel of `px`.
fn soft(gpa: Allocator, w: Work, size: f32) !void {
    for (w.px, w.alpha) |*p, a| p.* = .{ 0, 0, 0, @as(u16, a) * 255 };
    if (size >= 0.5 and !w.even) try filter.blur(gpa, w.px, w.w, w.h, size / 2, false);
}

/// Puts a color, through the last channel of `px` moved by `by`, over what is there.
fn add(w: Work, pad: i32, by: [2]i32, color: Color, opacity: f32) void {
    for (0..w.inner[1]) |y| for (0..w.inner[0]) |x| {
        const sx: usize = @intCast(@as(i32, @intCast(x)) + pad - by[0]);
        const sy: usize = @intCast(@as(i32, @intCast(y)) + pad - by[1]);
        const k = @as(f32, @floatFromInt(w.px[sy * w.w + sx][3])) / 65025 * opacity;
        if (k <= 0) continue;
        const o = &w.out[y * w.inner[0] + x];
        for (0..3) |i| o[i] = @as(f32, @floatFromInt(color[i])) * k + o[i] * (1 - k);
        o[3] = k + o[3] * (1 - k);
    };
}

/// Squared distance to the nearest solid pixel (Felzenszwalb and Huttenlocher). A partly covered pixel
/// counts as that much further away.
fn distances(w: Work, dist: []f32, memory: []f32) void {
    for (dist, w.alpha) |*d, a| {
        const gap = 1 - @as(f32, @floatFromInt(a)) / 255;
        d.* = if (a == 0) 1e12 else gap * gap;
    }
    if (w.even) return;
    for (0..w.w) |x| parabolas(dist[x..], w.w, w.h, memory);
    for (0..w.h) |y| parabolas(dist[y * w.w ..], 1, w.w, memory);
}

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
