//! Changing the shape of layers, in steps of a few milliseconds.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const source = @import("source.zig");
const transform = @import("transform.zig");
const Matrix = transform.Matrix;

const area = tile.size * tile.size;

/// Maps a rectangle to any four corners that make a convex shape, keeping straight lines straight.
pub const Quad = struct {
    /// From the result back to the rectangle, in homogeneous coordinates.
    inv: [9]f64,
    corners: [4][2]f64,

    /// `to` starts at the top left and goes around clockwise.
    pub fn init(from: Rect, to: [4][2]f64) doc.Error!Quad {
        var sign: f64 = 0;
        for (0..4) |i| {
            const a = to[i];
            const b = to[(i + 1) % 4];
            const c = to[(i + 2) % 4];
            const turn = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]);
            if (!(@abs(turn) > 1e-3) or sign * turn < 0) return error.InvalidParams;
            sign = turn;
        }
        // The way from the unit square to the four corners.
        const dx1 = to[1][0] - to[2][0];
        const dx2 = to[3][0] - to[2][0];
        const dx3 = to[0][0] - to[1][0] + to[2][0] - to[3][0];
        const dy1 = to[1][1] - to[2][1];
        const dy2 = to[3][1] - to[2][1];
        const dy3 = to[0][1] - to[1][1] + to[2][1] - to[3][1];
        const det = dx1 * dy2 - dx2 * dy1;
        const g = (dx3 * dy2 - dx2 * dy3) / det;
        const h = (dx1 * dy3 - dx3 * dy1) / det;
        const w: f64 = @floatFromInt(from.w);
        const t: f64 = @floatFromInt(from.h);
        const x: f64 = @floatFromInt(from.x);
        const y: f64 = @floatFromInt(from.y);
        // Followed after the rectangle becomes the unit square.
        const u = [9]f64{
            to[1][0] - to[0][0] + g * to[1][0], to[3][0] - to[0][0] + h * to[3][0], to[0][0],
            to[1][1] - to[0][1] + g * to[1][1], to[3][1] - to[0][1] + h * to[3][1], to[0][1],
            g,                                  h,                                  1,
        };
        var m: [9]f64 = undefined;
        for (0..3) |i| {
            m[i * 3] = u[i * 3] / w;
            m[i * 3 + 1] = u[i * 3 + 1] / t;
            m[i * 3 + 2] = u[i * 3 + 2] - u[i * 3] / w * x - u[i * 3 + 1] / t * y;
        }
        const inv = [9]f64{
            m[4] * m[8] - m[5] * m[7], m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4],
            m[5] * m[6] - m[3] * m[8], m[0] * m[8] - m[2] * m[6], m[2] * m[3] - m[0] * m[5],
            m[3] * m[7] - m[4] * m[6], m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3],
        };
        // Points in front have a positive divisor.
        const mid = inv[6] * (to[0][0] + to[2][0]) / 2 + inv[7] * (to[0][1] + to[2][1]) / 2 + inv[8];
        var q: Quad = .{ .inv = inv, .corners = to };
        if (mid < 0) for (&q.inv) |*v| {
            v.* = -v.*;
        };
        return q;
    }

    /// Where a point of the result comes from. Null beyond the horizon.
    pub fn back(q: *const Quad, x: f64, y: f64) ?[2]f64 {
        const m = &q.inv;
        const d = m[6] * x + m[7] * y + m[8];
        if (!(d > 1e-12)) return null;
        return .{ (m[0] * x + m[1] * y + m[2]) / d, (m[3] * x + m[4] * y + m[5]) / d };
    }
};

const Triangle = struct { to: [3][2]f64, from: [3][2]f64 };

pub const Map = union(enum) {
    matrix: Matrix,
    quad: Quad,
    /// Owned.
    mesh: []Triangle,

    pub fn deinit(m: *Map, gpa: Allocator) void {
        if (m.* == .mesh) gpa.free(m.mesh);
    }
};

