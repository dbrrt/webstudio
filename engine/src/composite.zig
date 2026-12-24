//! The reference compositor. Works tile by tile in premultiplied 32-bit float.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const bl = @import("blend.zig");
const Document = @import("document.zig").Document;

const area = tile.size * tile.size;
const Buf = [area][4]f32;

fn unit(v: u8) f32 {
    return @as(f32, @floatFromInt(v)) / 255;
}

/// Places premultiplied source `s` over backdrop `b`.
fn over(mode: bl.Mode, b: [4]f32, s: [4]f32) [4]f32 {
    if (s[3] <= 0) return b;
    const k = 1 - s[3];
    if (mode == .normal or b[3] <= 0)
        return .{ s[0] + b[0] * k, s[1] + b[1] * k, s[2] + b[2] * k, s[3] + b[3] * k };
    const m = bl.blend(mode, .{ b[0] / b[3], b[1] / b[3], b[2] / b[3] }, .{ s[0] / s[3], s[1] / s[3], s[2] / s[3] });
    var r: [4]f32 = undefined;
    for (0..3) |i| r[i] = s[i] * (1 - b[3]) + b[i] * k + s[3] * b[3] * m[i];
    r[3] = s[3] + b[3] * k;
    return r;
}

/// `r` is at most one tile in size.
fn nodes(gpa: Allocator, d: *const Document, parent: u32, r: Rect, out: *Buf) error{OutOfMemory}!void {
    @memset(out, @splat(0));
    const w: usize = @intCast(r.w);
    const h: usize = @intCast(r.h);
    const scratch = try gpa.create(struct { pixels: [area * 4]u8, behind: [area * 4]u8, mask: [area]u8 });
    defer gpa.destroy(scratch);
    for (d.nodes.items) |*n| {
        if (n.parent != parent or !n.visible or n.opacity <= 0) continue;
        const mask = if (n.mask_enabled) (if (n.mask) |*m| m else null) else null;
        const lut = if (n.adjustment) |a| a.table() else undefined;
        const local: Rect = .{ .x = r.x - n.x, .y = r.y - n.y, .w = r.w, .h = r.h };
        if (mask) |m| m.read(local, &scratch.mask);
        const drawn = if (n.drawn) |*s| s else null;
        if (n.kind == .pixel) {
            const face = if (drawn) |s| (if (s.face) |*f| f else &n.pixels) else &n.pixels;
            face.read(local, &scratch.pixels);
            if (drawn) |s| s.behind.read(local, &scratch.behind);
        }
        var group: ?*Buf = null;
        defer if (group) |g| gpa.destroy(g);
        if (n.kind == .group) {
            group = try gpa.create(Buf);
            try nodes(gpa, d, n.id, r, group.?);
        }
        for (0..h) |yi| for (0..w) |xi| {
            const i = yi * w + xi;
            var k = n.opacity;
            if (mask != null) k *= unit(scratch.mask[i]);
            if (k <= 0) continue;
            switch (n.kind) {
                .pixel => {
                    if (drawn != null) {
                        const p = scratch.behind[i * 4 ..][0..4].*;
                        const a = unit(p[3]) * k;
                        out[i] = over(.normal, out[i], .{ unit(p[0]) * a, unit(p[1]) * a, unit(p[2]) * a, a });
                    }
                    const p = scratch.pixels[i * 4 ..][0..4].*;
                    const a = unit(p[3]) * k;
                    out[i] = over(n.mode, out[i], .{ unit(p[0]) * a, unit(p[1]) * a, unit(p[2]) * a, a });
                },
                .group => {
                    const g = group.?[i];
                    out[i] = over(n.mode, out[i], .{ g[0] * k, g[1] * k, g[2] * k, g[3] * k });
                },
                .adjustment => {
                    const b = out[i];
                    if (b[3] <= 0) continue;
                    const c: bl.Rgb = .{ b[0] / b[3], b[1] / b[3], b[2] / b[3] };
                    const m = bl.blend(n.mode, c, n.adjustment.?.apply(&lut, c));
                    for (0..3) |j| out[i][j] = b[j] + (m[j] * b[3] - b[j]) * k;
                },
            }
        };
    }
}

/// Writes straight 8-bit RGBA for the given area of the document.
pub fn render(gpa: Allocator, d: *const Document, r: Rect, out: []u8) error{OutOfMemory}!void {
    const buf = try gpa.create(Buf);
    defer gpa.destroy(buf);
    var y = r.y;
    while (y < r.y + r.h) : (y += tile.size) {
        var x = r.x;
        while (x < r.x + r.w) : (x += tile.size) {
            const c = r.intersect(.{ .x = x, .y = y, .w = tile.size, .h = tile.size });
            try nodes(gpa, d, 0, c, buf);
            const cw: usize = @intCast(c.w);
            for (0..@intCast(c.h)) |yi| for (0..cw) |xi| {
                const p = buf[yi * cw + xi];
                const o = ((@as(usize, @intCast(c.y - r.y)) + yi) * @as(usize, @intCast(r.w)) + @as(usize, @intCast(c.x - r.x)) + xi) * 4;
                out[o..][0..4].* = quantize(p);
            };
        }
    }
}

fn quantize(p: [4]f32) [4]u8 {
    if (p[3] <= 0) return .{ 0, 0, 0, 0 };
    var r: [4]u8 = undefined;
    for (0..3) |i| r[i] = @intFromFloat(@round(std.math.clamp(p[i] / p[3], 0, 1) * 255));
    r[3] = @intFromFloat(@round(std.math.clamp(p[3], 0, 1) * 255));
    return r;
}
