//! Outlines of shapes: curves, polygons, how several of them combine, and lines along them.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Rect = @import("tile.zig").Rect;
const Matrix = @import("transform.zig").Matrix;
const raster = @import("raster.zig");
pub const Point = raster.Point;

/// A point with where its two handles are from there: x, y, before x, before y, after x, after y.
pub const Node = [6]f32;

pub const Op = enum { add, subtract, intersect, exclude, same };

pub const Outline = struct {
    /// What the outline does to those before it. With `same`, it belongs to the one before: turned the other
    /// way, it is a hole.
    op: Op = .add,
    closed: bool = true,
    nodes: []const Node,
};

pub const max_nodes = 10_000;

pub fn valid(all: []const Outline) bool {
    var n: usize = 0;
    for (all) |o| {
        if (o.nodes.len == 0) return false;
        n += o.nodes.len;
        for (o.nodes) |p| for (p) |v| if (!(@abs(v) <= 100_000)) return false;
    }
    return all.len > 0 and n <= max_nodes;
}

pub fn clone(gpa: Allocator, all: []const Outline) ![]const Outline {
    const out = try gpa.alloc(Outline, all.len);
    var n: usize = 0;
    errdefer {
        for (out[0..n]) |o| gpa.free(o.nodes);
        gpa.free(out);
    }
    for (all) |o| {
        out[n] = o;
        out[n].nodes = try gpa.dupe(Node, o.nodes);
        n += 1;
    }
    return out;
}

pub fn free(gpa: Allocator, all: []const Outline) void {
    for (all) |o| gpa.free(o.nodes);
    gpa.free(all);
}

/// Moves outlines to other coordinates. The caller owns the result.
pub fn mapped(gpa: Allocator, all: []const Outline, m: Matrix) ![]const Outline {
    const out = try clone(gpa, all);
    for (out) |o| for (@constCast(o.nodes)) |*p| {
        const at = m.map(p[0], p[1]);
        p.* = .{
            @floatCast(at[0]),                   @floatCast(at[1]),
            @floatCast(m.a * p[2] + m.c * p[3]), @floatCast(m.b * p[2] + m.d * p[3]),
            @floatCast(m.a * p[4] + m.c * p[5]), @floatCast(m.b * p[4] + m.d * p[5]),
        };
    };
    return out;
}

/// How far from the center handles are for a quarter of a circle.
const quarter = 0.5522847498;

pub fn corner(x: f64, y: f64) Node {
    return .{ @floatCast(x), @floatCast(y), 0, 0, 0, 0 };
}

/// The points of a box with rounded corners, or of an oval.
pub fn round(gpa: Allocator, w: f64, h: f64, rx: f64, ry: f64) ![]Node {
    var all: std.ArrayList(Node) = .empty;
    errdefer all.deinit(gpa);
    if (rx <= 0 or ry <= 0) {
        try all.appendSlice(gpa, &.{ corner(0, 0), corner(w, 0), corner(w, h), corner(0, h) });
        return all.toOwnedSlice(gpa);
    }
    const kx: f32 = @floatCast(rx * quarter);
    const ky: f32 = @floatCast(ry * quarter);
    const flat = [2]bool{ w - 2 * rx < 1e-6, h - 2 * ry < 1e-6 };
    const F = struct {
        fn at(x: f64, y: f64, before: [2]f32, after: [2]f32) Node {
            return .{ @floatCast(x), @floatCast(y), before[0], before[1], after[0], after[1] };
        }
    };
    // Clockwise on screen, from the top. Where nothing straight is left, two points are one.
    if (flat[0]) try all.append(gpa, F.at(w / 2, 0, .{ -kx, 0 }, .{ kx, 0 })) else try all.appendSlice(gpa, &.{ F.at(rx, 0, .{ -kx, 0 }, .{ 0, 0 }), F.at(w - rx, 0, .{ 0, 0 }, .{ kx, 0 }) });
    if (flat[1]) try all.append(gpa, F.at(w, h / 2, .{ 0, -ky }, .{ 0, ky })) else try all.appendSlice(gpa, &.{ F.at(w, ry, .{ 0, -ky }, .{ 0, 0 }), F.at(w, h - ry, .{ 0, 0 }, .{ 0, ky }) });
    if (flat[0]) try all.append(gpa, F.at(w / 2, h, .{ kx, 0 }, .{ -kx, 0 })) else try all.appendSlice(gpa, &.{ F.at(w - rx, h, .{ kx, 0 }, .{ 0, 0 }), F.at(rx, h, .{ 0, 0 }, .{ -kx, 0 }) });
    if (flat[1]) try all.append(gpa, F.at(0, h / 2, .{ 0, ky }, .{ 0, -ky })) else try all.appendSlice(gpa, &.{ F.at(0, h - ry, .{ 0, ky }, .{ 0, 0 }), F.at(0, ry, .{ 0, 0 }, .{ 0, -ky }) });
    return all.toOwnedSlice(gpa);
}