/// The matrix that takes the rectangle to three of the corners, without rounding errors where it is a simple one.
fn affine(from: Rect, tl: [2]f64, tr: [2]f64, bl: [2]f64) Matrix {
    const w: f64 = @floatFromInt(from.w);
    const h: f64 = @floatFromInt(from.h);
    const x: f64 = @floatFromInt(from.x);
    const y: f64 = @floatFromInt(from.y);
    var m: Matrix = .{ .a = (tr[0] - tl[0]) / w, .b = (tr[1] - tl[1]) / w, .c = (bl[0] - tl[0]) / h, .d = (bl[1] - tl[1]) / h };
    m.e = tl[0] - m.a * x - m.c * y;
    m.f = tl[1] - m.b * x - m.d * y;
    return m;
}

fn near(a: [2]f64, b: [2]f64) bool {
    return @abs(a[0] - b[0]) < 1e-9 and @abs(a[1] - b[1]) < 1e-9;
}

fn checked(points: []const [2]f64) doc.Error!void {
    for (points) |p| for (p) |v| if (!(@abs(v) < 1e6)) return error.InvalidParams;
}

pub fn distortion(from: Rect, to: [4][2]f64) doc.Error!Map {
    try checked(&to);
    const q: Quad = try .init(from, to);
    // A slanted box needs no perspective.
    if (near(.{ to[1][0] + to[3][0] - to[0][0], to[1][1] + to[3][1] - to[0][1] }, to[2])) return .{ .matrix = affine(from, to[0], to[1], to[3]) };
    return .{ .quad = q };
}

/// One value on a smooth curve through `p`, which has `n` parts. Points on a line stay on it.
fn along(p: [4]f64, t: f64) f64 {
    const a = 2 * p[1];
    const b = p[2] - p[0];
    const c = 2 * p[0] - 5 * p[1] + 4 * p[2] - p[3];
    const d = 3 * p[1] - p[0] - 3 * p[2] + p[3];
    return 0.5 * (a + t * (b + t * (c + t * d)));
}

