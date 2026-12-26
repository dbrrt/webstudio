//! Moving, scaling and rotating pixels.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const source = @import("source.zig");

/// Maps (x, y) to (a·x + c·y + e, b·x + d·y + f).
pub const Matrix = struct {
    a: f64 = 1,
    b: f64 = 0,
    c: f64 = 0,
    d: f64 = 1,
    e: f64 = 0,
    f: f64 = 0,

    pub fn map(m: Matrix, x: f64, y: f64) [2]f64 {
        return .{ m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f };
    }

    /// The result of `m` followed by `next`.
    pub fn then(m: Matrix, next: Matrix) Matrix {
        const o = next.map(m.e, m.f);
        return .{
            .a = next.a * m.a + next.c * m.b,
            .b = next.b * m.a + next.d * m.b,
            .c = next.a * m.c + next.c * m.d,
            .d = next.b * m.c + next.d * m.d,
            .e = o[0],
            .f = o[1],
        };
    }

    pub fn inverse(m: Matrix) ?Matrix {
        const det = m.a * m.d - m.b * m.c;
        if (!(@abs(det) > 1e-9)) return null;
        return .{
            .a = m.d / det,
            .b = -m.b / det,
            .c = -m.c / det,
            .d = m.a / det,
            .e = (m.c * m.f - m.d * m.e) / det,
            .f = (m.b * m.e - m.a * m.f) / det,
        };
    }

    /// Scales, then rotates clockwise by `degrees`, around a fixed point.
    pub fn around(px: f64, py: f64, sx: f64, sy: f64, degrees: f64) Matrix {
        // Right angles stay exact.
        const q = @mod(degrees, 360);
        const sin: f64 = if (q == 0 or q == 180) 0 else if (q == 90) 1 else if (q == 270) -1 else @sin(std.math.degreesToRadians(q));
        const cos: f64 = if (q == 90 or q == 270) 0 else if (q == 0) 1 else if (q == 180) -1 else @cos(std.math.degreesToRadians(q));
        var m: Matrix = .{ .a = cos * sx, .b = sin * sx, .c = -sin * sy, .d = cos * sy };
        m.e = px - m.a * px - m.c * py;
        m.f = py - m.b * px - m.d * py;
        return m;
    }
};

/// The smallest area containing every pixel that differs from the fill value.
pub fn content(p: *const Plane) ?Rect {
    var lo: [2]i32 = @splat(std.math.maxInt(i32));
    var hi: [2]i32 = @splat(std.math.minInt(i32));
    var it = p.tiles.iterator();
    while (it.next()) |e| {
        const at = [2]i32{ e.key_ptr.x * tile.size, e.key_ptr.y * tile.size };
        // A tile inside what is already known cannot add to it.
        if (at[0] >= lo[0] and at[1] >= lo[1] and at[0] + tile.size - 1 <= hi[0] and at[1] + tile.size - 1 <= hi[1]) continue;
        for (0..tile.size) |y| for (0..tile.size) |x| {
            const i = (y * tile.size + x) * p.bpp;
            const v = if (p.bpp == 4) e.value_ptr.*.data[i + 3] else e.value_ptr.*.data[i];
            if (v == p.fill) continue;
            const q = [2]i32{ e.key_ptr.x * tile.size + @as(i32, @intCast(x)), e.key_ptr.y * tile.size + @as(i32, @intCast(y)) };
            for (0..2) |j| {
                lo[j] = @min(lo[j], q[j]);
                hi[j] = @max(hi[j], q[j]);
            }
        };
    }
    if (hi[0] < lo[0]) return null;
    return .{ .x = lo[0], .y = lo[1], .w = hi[0] - lo[0] + 1, .h = hi[1] - lo[1] + 1 };
}