/// The points of a polygon in an oval, from the top. With `inner` below 1, every second one is that far out.
pub fn around(gpa: Allocator, w: f64, h: f64, count: usize, inner: ?f64) ![]Node {
    const n = if (inner == null) count else count * 2;
    const out = try gpa.alloc(Node, n);
    for (out, 0..) |*o, i| {
        const a = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n)) - 0.25) * 2 * std.math.pi;
        const k = if (i % 2 == 1) inner orelse 1 else 1;
        o.* = corner(w / 2 * (1 + @cos(a) * k), h / 2 * (1 + @sin(a) * k));
    }
    return out;
}

/// The seven points of an arrow from the origin. The head is `head` wide and long.
pub fn arrow(gpa: Allocator, w: f64, h: f64, line: f64, head: f64) ![]Node {
    const len = @sqrt(w * w + h * h);
    const along = [2]f64{ w / len, h / len };
    const across = [2]f64{ -along[1], along[0] };
    const neck = @max(0, len - head);
    const out = try gpa.alloc(Node, 7);
    for (out, [7][2]f64{ .{ 0, -line / 2 }, .{ neck, -line / 2 }, .{ neck, -head / 2 }, .{ len, 0 }, .{ neck, head / 2 }, .{ neck, line / 2 }, .{ 0, line / 2 } }) |*o, p|
        o.* = corner(along[0] * p[0] + across[0] * p[1], along[1] * p[0] + across[1] * p[1]);
    return out;
}

/// An outline as straight lines.
pub const Line = struct { points: []Point, closed: bool, group: usize };