/// `points` go row by row, one more in each direction than there are columns and rows.
pub fn mesh(gpa: Allocator, from: Rect, columns: u32, rows: u32, points: []const [2]f64) doc.Error!Map {
    if (columns < 1 or rows < 1 or columns > 12 or rows > 12 or points.len != (columns + 1) * (rows + 1)) return error.InvalidParams;
    try checked(points);
    const across = columns + 1;
    const plain = affine(from, points[0], points[columns], points[rows * across]);
    const even = for (points, 0..) |p, i| {
        const x = @as(f64, @floatFromInt(from.x)) + @as(f64, @floatFromInt(from.w)) * @as(f64, @floatFromInt(i % across)) / @as(f64, @floatFromInt(columns));
        const y = @as(f64, @floatFromInt(from.y)) + @as(f64, @floatFromInt(from.h)) * @as(f64, @floatFromInt(i / across)) / @as(f64, @floatFromInt(rows));
        if (!near(plain.map(x, y), p)) break false;
    } else true;
    if (even) return if (plain.inverse() == null) error.InvalidParams else .{ .matrix = plain };

    // Small enough parts look round.
    var most: f64 = 0;
    for (points, 0..) |p, i| {
        if (i % across < columns) most = @max(most, @abs(points[i + 1][0] - p[0]) + @abs(points[i + 1][1] - p[1]));
        if (i / across < rows) most = @max(most, @abs(points[i + across][0] - p[0]) + @abs(points[i + across][1] - p[1]));
    }
    const sub: usize = @intFromFloat(std.math.clamp(@ceil(most / 8), 1, 24));
    const w = columns * sub + 1;
    const h = rows * sub + 1;
    const fine = try gpa.alloc([2]f64, w * h);
    defer gpa.free(fine);
    const at = struct {
        /// Beyond the edge, points go on in a straight line.
        fn line(p: []const [2]f64, start: usize, step: usize, n: usize, i: isize, k: usize) f64 {
            if (i < 0) return 2 * p[start][k] - p[start + step][k];
            if (i > n) return 2 * p[start + n * step][k] - p[start + (n - 1) * step][k];
            return p[start + @as(usize, @intCast(i)) * step][k];
        }
    }.line;
    // First along the rows, then between them.
    const wide = try gpa.alloc([2]f64, w * (rows + 1));
    defer gpa.free(wide);
    for (0..rows + 1) |r| for (0..w) |x| {
        const cell = @min(x / sub, columns - 1);
        const t = @as(f64, @floatFromInt(x - cell * sub)) / @as(f64, @floatFromInt(sub));
        for (0..2) |k| {
            var p: [4]f64 = undefined;
            for (&p, 0..) |*o, j| o.* = at(points, r * across, 1, columns, @as(isize, @intCast(cell + j)) - 1, k);
            wide[r * w + x][k] = along(p, t);
        }
    };
    for (0..h) |y| for (0..w) |x| {
        const cell = @min(y / sub, rows - 1);
        const t = @as(f64, @floatFromInt(y - cell * sub)) / @as(f64, @floatFromInt(sub));
        for (0..2) |k| {
            var p: [4]f64 = undefined;
            for (&p, 0..) |*o, j| o.* = at(wide, x, w, rows, @as(isize, @intCast(cell + j)) - 1, k);
            fine[y * w + x][k] = along(p, t);
        }
    };
    const out = try gpa.alloc(Triangle, (w - 1) * (h - 1) * 2);
    for (0..h - 1) |y| for (0..w - 1) |x| {
        var to: [4][2]f64 = undefined;
        var was: [4][2]f64 = undefined;
        for (0..4) |i| {
            const px = x + i % 2;
            const py = y + i / 2;
            to[i] = fine[py * w + px];
            was[i] = .{
                @as(f64, @floatFromInt(from.x)) + @as(f64, @floatFromInt(from.w)) * @as(f64, @floatFromInt(px)) / @as(f64, @floatFromInt(w - 1)),
                @as(f64, @floatFromInt(from.y)) + @as(f64, @floatFromInt(from.h)) * @as(f64, @floatFromInt(py)) / @as(f64, @floatFromInt(h - 1)),
            };
        }
        const i = (y * (w - 1) + x) * 2;
        out[i] = .{ .to = .{ to[0], to[1], to[2] }, .from = .{ was[0], was[1], was[2] } };
        out[i + 1] = .{ .to = .{ to[1], to[3], to[2] }, .from = .{ was[1], was[3], was[2] } };
    };
    return .{ .mesh = out };
}

/// One plane on its way to its new shape.
const Job = struct {
    out: Plane,
    /// For matrices; empty planes have none.
    sampler: ?transform.Sampler = null,
    /// What the old plane holds, and the tiles of the result.
    content: Rect,
    tiles: Rect,
    /// Samples per pixel in each direction.
    n: usize,
    at: i32 = 0,

    fn count(j: *const Job) i32 {
        return j.tiles.w * j.tiles.h;
    }
};