/// Reads a plane through a matrix. Bilinear, with several samples per pixel when shrinking or rotating.
pub const Sampler = struct {
    p: *const Plane,
    inv: Matrix,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    /// Samples per pixel in each direction.
    n: usize,
    /// Where the result can differ from the fill value.
    lo: [2]f64,
    hi: [2]f64,

    /// Returns null when the plane is empty.
    pub fn init(p: *const Plane, m: Matrix) !?Sampler {
        const src = content(p) orelse return null;
        const inv = m.inverse() orelse return error.InvalidParams;
        const x0: f64 = @floatFromInt(src.x);
        const y0: f64 = @floatFromInt(src.y);
        const x1 = x0 + @as(f64, @floatFromInt(src.w));
        const y1 = y0 + @as(f64, @floatFromInt(src.h));
        var lo: [2]f64 = @splat(std.math.inf(f64));
        var hi: [2]f64 = @splat(-std.math.inf(f64));
        for ([4][2]f64{ .{ x0, y0 }, .{ x1, y0 }, .{ x0, y1 }, .{ x1, y1 } }) |c| {
            const q = m.map(c[0], c[1]);
            for (0..2) |j| {
                lo[j] = @min(lo[j], q[j]);
                hi[j] = @max(hi[j], q[j]);
            }
        }
        for (0..2) |j| if (!(lo[j] > -1e6 and hi[j] < 1e6)) return error.TooLarge;
        if ((hi[0] - lo[0]) * (hi[1] - lo[1]) > 4 * doc.max_pixels) return error.TooLarge;
        const shrink = @max(@sqrt(inv.a * inv.a + inv.b * inv.b), @sqrt(inv.c * inv.c + inv.d * inv.d));
        const turned = (@abs(m.a) > 1e-9 or @abs(m.d) > 1e-9) and (@abs(m.b) > 1e-9 or @abs(m.c) > 1e-9);
        return .{
            .p = p,
            .inv = inv,
            .x0 = x0,
            .y0 = y0,
            .x1 = x1,
            .y1 = y1,
            .n = @intFromFloat(std.math.clamp(@ceil(shrink - 1e-6), @as(f64, if (turned) 3 else 1), 16)),
            .lo = lo,
            .hi = hi,
        };
    }

    /// In 8 or 16 bits.
    pub fn read(s: *const Sampler, comptime T: type, r: Rect, out: []T) void {
        const p = s.p;
        const n = s.n;
        const total: f64 = @floatFromInt(n * n);
        for (0..@intCast(r.h)) |yi| for (0..@intCast(r.w)) |xi| {
            const bx: f64 = @floatFromInt(r.x + @as(i32, @intCast(xi)));
            const by: f64 = @floatFromInt(r.y + @as(i32, @intCast(yi)));
            var sum: [4]f64 = @splat(0);
            for (0..n) |sy| for (0..n) |sx| {
                const q = s.inv.map(
                    bx + (@as(f64, @floatFromInt(sx)) + 0.5) / @as(f64, @floatFromInt(n)),
                    by + (@as(f64, @floatFromInt(sy)) + 0.5) / @as(f64, @floatFromInt(n)),
                );
                if (q[0] < s.x0 or q[1] < s.y0 or q[0] >= s.x1 or q[1] >= s.y1) {
                    if (p.bpp == 1) sum[0] += @floatFromInt(p.fill);
                    continue;
                }
                // Clamping to the content keeps straight edges solid when enlarging.
                const v = bilinear(p, std.math.clamp(q[0] - 0.5, s.x0, s.x1 - 1), std.math.clamp(q[1] - 0.5, s.y0, s.y1 - 1));
                for (&sum, v) |*o, c| o.* += c;
            };
            const o = (yi * @as(usize, @intCast(r.w)) + xi) * p.bpp;
            if (p.bpp == 1) {
                out[o] = kept(T, sum[0] / total);
            } else {
                for (0..3) |i| out[o + i] = if (sum[3] > 0) kept(T, sum[i] / sum[3]) else 0;
                out[o + 3] = kept(T, sum[3] / total * 255);
            }
        };
    }
};

/// A value in 0..255 as it is stored.
pub fn kept(comptime T: type, v: f64) T {
    return @intFromFloat(@round(std.math.clamp(v, 0, 255) * (std.math.maxInt(T) / 255)));
}

/// Whether a matrix only turns by right angles, mirrors, or moves by whole pixels.
pub fn exact(m: Matrix) bool {
    for ([4]f64{ m.a, m.b, m.c, m.d }) |v| if (v != 0 and @abs(v) != 1) return false;
    for ([2]f64{ m.e, m.f }) |v| if (v != @round(v) or @abs(v) > 1 << 21) return false;
    return @abs(m.a) == @abs(m.d) and @abs(m.b) == @abs(m.c) and @abs(m.a) != @abs(m.b);
}

/// Rearranges pixels without changing any.
pub fn rearrange(gpa: Allocator, p: *const Plane, m: Matrix) !Plane {
    var out: Plane = .{ .bpp = p.bpp, .fill = p.fill, .deep = p.deep };
    errdefer out.deinit(gpa);
    const buf = try gpa.alloc(u16, tile.size * tile.size * @as(usize, p.bpp));
    defer gpa.free(buf);
    const step = [4]isize{ @intFromFloat(m.a), @intFromFloat(m.b), @intFromFloat(m.c), @intFromFloat(m.d) };
    var it = p.tiles.iterator();
    while (it.next()) |e| {
        const x: f64 = @floatFromInt(e.key_ptr.x * tile.size);
        const y: f64 = @floatFromInt(e.key_ptr.y * tile.size);
        const a = m.map(x, y);
        const b = m.map(x + tile.size, y + tile.size);
        const to: Rect = .{ .x = @intFromFloat(@min(a[0], b[0])), .y = @intFromFloat(@min(a[1], b[1])), .w = tile.size, .h = tile.size };
        // Where the first pixel goes, inside the target.
        const left: isize = if (step[0] + step[2] < 0) tile.size - 1 else 0;
        const top: isize = if (step[1] + step[3] < 0) tile.size - 1 else 0;
        const data = try gpa.alloc(u16, buf.len);
        defer gpa.free(data);
        p.readWide(.{ .x = e.key_ptr.x * tile.size, .y = e.key_ptr.y * tile.size, .w = tile.size, .h = tile.size }, data);
        for (0..tile.size) |j| for (0..tile.size) |i| {
            const px = left + step[0] * @as(isize, @intCast(i)) + step[2] * @as(isize, @intCast(j));
            const py = top + step[1] * @as(isize, @intCast(i)) + step[3] * @as(isize, @intCast(j));
            const o = @as(usize, @intCast(py * tile.size + px));
            const from = j * tile.size + i;
            if (p.bpp == 4) buf[o * 4 ..][0..4].* = data[from * 4 ..][0..4].* else buf[o] = data[from];
        };
        try out.writeWide(gpa, to, buf);
    }
    out.trim(gpa);
    return out;
}