/// Outlines as straight lines, where `same` is resolved into groups.
pub const Lines = struct {
    memory: std.heap.ArenaAllocator,
    lines: []Line = &.{},
    /// What each group does to those before it.
    ops: []Op = &.{},

    /// `scale` is how many pixels a unit has.
    pub fn init(gpa: Allocator, all: []const Outline, scale: f64) !Lines {
        var out: Lines = .{ .memory = .init(gpa) };
        errdefer out.memory.deinit();
        const arena = out.memory.allocator();
        var ops: std.ArrayList(Op) = .empty;
        out.lines = try arena.alloc(Line, all.len);
        for (all, out.lines) |o, *l| {
            if (o.op != .same or ops.items.len == 0) try ops.append(arena, if (ops.items.len == 0) .add else o.op);
            l.* = .{ .points = try straight(arena, o, scale), .closed = o.closed, .group = ops.items.len - 1 };
        }
        out.ops = ops.items;
        return out;
    }

    pub fn deinit(l: *Lines) void {
        l.memory.deinit();
    }

    pub fn box(l: *const Lines) [4]f64 {
        var out = [4]f64{ std.math.inf(f64), std.math.inf(f64), -std.math.inf(f64), -std.math.inf(f64) };
        for (l.lines) |v| for (v.points) |p| {
            out = .{ @min(out[0], p[0]), @min(out[1], p[1]), @max(out[2], p[0]), @max(out[3], p[1]) };
        };
        return out;
    }

    /// Whether every outline is closed, so that there is an inside.
    pub fn closed(l: *const Lines) bool {
        return for (l.lines) |v| {
            if (!v.closed) break false;
        } else true;
    }

    /// How much of each pixel of `r` is inside, after `m`.
    pub fn cover(l: *const Lines, gpa: Allocator, m: Matrix, r: Rect) ![]f32 {
        if (l.ops.len == 1) {
            var path: raster.Path = .{};
            defer path.deinit(gpa);
            for (l.lines) |v| {
                for (v.points) |p| try path.points.append(gpa, m.map(p[0], p[1]));
                try path.close(gpa);
            }
            return raster.fill(gpa, &path, r);
        }
        var edges: std.ArrayList(Edge) = .empty;
        defer edges.deinit(gpa);
        for (l.lines) |v| for (v.points, 0..) |p, i| {
            const q = v.points[(i + 1) % v.points.len];
            try addEdge(gpa, &edges, m.map(p[0], p[1]), m.map(q[0], q[1]), v.group);
        };
        return scan(gpa, edges.items, l.ops, r);
    }

    /// The outlines of the result of all operations. The same as `lines` when there are none.
    pub fn result(l: *Lines) ![]Line {
        if (l.ops.len == 1) return l.lines;
        const arena = l.memory.allocator();
        const Piece = struct { a: Point, b: Point, group: usize, cuts: std.ArrayList(f64) = .empty };
        var all: std.ArrayList(Piece) = .empty;
        for (l.lines) |v| for (v.points, 0..) |p, i| {
            const q = v.points[(i + 1) % v.points.len];
            if (p[0] != q[0] or p[1] != q[1]) try all.append(arena, .{ .a = p, .b = q, .group = v.group });
        };
        // Cut wherever two of them meet.
        for (all.items, 0..) |*p, i| for (all.items[i + 1 ..]) |*q| {
            if (@max(p.a[0], p.b[0]) + near < @min(q.a[0], q.b[0]) or @max(q.a[0], q.b[0]) + near < @min(p.a[0], p.b[0])) continue;
            if (@max(p.a[1], p.b[1]) + near < @min(q.a[1], q.b[1]) or @max(q.a[1], q.b[1]) + near < @min(p.a[1], p.b[1])) continue;
            if (p.group == q.group) continue;
            const u = Point{ p.b[0] - p.a[0], p.b[1] - p.a[1] };
            const v = Point{ q.b[0] - q.a[0], q.b[1] - q.a[1] };
            const det = u[0] * v[1] - u[1] * v[0];
            const size = @sqrt((u[0] * u[0] + u[1] * u[1]) * (v[0] * v[0] + v[1] * v[1]));
            if (@abs(det) > 1e-9 * size) {
                const w = Point{ q.a[0] - p.a[0], q.a[1] - p.a[1] };
                const s = (w[0] * v[1] - w[1] * v[0]) / det;
                const t = (w[0] * u[1] - w[1] * u[0]) / det;
                if (s < -1e-9 or s > 1 + 1e-9 or t < -1e-9 or t > 1 + 1e-9) continue;
                try p.cuts.append(arena, s);
                try q.cuts.append(arena, t);
            } else {
                // Along the same line, each ends the other.
                for ([2]Point{ q.a, q.b }) |e| try p.cuts.append(arena, partOn(p.a, p.b, e) orelse continue);
                for ([2]Point{ p.a, p.b }) |e| try q.cuts.append(arena, partOn(q.a, q.b, e) orelse continue);
            }
        };
        const Key = [4]i64;
        var seen: std.AutoArrayHashMapUnmanaged(Key, [2]Point) = .empty;
        var starts: std.AutoArrayHashMapUnmanaged([2]i64, std.ArrayList(usize)) = .empty;
        for (all.items) |*p| {
            try p.cuts.appendSlice(arena, &.{ 0, 1 });
            std.mem.sort(f64, p.cuts.items, {}, std.sort.asc(f64));
            const u = Point{ p.b[0] - p.a[0], p.b[1] - p.a[1] };
            const len = @sqrt(u[0] * u[0] + u[1] * u[1]);
            for (p.cuts.items[0 .. p.cuts.items.len - 1], p.cuts.items[1..]) |s0, s1| {
                if ((s1 - s0) * len < near) continue;
                const mid = (s0 + s1) / 2;
                const c = Point{ p.a[0] + u[0] * mid, p.a[1] + u[1] * mid };
                const e = Point{ -u[1] / len * near / 4, u[0] / len * near / 4 };
                const right = l.has(.{ c[0] + e[0], c[1] + e[1] });
                if (right == l.has(.{ c[0] - e[0], c[1] - e[1] })) continue;
                var a = Point{ p.a[0] + u[0] * s0, p.a[1] + u[1] * s0 };
                var b = Point{ p.a[0] + u[0] * s1, p.a[1] + u[1] * s1 };
                // The inside is always on the same hand.
                if (!right) std.mem.swap(Point, &a, &b);
                const ka = spot(a);
                const kb = spot(b);
                const at = try seen.getOrPut(arena, .{ ka[0], ka[1], kb[0], kb[1] });
                if (at.found_existing) continue;
                at.value_ptr.* = .{ a, b };
                const from = try starts.getOrPut(arena, ka);
                if (!from.found_existing) from.value_ptr.* = .empty;
                try from.value_ptr.append(arena, at.index);
            }
        }
        const used = try arena.alloc(bool, seen.count());
        @memset(used, false);
        var out: std.ArrayList(Line) = .empty;
        for (0..used.len) |first| {
            if (used[first]) continue;
            var points: std.ArrayList(Point) = .empty;
            var at = first;
            const complete = while (true) {
                used[at] = true;
                const piece = seen.values()[at];
                try points.append(arena, piece[0]);
                if (std.meta.eql(spot(piece[1]), spot(seen.values()[first][0]))) break true;
                const follow = starts.get(spot(piece[1])) orelse {
                    try points.append(arena, piece[1]);
                    break false;
                };
                at = for (follow.items) |i| {
                    if (!used[i]) break i;
                } else {
                    try points.append(arena, piece[1]);
                    break false;
                };
            };
            try out.append(arena, .{ .points = points.items, .closed = complete, .group = 0 });
        }
        return out.items;
    }

    /// Whether a point is inside.
    fn has(l: *const Lines, p: Point) bool {
        var inside = false;
        for (l.ops, 0..) |op, g| {
            var winding: i32 = 0;
            for (l.lines) |v| {
                if (v.group != g) continue;
                for (v.points, 0..) |a, i| {
                    const b = v.points[(i + 1) % v.points.len];
                    if ((a[1] <= p[1]) == (b[1] <= p[1])) continue;
                    if (a[0] + (p[1] - a[1]) / (b[1] - a[1]) * (b[0] - a[0]) > p[0]) winding += if (b[1] > a[1]) 1 else -1;
                }
            }
            inside = apply(op, inside, winding != 0);
        }
        return inside;
    }
};

