//! Fills outlines with exact area coverage.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Rect = @import("tile.zig").Rect;

pub const Point = [2]f64;

/// Closed outlines, one after another.
pub const Path = struct {
    points: std.ArrayList(Point) = .empty,
    /// Where each outline ends in `points`.
    ends: std.ArrayList(usize) = .empty,

    pub fn deinit(p: *Path, gpa: Allocator) void {
        p.points.deinit(gpa);
        p.ends.deinit(gpa);
    }

    pub fn close(p: *Path, gpa: Allocator) !void {
        const start = if (p.ends.items.len == 0) 0 else p.ends.items[p.ends.items.len - 1];
        if (p.points.items.len > start) try p.ends.append(gpa, p.points.items.len);
    }

    /// The whole pixels that the outlines touch.
    pub fn bounds(p: *const Path) ?Rect {
        if (p.points.items.len == 0) return null;
        var lo: Point = @splat(std.math.inf(f64));
        var hi: Point = @splat(-std.math.inf(f64));
        for (p.points.items) |q| for (0..2) |i| {
            if (!(@abs(q[i]) < 1e6)) return null;
            lo[i] = @min(lo[i], q[i]);
            hi[i] = @max(hi[i], q[i]);
        };
        const x: i32 = @intFromFloat(@floor(lo[0]));
        const y: i32 = @intFromFloat(@floor(lo[1]));
        return .{ .x = x, .y = y, .w = @as(i32, @intFromFloat(@ceil(hi[0]))) - x, .h = @as(i32, @intFromFloat(@ceil(hi[1]))) - y };
    }
};

/// Coverage in 0..1 for every pixel of `r`, which must contain the path. Areas inside several outlines
/// of the same direction are filled once; an outline of the opposite direction cuts a hole.
pub fn fill(gpa: Allocator, path: *const Path, r: Rect) ![]f32 {
    const w: usize = @intCast(r.w);
    const h: usize = @intCast(r.h);
    // Each cell holds the change of coverage from the cell on its left.
    const stride = w + 2;
    const cells = try gpa.alloc(f32, stride * h);
    defer gpa.free(cells);
    @memset(cells, 0);
    var start: usize = 0;
    for (path.ends.items) |end| {
        const pts = path.points.items[start..end];
        for (pts, 0..) |a, i| edge(cells, stride, r, a, pts[(i + 1) % pts.len]);
        start = end;
    }
    const out = try gpa.alloc(f32, w * h);
    for (0..h) |y| {
        var sum: f32 = 0;
        for (out[y * w ..][0..w], cells[y * stride ..][0..w]) |*o, c| {
            sum += c;
            o.* = @min(1, @abs(sum));
        }
    }
    return out;
}

fn edge(cells: []f32, stride: usize, r: Rect, from: Point, to: Point) void {
    if (from[1] == to[1]) return;
    const down: f64 = if (from[1] < to[1]) 1 else -1;
    const a = if (down > 0) from else to;
    const b = if (down > 0) to else from;
    const ox: f64 = @floatFromInt(r.x);
    const oy: f64 = @floatFromInt(r.y);
    const limit: f64 = @floatFromInt(r.w);
    const slope = (b[0] - a[0]) / (b[1] - a[1]);
    var y: usize = @intFromFloat(@max(0, @floor(a[1] - oy)));
    while (y < r.h) : (y += 1) {
        const top = @max(@as(f64, @floatFromInt(y)) + oy, a[1]);
        const bottom = @min(@as(f64, @floatFromInt(y + 1)) + oy, b[1]);
        if (bottom <= top) break;
        const p = std.math.clamp(a[0] + (top - a[1]) * slope - ox, 0, limit);
        const q = std.math.clamp(a[0] + (bottom - a[1]) * slope - ox, 0, limit);
        const x0 = @min(p, q);
        const x1 = @max(p, q);
        const row = cells[y * stride ..][0..stride];
        const total = (bottom - top) * down;
        const first: usize = @intFromFloat(x0);
        const last: usize = @intFromFloat(@max(@ceil(x1) - 1, @floor(x0)));
        // Share of `total` that lies left of each pixel's right side, averaged over that pixel.
        var before: f64 = 0;
        for (first..last + 1) |x| {
            const left: f64 = @floatFromInt(x);
            const covered = if (x1 - x0 < 1e-9) left + 1 - x0 else blk: {
                const lo = @max(x0, left);
                const hi = @min(x1, left + 1);
                const done = (lo - x0) / (x1 - x0);
                const part = (hi - lo) / (x1 - x0);
                break :blk done * 1 + part * (left + 1 - (lo + hi) / 2);
            };
            row[x] += @floatCast(total * (covered - before));
            before = covered;
        }
        row[last + 1] += @floatCast(total * (1 - before));
    }
}