pub fn resample(gpa: Allocator, p: *const Plane, m: Matrix) !Plane {
    if (exact(m)) return rearrange(gpa, p, m);
    var out: Plane = .{ .bpp = p.bpp, .fill = p.fill, .deep = p.deep };
    errdefer out.deinit(gpa);
    const buf = try gpa.alloc(u16, tile.size * tile.size * @as(usize, p.bpp));
    defer gpa.free(buf);
    const s = try Sampler.init(p, m) orelse return out;
    var ty: i32 = @intFromFloat(@floor(s.lo[1] / tile.size));
    while (@as(f64, @floatFromInt(ty * tile.size)) < s.hi[1]) : (ty += 1) {
        var tx: i32 = @intFromFloat(@floor(s.lo[0] / tile.size));
        while (@as(f64, @floatFromInt(tx * tile.size)) < s.hi[0]) : (tx += 1) {
            const r: Rect = .{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size };
            s.read(u16, r, buf);
            try out.writeWide(gpa, r, buf);
        }
    }
    out.trim(gpa);
    return out;
}

/// Color is weighted by alpha in 0..1.
pub fn bilinear(p: *const Plane, x: f64, y: f64) [4]f64 {
    const ix: i32 = @intFromFloat(@floor(x));
    const iy: i32 = @intFromFloat(@floor(y));
    const fx = x - @floor(x);
    const fy = y - @floor(y);
    var r: [4]f64 = @splat(0);
    for (0..2) |j| for (0..2) |i| {
        const w = (if (i == 0) 1 - fx else fx) * (if (j == 0) 1 - fy else fy);
        if (w == 0) continue;
        const px = ix + @as(i32, @intCast(i));
        const py = iy + @as(i32, @intCast(j));
        if (p.bpp == 1) {
            r[0] += w * @as(f64, @floatFromInt(p.wideByte(px, py))) / 257;
            continue;
        }
        const c = p.wideRgba(px, py);
        const a = @as(f64, @floatFromInt(c[3])) / 65535 * w;
        for (0..3) |k| r[k] += @as(f64, @floatFromInt(c[k])) / 257 * a;
        r[3] += a;
    };
    return r;
}

/// Applies a document-space matrix to a node and everything inside it.
pub fn nodes(gpa: Allocator, d: *Document, id: u32, m: Matrix) !void {
    for (d.nodes.items) |*n| {
        if (id != 0 and !d.inside(n.id, id)) continue;
        // Combine the node's offset into the matrix; the result has no offset.
        var local = m;
        const o = m.map(@floatFromInt(n.x), @floatFromInt(n.y));
        local.e = o[0];
        local.f = o[1];
        // Shapes and text are drawn again, which keeps them sharp.
        var drawn: ?Matrix = null;
        var px = if (n.source) |s| blk: {
            var moved = s;
            moved.matrix = s.matrix.then(local);
            drawn = moved.matrix;
            // Fill layers follow when the canvas has its new size.
            break :blk if (s.what == .cover) try n.pixels.clone(gpa) else try source.renderAs(gpa, moved, d.deep);
        } else try resample(gpa, &n.pixels, local);
        for ([2]*?Plane{ &n.mask, &n.filter_mask }) |place| if (place.*) |*mask| {
            const mk = resample(gpa, mask, local) catch |e| {
                px.deinit(gpa);
                return e;
            };
            mask.deinit(gpa);
            place.* = mk;
        };
        n.pixels.deinit(gpa);
        n.pixels = px;
        if (drawn) |w| n.source.?.matrix = w;
        d.shiftVersions(n.id, null);
        n.x = 0;
        n.y = 0;
    }
}

/// The area covered by a node and everything inside it, in document coordinates.
pub fn extent(d: *const Document, id: u32) ?Rect {
    var r: ?Rect = null;
    for (d.nodes.items) |*n| {
        if (!d.inside(n.id, id)) continue;
        var c = content(&n.pixels) orelse continue;
        c.x += n.x;
        c.y += n.y;
        r = if (r) |a| .{
            .x = @min(a.x, c.x),
            .y = @min(a.y, c.y),
            .w = @max(a.x + a.w, c.x + c.w) - @min(a.x, c.x),
            .h = @max(a.y + a.h, c.y + c.h) - @min(a.y, c.y),
        } else c;
    }
    return r;
}