/// Points that are closer than this are the same.
const near: f64 = 1e-3;

fn spot(p: Point) [2]i64 {
    return .{ @intFromFloat(@round(p[0] / near)), @intFromFloat(@round(p[1] / near)) };
}

/// Where on a line a point is, if it is on it.
fn partOn(a: Point, b: Point, p: Point) ?f64 {
    const u = Point{ b[0] - a[0], b[1] - a[1] };
    const len = u[0] * u[0] + u[1] * u[1];
    const w = Point{ p[0] - a[0], p[1] - a[1] };
    if (@abs(u[0] * w[1] - u[1] * w[0]) > near / 10 * @sqrt(len)) return null;
    const s = (u[0] * w[0] + u[1] * w[1]) / len;
    return if (s > 0 and s < 1) s else null;
}

fn apply(op: Op, a: bool, b: bool) bool {
    return switch (op) {
        .add, .same => a or b,
        .subtract => a and !b,
        .intersect => a and b,
        .exclude => a != b,
    };
}

fn straight(gpa: Allocator, o: Outline, scale: f64) ![]Point {
    var out: std.ArrayList(Point) = .empty;
    errdefer out.deinit(gpa);
    const n = o.nodes.len;
    for (o.nodes, 0..) |p, i| {
        const from = Point{ p[0], p[1] };
        try out.append(gpa, from);
        if (i + 1 == n and !o.closed) break;
        const q = o.nodes[(i + 1) % n];
        if (p[4] == 0 and p[5] == 0 and q[2] == 0 and q[3] == 0) continue;
        const c = [4]Point{ from, .{ p[0] + p[4], p[1] + p[5] }, .{ q[0] + q[2], q[1] + q[3] }, .{ q[0], q[1] } };
        var bend: f64 = 0;
        for (0..2) |k| {
            const x = c[k][0] - 2 * c[k + 1][0] + c[k + 2][0];
            const y = c[k][1] - 2 * c[k + 1][1] + c[k + 2][1];
            bend = @max(bend, @sqrt(x * x + y * y));
        }
        // Within a fiftieth of a pixel of the curve.
        const steps: usize = @intFromFloat(std.math.clamp(@ceil(@sqrt(0.75 * bend * scale / 0.02)), 1, 500));
        for (1..steps) |s| {
            const t = @as(f64, @floatFromInt(s)) / @as(f64, @floatFromInt(steps));
            const u = 1 - t;
            const k = [4]f64{ u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t };
            var at: Point = @splat(0);
            for (c, k) |v, w| for (0..2) |d| {
                at[d] += v[d] * w;
            };
            try out.append(gpa, at);
        }
    }
    return out.toOwnedSlice(gpa);
}