pub const Warp = struct {
    /// The layers to change, without those inside them. Owned.
    ids: []u32,
    map: Map,
    node: usize = 0,
    /// Pixels, mask, filter mask.
    which: usize = 0,
    ready: [3]?Plane = @splat(null),
    job: ?Job = null,

    /// Takes over `map`, also when it fails.
    pub fn init(gpa: Allocator, d: *const Document, ids: []const u32, map: Map) doc.Error!Warp {
        var m = map;
        errdefer m.deinit(gpa);
        var w: Warp = .{ .ids = &.{}, .map = m };
        if (m != .matrix) for (d.nodes.items) |*n| {
            for (ids) |id| if (d.inside(n.id, id) and n.source != null) return error.Generated;
        };
        w.ids = try gpa.dupe(u32, ids);
        return w;
    }

    pub fn deinit(w: *Warp, gpa: Allocator) void {
        gpa.free(w.ids);
        w.map.deinit(gpa);
        for (&w.ready) |*p| if (p.*) |*q| q.deinit(gpa);
        if (w.job) |*j| j.out.deinit(gpa);
    }

    pub fn progress(w: *const Warp, d: *const Document) f64 {
        const part: f64 = if (w.job) |*j| @as(f64, @floatFromInt(j.at)) / @as(f64, @floatFromInt(@max(1, j.count()))) else 0;
        return @min(1, (@as(f64, @floatFromInt(w.node)) + (@as(f64, @floatFromInt(w.which)) + part) / 3) / @as(f64, @floatFromInt(@max(1, d.nodes.items.len))));
    }

    /// Returns whether everything has its new shape.
    pub fn step(w: *Warp, gpa: Allocator, d: *Document) doc.Error!bool {
        if (w.node >= d.nodes.items.len) return true;
        const n = &d.nodes.items[w.node];
        const ours = for (w.ids) |id| {
            if (d.inside(n.id, id)) break true;
        } else false;
        if (!ours) {
            w.node += 1;
            return false;
        }
        if (w.which == 3) {
            try w.finish(gpa, d, n);
            w.node += 1;
            w.which = 0;
            return false;
        }
        const p: *const Plane = switch (w.which) {
            0 => &n.pixels,
            1 => if (n.mask) |*m| m else return w.next(null),
            else => if (n.filter_mask) |*m| m else return w.next(null),
        };
        if (w.job == null) {
            if (w.map == .matrix) {
                const m = local(w.map.matrix, n);
                if (w.which == 0) if (n.source) |s| {
                    var moved = s;
                    moved.matrix = s.matrix.then(m);
                    return w.next(if (s.what == .cover) try n.pixels.clone(gpa) else try source.renderAs(gpa, moved, d.deep));
                };
                if (transform.exact(m)) return w.next(try transform.rearrange(gpa, p, m));
            }
            w.job = try w.begin(p, n) orelse return w.next(.{ .bpp = p.bpp, .fill = p.fill, .deep = p.deep });
        }
        const j = &w.job.?;
        if (j.at < j.count()) {
            const tx = j.tiles.x + @mod(j.at, j.tiles.w);
            const ty = j.tiles.y + @divFloor(j.at, j.tiles.w);
            const buf = try gpa.alloc(u16, area * @as(usize, p.bpp));
            defer gpa.free(buf);
            const r: Rect = .{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size };
            if (j.sampler) |*s| {
                // The document can have moved in memory since the last step.
                s.p = p;
                s.read(u16, r, buf);
            } else try w.read(gpa, j, p, n, r, buf);
            try j.out.writeWide(gpa, r, buf);
            j.at += 1;
            return false;
        }
        j.out.trim(gpa);
        const out = j.out;
        w.job = null;
        return w.next(out);
    }

    fn next(w: *Warp, p: ?Plane) bool {
        w.ready[w.which] = p;
        w.which += 1;
        return false;
    }

    fn finish(w: *Warp, gpa: Allocator, d: *Document, n: *doc.Node) !void {
        if (w.map == .matrix) if (n.source) |*s| {
            s.matrix = s.matrix.then(local(w.map.matrix, n));
        };
        n.pixels.deinit(gpa);
        n.pixels = w.ready[0].?;
        for ([2]*?Plane{ &n.mask, &n.filter_mask }, w.ready[1..]) |place, new| if (place.*) |*m| {
            m.deinit(gpa);
            place.* = new.?;
        };
        w.ready = @splat(null);
        n.x = 0;
        n.y = 0;
        d.shiftVersions(n.id, null);
    }

    /// The node's own offset becomes part of the matrix.
    fn local(m: Matrix, n: *const doc.Node) Matrix {
        var out = m;
        const o = m.map(@floatFromInt(n.x), @floatFromInt(n.y));
        out.e = o[0];
        out.f = o[1];
        return out;
    }

    fn begin(w: *const Warp, p: *const Plane, n: *const doc.Node) doc.Error!?Job {
        const c = transform.content(p) orelse return null;
        var lo: [2]f64 = @splat(std.math.inf(f64));
        var hi: [2]f64 = @splat(-std.math.inf(f64));
        var sampler: ?transform.Sampler = null;
        var samples: usize = 3;
        switch (w.map) {
            .matrix => |m| {
                sampler = try transform.Sampler.init(p, local(m, n)) orelse return null;
                lo = sampler.?.lo;
                hi = sampler.?.hi;
            },
            .quad => |*q| {
                // Everything lies between the corners, but for masks that reach further, which can only hide there.
                var shrink: f64 = 1;
                for (q.corners, 0..) |a, i| {
                    grow(&lo, &hi, a);
                    const b = q.corners[(i + 1) % 4];
                    const from = q.back(a[0], a[1]).?;
                    const to = q.back(b[0], b[1]).?;
                    shrink = @max(shrink, dist(from, to) / dist(a, b));
                }
                samples = @intFromFloat(std.math.clamp(@ceil(shrink), 3, 12));
            },
            .mesh => |all| {
                var shrink: f64 = 1;
                for (all) |*t| {
                    for (t.to) |q| grow(&lo, &hi, q);
                    shrink = @max(shrink, @min(12, dist(t.from[0], t.from[1]) / @max(1e-6, dist(t.to[0], t.to[1]))));
                }
                samples = @intFromFloat(std.math.clamp(@ceil(shrink), 3, 8));
            },
        }
        for (0..2) |i| if (!(lo[i] > -1e6 and hi[i] < 1e6)) return error.TooLarge;
        if ((hi[0] - lo[0]) * (hi[1] - lo[1]) > 4 * doc.max_pixels) return error.TooLarge;
        const x: i32 = @intFromFloat(@floor(lo[0] / tile.size));
        const y: i32 = @intFromFloat(@floor(lo[1] / tile.size));
        return .{
            .out = .{ .bpp = p.bpp, .fill = p.fill, .deep = p.deep },
            .sampler = sampler,
            .content = c,
            .tiles = .{ .x = x, .y = y, .w = @as(i32, @intFromFloat(@ceil(hi[0] / tile.size))) - x, .h = @as(i32, @intFromFloat(@ceil(hi[1] / tile.size))) - y },
            .n = samples,
        };
    }

    fn read(w: *const Warp, gpa: Allocator, j: *const Job, p: *const Plane, n: *const doc.Node, r: Rect, out: []u16) !void {
        const sums = try gpa.alloc([4]f64, area);
        defer gpa.free(sums);
        @memset(sums, @splat(0));
        const hits = try gpa.alloc(u16, area);
        defer gpa.free(hits);
        @memset(hits, 0);
        const c: Sample = .{ .p = p, .c = j.content, .dx = @floatFromInt(n.x), .dy = @floatFromInt(n.y) };
        const k: f64 = @floatFromInt(j.n);
        switch (w.map) {
            .matrix => unreachable,
            .quad => |*q| for (0..area * j.n * j.n) |i| {
                const o = i / (j.n * j.n);
                const s = i % (j.n * j.n);
                const x = @as(f64, @floatFromInt(r.x + @as(i32, @intCast(o % tile.size)))) + (@as(f64, @floatFromInt(s % j.n)) + 0.5) / k;
                const y = @as(f64, @floatFromInt(r.y + @as(i32, @intCast(o / tile.size)))) + (@as(f64, @floatFromInt(s / j.n)) + 0.5) / k;
                const from = q.back(x, y) orelse continue;
                c.add(from, &sums[o]);
                hits[o] += 1;
            },
            .mesh => |all| for (all) |*t| {
                // In samples, from the corner of the tile.
                var v: [3][2]f64 = undefined;
                var lo: [2]f64 = @splat(std.math.inf(f64));
                var hi: [2]f64 = @splat(-std.math.inf(f64));
                for (&v, t.to) |*o, q| {
                    o.* = .{ (q[0] - @as(f64, @floatFromInt(r.x))) * k - 0.5, (q[1] - @as(f64, @floatFromInt(r.y))) * k - 0.5 };
                    grow(&lo, &hi, o.*);
                }
                const side = @as(f64, tile.size) * k - 1;
                if (hi[0] < 0 or hi[1] < 0 or lo[0] > side or lo[1] > side) continue;
                const det = (v[1][0] - v[0][0]) * (v[2][1] - v[0][1]) - (v[1][1] - v[0][1]) * (v[2][0] - v[0][0]);
                if (@abs(det) < 1e-12) continue;
                const x0: usize = @intFromFloat(@ceil(@max(0, lo[0])));
                const x1: usize = @intFromFloat(@floor(@min(side, hi[0])));
                const y0: usize = @intFromFloat(@ceil(@max(0, lo[1])));
                const y1: usize = @intFromFloat(@floor(@min(side, hi[1])));
                var y = y0;
                while (y <= y1) : (y += 1) {
                    var x = x0;
                    while (x <= x1) : (x += 1) {
                        const px = @as(f64, @floatFromInt(x)) - v[0][0];
                        const py = @as(f64, @floatFromInt(y)) - v[0][1];
                        const a = (px * (v[2][1] - v[0][1]) - py * (v[2][0] - v[0][0])) / det;
                        const b = (py * (v[1][0] - v[0][0]) - px * (v[1][1] - v[0][1])) / det;
                        // Samples on a line between two triangles count for both, which `hits` evens out.
                        if (a < -1e-9 or b < -1e-9 or a + b > 1 + 1e-9) continue;
                        const o = (y / j.n) * tile.size + x / j.n;
                        if (hits[o] == std.math.maxInt(u16)) continue;
                        hits[o] += 1;
                        c.add(.{
                            t.from[0][0] + a * (t.from[1][0] - t.from[0][0]) + b * (t.from[2][0] - t.from[0][0]),
                            t.from[0][1] + a * (t.from[1][1] - t.from[0][1]) + b * (t.from[2][1] - t.from[0][1]),
                        }, &sums[o]);
                    }
                }
            },
        }
        const total = k * k;
        for (sums, hits, 0..) |*s, h, i| {
            if (p.bpp == 1) {
                // A mask goes on as before where nothing was moved to.
                out[i] = if (h == 0) tile.widen(p.fill) else transform.kept(u16, s[0] / @as(f64, @floatFromInt(h)));
                continue;
            }
            const o = out[i * 4 ..][0..4];
            for (0..3) |q| o[q] = if (s[3] > 0) transform.kept(u16, s[q] / s[3]) else 0;
            o[3] = transform.kept(u16, s[3] / @max(total, @as(f64, @floatFromInt(h))) * 255);
            if (o[3] == 0) o.* = @splat(0);
        }
    }
};