const Edge = struct { a: Point, b: Point, down: i32, group: usize };

fn addEdge(gpa: Allocator, edges: *std.ArrayList(Edge), p: Point, q: Point, group: usize) !void {
    if (p[1] == q[1]) return;
    try edges.append(gpa, if (p[1] < q[1]) .{ .a = p, .b = q, .down = 1, .group = group } else .{ .a = q, .b = p, .down = -1, .group = group });
}

/// Coverage for groups of outlines that overlap in any way. Exact from left to right, and in 32 steps from
/// top to bottom.
fn scan(gpa: Allocator, edges: []Edge, ops: []const Op, r: Rect) ![]f32 {
    const w: usize = @intCast(r.w);
    const h: usize = @intCast(r.h);
    const out = try gpa.alloc(f32, w * h);
    errdefer gpa.free(out);
    @memset(out, 0);
    std.mem.sort(Edge, edges, {}, struct {
        fn f(_: void, x: Edge, y: Edge) bool {
            return x.a[1] < y.a[1];
        }
    }.f);
    var active: std.ArrayList(usize) = .empty;
    defer active.deinit(gpa);
    const Cross = struct { x: f64, down: i32, group: usize };
    var crosses: std.ArrayList(Cross) = .empty;
    defer crosses.deinit(gpa);
    const winding = try gpa.alloc(i32, ops.len);
    defer gpa.free(winding);
    var next: usize = 0;
    const steps = 32;
    for (0..h * steps) |i| {
        const y = @as(f64, @floatFromInt(r.y)) + (@as(f64, @floatFromInt(i)) + 0.5) / steps;
        while (next < edges.len and edges[next].a[1] <= y) : (next += 1) try active.append(gpa, next);
        crosses.clearRetainingCapacity();
        var k: usize = 0;
        while (k < active.items.len) {
            const e = &edges[active.items[k]];
            if (e.b[1] <= y) {
                _ = active.swapRemove(k);
                continue;
            }
            const x = e.a[0] + (y - e.a[1]) / (e.b[1] - e.a[1]) * (e.b[0] - e.a[0]);
            try crosses.append(gpa, .{ .x = std.math.clamp(x - @as(f64, @floatFromInt(r.x)), 0, @as(f64, @floatFromInt(w))), .down = e.down, .group = e.group });
            k += 1;
        }
        std.mem.sort(Cross, crosses.items, {}, struct {
            fn f(_: void, a: Cross, b: Cross) bool {
                return a.x < b.x;
            }
        }.f);
        @memset(winding, 0);
        const row = out[i / steps * w ..][0..w];
        var from: ?f64 = null;
        for (crosses.items) |c| {
            winding[c.group] += c.down;
            var inside = false;
            for (ops, winding) |op, v| inside = apply(op, inside, v != 0);
            if (inside and from == null) from = c.x;
            if (!inside) if (from) |f| {
                span(row, f, c.x, 1.0 / @as(f32, steps));
                from = null;
            };
        }
    }
    for (out) |*v| v.* = @min(1, v.*);
    return out;
}

fn span(row: []f32, from: f64, to: f64, k: f32) void {
    if (to <= from) return;
    const first: usize = @intFromFloat(from);
    const last = @min(row.len - 1, @as(usize, @intFromFloat(to)));
    if (first >= row.len) return;
    for (row[first .. last + 1], first..) |*v, x| {
        const left: f64 = @floatFromInt(x);
        v.* += @as(f32, @floatCast(@max(0, @min(to, left + 1) - @max(from, left)))) * k;
    }
}

pub const Position = enum { outside, center, inside };
pub const Cap = enum { butt, round, square };
pub const Join = enum { miter, round, bevel };
/// Longest pointed corner, as a multiple of the line's width.
pub const miter_limit = 4;

/// How a line is drawn along an outline.
pub const Pen = struct {
    width: f64,
    cap: Cap = .butt,
    join: Join = .miter,
    /// Length of a dash and of the gap after it. No dashes when either is 0.
    dash: [2]f64 = .{ 0, 0 },
};

const max_dashes = 20_000;

/// The areas that a line covers. They overlap, and all go around in the same direction.
const Areas = struct {
    gpa: Allocator,
    edges: std.ArrayList(Edge) = .empty,
    m: Matrix,
    disc: []const Point,
    lo: Point = @splat(std.math.inf(f64)),
    hi: Point = @splat(-std.math.inf(f64)),

    fn put(a: *Areas, points: []const Point) !void {
        var sum: f64 = 0;
        for (points, 0..) |p, i| {
            const q = points[(i + 1) % points.len];
            sum += p[0] * q[1] - p[1] * q[0];
        }
        const flip = (sum < 0) != (a.m.a * a.m.d - a.m.b * a.m.c < 0);
        for (points, 0..) |p, i| {
            const q = points[(i + 1) % points.len];
            const s = a.m.map(p[0], p[1]);
            const e = a.m.map(q[0], q[1]);
            a.lo = .{ @min(a.lo[0], s[0]), @min(a.lo[1], s[1]) };
            a.hi = .{ @max(a.hi[0], s[0]), @max(a.hi[1], s[1]) };
            try if (flip) addEdge(a.gpa, &a.edges, e, s, 0) else addEdge(a.gpa, &a.edges, s, e, 0);
        }
    }

    fn dot(a: *Areas, p: Point) !void {
        const all = try a.gpa.alloc(Point, a.disc.len);
        defer a.gpa.free(all);
        for (all, a.disc) |*o, d| o.* = .{ p[0] + d[0], p[1] + d[1] };
        try a.put(all);
    }

    /// One line without gaps.
    fn trace(a: *Areas, all: []const Point, closed: bool, pen: Pen) !void {
        var points: std.ArrayList(Point) = .empty;
        defer points.deinit(a.gpa);
        for (all) |p| {
            if (points.items.len > 0 and same(points.getLast(), p)) continue;
            try points.append(a.gpa, p);
        }
        while (closed and points.items.len > 1 and same(points.items[0], points.getLast())) _ = points.pop();
        const p = points.items;
        const half = pen.width / 2;
        if (p.len == 1) {
            // A line without a length shows only with ends that stick out.
            if (pen.cap == .round) try a.dot(p[0]);
            if (pen.cap == .square) try a.put(&.{ .{ p[0][0] - half, p[0][1] - half }, .{ p[0][0] + half, p[0][1] - half }, .{ p[0][0] + half, p[0][1] + half }, .{ p[0][0] - half, p[0][1] + half } });
            return;
        }
        if (p.len == 0) return;
        const around_ = closed and p.len > 2;
        const count = if (around_) p.len else p.len - 1;
        for (0..count) |i| {
            var s = p[i];
            var e = p[(i + 1) % p.len];
            const u = way(s, e);
            if (!around_ and pen.cap == .square) {
                if (i == 0) s = .{ s[0] - u[0] * half, s[1] - u[1] * half };
                if (i + 1 == count) e = .{ e[0] + u[0] * half, e[1] + u[1] * half };
            }
            const n = Point{ -u[1] * half, u[0] * half };
            try a.put(&.{ .{ s[0] + n[0], s[1] + n[1] }, .{ e[0] + n[0], e[1] + n[1] }, .{ e[0] - n[0], e[1] - n[1] }, .{ s[0] - n[0], s[1] - n[1] } });
        }
        if (!around_ and pen.cap == .round) {
            try a.dot(p[0]);
            try a.dot(p[p.len - 1]);
        }
        for (0..p.len) |i| {
            if (!around_ and (i == 0 or i + 1 == p.len)) continue;
            try a.bend(p[(i + p.len - 1) % p.len], p[i], p[(i + 1) % p.len], half, pen.join);
        }
    }

    fn bend(a: *Areas, before: Point, p: Point, after: Point, half: f64, join: Join) !void {
        const u = way(before, p);
        const v = way(p, after);
        const cross = u[0] * v[1] - u[1] * v[0];
        const dot_ = u[0] * v[0] + u[1] * v[1];
        if (@abs(cross) < 1e-6 and dot_ > 0) return;
        // The curve itself is made of many small corners, which need no circle each.
        if (join == .round and dot_ < 0.99) return a.dot(p);
        const side: f64 = if (cross > 0) -half else half;
        const s = Point{ p[0] - u[1] * side, p[1] + u[0] * side };
        const e = Point{ p[0] - v[1] * side, p[1] + v[0] * side };
        // Sharp corners would reach far beyond the shape.
        const long = 2 / (1 + dot_);
        if (join == .bevel and dot_ < 0.99 or !(long <= miter_limit * miter_limit)) return a.put(&.{ p, s, e });
        const k = side / (1 + dot_);
        try a.put(&.{ p, s, .{ p[0] - (u[1] + v[1]) * k, p[1] + (u[0] + v[0]) * k }, e });
    }
};