const Sample = struct {
    p: *const Plane,
    c: Rect,
    /// Where the layer is.
    dx: f64,
    dy: f64,

    fn add(s: *const Sample, from: [2]f64, sum: *[4]f64) void {
        const x = from[0] - s.dx;
        const y = from[1] - s.dy;
        const x0: f64 = @floatFromInt(s.c.x);
        const y0: f64 = @floatFromInt(s.c.y);
        const x1: f64 = @floatFromInt(s.c.x + s.c.w);
        const y1: f64 = @floatFromInt(s.c.y + s.c.h);
        // Rounding must not open the edge.
        if (x < x0 - 1e-6 or y < y0 - 1e-6 or x > x1 + 1e-6 or y > y1 + 1e-6) {
            if (s.p.bpp == 1) sum[0] += @floatFromInt(s.p.fill);
            return;
        }
        const v = transform.bilinear(s.p, std.math.clamp(x - 0.5, x0, x1 - 1), std.math.clamp(y - 0.5, y0, y1 - 1));
        for (sum, v) |*o, q| o.* += q;
    }
};

fn grow(lo: *[2]f64, hi: *[2]f64, p: [2]f64) void {
    for (0..2) |i| {
        lo[i] = @min(lo[i], p[i]);
        hi[i] = @max(hi[i], p[i]);
    }
}

fn dist(a: [2]f64, b: [2]f64) f64 {
    return @sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]));
}