fn same(a: Point, b: Point) bool {
    return @abs(a[0] - b[0]) < 1e-7 and @abs(a[1] - b[1]) < 1e-7;
}

fn way(a: Point, b: Point) Point {
    const u = Point{ b[0] - a[0], b[1] - a[1] };
    const len = @sqrt(u[0] * u[0] + u[1] * u[1]);
    return .{ u[0] / len, u[1] / len };
}

pub const Covered = struct { area: Rect, cover: []f32 };

/// How much a line along the outlines covers of each pixel, after `m`. Null when there is nothing.
pub fn stroke(gpa: Allocator, lines: []const Line, pen: Pen, m: Matrix, scale: f64) error{ OutOfMemory, TooLarge }!?Covered {
    const n: usize = @intFromFloat(std.math.clamp(@ceil(@sqrt(pen.width * scale) * 4), 8, 400));
    const disc = try gpa.alloc(Point, n);
    defer gpa.free(disc);
    // Just outside the circle, so that it has the same size.
    const step = 2 * std.math.pi / @as(f64, @floatFromInt(n));
    const radius = pen.width / 2 * @sqrt(step / @sin(step));
    for (disc, 0..) |*p, i| p.* = .{ @cos(step * @as(f64, @floatFromInt(i))) * radius, @sin(step * @as(f64, @floatFromInt(i))) * radius };
    var a: Areas = .{ .gpa = gpa, .m = m, .disc = disc };
    defer a.edges.deinit(gpa);
    for (lines) |l| try dashes(&a, l, pen);
    if (a.edges.items.len == 0) return null;
    for (a.lo ++ a.hi) |v| if (!(@abs(v) < 1e6)) return error.TooLarge;
    const x: i32 = @intFromFloat(@floor(a.lo[0]));
    const y: i32 = @intFromFloat(@floor(a.lo[1]));
    const r: Rect = .{ .x = x, .y = y, .w = @as(i32, @intFromFloat(@ceil(a.hi[0]))) - x, .h = @as(i32, @intFromFloat(@ceil(a.hi[1]))) - y };
    if (r.empty()) return null;
    if (@as(i64, r.w) * r.h > @import("document.zig").max_pixels) return error.TooLarge;
    return .{ .area = r, .cover = try scan(gpa, a.edges.items, &.{.add}, r) };
}

fn dashes(a: *Areas, l: Line, pen: Pen) !void {
    const p = l.points;
    const count = if (l.closed) p.len else p.len - 1;
    var total: f64 = 0;
    for (0..count) |i| {
        const q = p[(i + 1) % p.len];
        total += @sqrt((q[0] - p[i][0]) * (q[0] - p[i][0]) + (q[1] - p[i][1]) * (q[1] - p[i][1]));
    }
    const both = pen.dash[0] + pen.dash[1];
    if (!(pen.dash[0] > 0 and pen.dash[1] > 0) or total == 0 or total / both > max_dashes) return a.trace(p, l.closed, pen);
    const gpa = a.gpa;
    var now: std.ArrayList(Point) = .empty;
    defer now.deinit(gpa);
    // The first dash of a closed line waits, because the last one can go over into it.
    var first: std.ArrayList(Point) = .empty;
    defer first.deinit(gpa);
    var waits = l.closed;
    var on = true;
    var left = pen.dash[0];
    try now.append(gpa, p[0]);
    for (0..count) |i| {
        const q = p[(i + 1) % p.len];
        const len = @sqrt((q[0] - p[i][0]) * (q[0] - p[i][0]) + (q[1] - p[i][1]) * (q[1] - p[i][1]));
        if (len == 0) continue;
        var at: f64 = 0;
        while (len - at > left + 1e-9) {
            at += left;
            const c = Point{ p[i][0] + (q[0] - p[i][0]) * at / len, p[i][1] + (q[1] - p[i][1]) * at / len };
            if (on) {
                try now.append(gpa, c);
                if (waits) {
                    try first.appendSlice(gpa, now.items);
                    waits = false;
                } else try a.trace(now.items, false, pen);
                now.clearRetainingCapacity();
            } else {
                now.clearRetainingCapacity();
                try now.append(gpa, c);
            }
            on = !on;
            left = if (on) pen.dash[0] else pen.dash[1];
        }
        left -= len - at;
        if (on) try now.append(gpa, q);
    }
    if (on and now.items.len > 1) {
        if (first.items.len > 1) {
            try now.appendSlice(gpa, first.items[1..]);
            first.clearRetainingCapacity();
        }
        try a.trace(now.items, false, pen);
    }
    if (first.items.len > 0) try a.trace(first.items, false, pen);
}

/// Collects outlines that are drawn step by step, as fonts do, through (a·x + c·y + e, b·x + d·y + f). All of
/// them are one group, where the direction makes holes.
pub const Builder = struct {
    gpa: Allocator,
    m: [6]f64 = .{ 1, 0, 0, 1, 0, 0 },
    all: std.ArrayList(Outline) = .empty,
    now: std.ArrayList(Node) = .empty,
    /// The last point, before `m`.
    at: Point = @splat(0),

    pub fn deinit(b: *Builder) void {
        for (b.all.items) |o| b.gpa.free(o.nodes);
        b.all.deinit(b.gpa);
        b.now.deinit(b.gpa);
    }

    /// The caller owns the result.
    pub fn take(b: *Builder) ![]const Outline {
        try b.close();
        return b.all.toOwnedSlice(b.gpa);
    }

    fn turn(b: *const Builder, x: f64, y: f64) [2]f32 {
        return .{ @floatCast(b.m[0] * x + b.m[2] * y), @floatCast(b.m[1] * x + b.m[3] * y) };
    }

    fn add(b: *Builder, x: f64, y: f64) !void {
        const p = b.turn(x, y);
        try b.now.append(b.gpa, .{ @floatCast(p[0] + b.m[4]), @floatCast(p[1] + b.m[5]), 0, 0, 0, 0 });
        b.at = .{ x, y };
    }

    pub fn move(b: *Builder, x: f64, y: f64) !void {
        try b.close();
        try b.add(x, y);
    }

    pub fn line(b: *Builder, x: f64, y: f64) !void {
        if (b.now.items.len == 0) try b.add(b.at[0], b.at[1]);
        try b.add(x, y);
    }

    pub fn cubic(b: *Builder, c: Point, d: Point, to: Point) !void {
        if (b.now.items.len == 0) try b.add(b.at[0], b.at[1]);
        const n = &b.now.items[b.now.items.len - 1];
        // Seen from the points as they are kept, so that handles that were written come back unchanged.
        const from: [2]f32 = .{ @floatCast(b.at[0]), @floatCast(b.at[1]) };
        const end_: [2]f32 = .{ @floatCast(to[0]), @floatCast(to[1]) };
        n[4..6].* = b.turn(c[0] - from[0], c[1] - from[1]);
        try b.add(to[0], to[1]);
        b.now.items[b.now.items.len - 1][2..4].* = b.turn(d[0] - end_[0], d[1] - end_[1]);
    }

    pub fn quadratic(b: *Builder, c: Point, to: Point) !void {
        const from = b.at;
        try b.cubic(
            .{ from[0] + (c[0] - from[0]) * 2 / 3, from[1] + (c[1] - from[1]) * 2 / 3 },
            .{ to[0] + (c[0] - to[0]) * 2 / 3, to[1] + (c[1] - to[1]) * 2 / 3 },
            to,
        );
    }

    pub fn close(b: *Builder) !void {
        try b.end(true);
    }

    pub fn end(b: *Builder, closed: bool) !void {
        const n = b.now.items;
        if (closed and n.len > 1) {
            // The end is often the start again.
            const last = n[n.len - 1];
            if (@abs(last[0] - n[0][0]) < 1e-4 and @abs(last[1] - n[0][1]) < 1e-4) {
                n[0][2..4].* = last[2..4].*;
                b.now.items.len -= 1;
            }
        }
        if (b.now.items.len > 1) {
            const own = try b.gpa.dupe(Node, b.now.items);
            errdefer b.gpa.free(own);
            try b.all.append(b.gpa, .{ .op = if (b.all.items.len == 0) .add else .same, .closed = closed, .nodes = own });
        }
        b.now.clearRetainingCapacity();
    }
};
