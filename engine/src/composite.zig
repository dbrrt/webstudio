//! The reference compositor. Works tile by tile in premultiplied 32-bit float.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const bl = @import("blend.zig");
const style = @import("style.zig");
const Document = @import("document.zig").Document;
const Node = @import("document.zig").Node;

const area = tile.size * tile.size;
const Buf = [area][4]f32;

fn unit(v: u16) f32 {
    return @as(f32, @floatFromInt(v)) / 65535;
}

/// Places premultiplied source `s` over backdrop `b`.
pub fn over(mode: bl.Mode, b: [4]f32, s: [4]f32) [4]f32 {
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

/// Places `s` over `b` only where `b` is, which keeps the transparency of `b`.
fn atop(mode: bl.Mode, b: [4]f32, s: [4]f32) [4]f32 {
    if (s[3] <= 0 or b[3] <= 0) return b;
    const m = bl.blend(mode, .{ b[0] / b[3], b[1] / b[3], b[2] / b[3] }, .{ s[0] / s[3], s[1] / s[3], s[2] / s[3] });
    var r = b;
    for (0..3) |i| r[i] = b[i] * (1 - s[3]) + s[3] * b[3] * m[i];
    return r;
}

const Scratch = struct { pixels: [area * 4]u16, behind: [3][area * 4]u16, own: [area * 4]u16, mask: [area]u16 };

const How = enum {
    /// On top of what is there.
    plain,
    /// Into an empty image, which later goes onto the others with the node's opacity and mode.
    base,
    /// Only where that image has something.
    clipped,
};

/// Draws one node into `out`. The effects of a base lie below it, so they go into `under`.
fn draw(gpa: Allocator, d: *const Document, n: *const Node, r: Rect, how: How, out: *Buf, under: *Buf, scratch: *Scratch) error{OutOfMemory}!void {
    const count: usize = @intCast(r.w * r.h);
    const mask = if (n.mask_enabled) (if (n.mask) |*m| m else null) else null;
    const lut = if (n.adjustment) |a| a.fine() else undefined;
    const cube = n.cube();
    const local: Rect = .{ .x = r.x - n.x, .y = r.y - n.y, .w = r.w, .h = r.h };
    if (mask) |m| m.readWide(local, &scratch.mask);
    const drawn = if (n.drawn) |*s| s else null;
    const modes = if (n.style) |s| s.modes() else @as([3]?bl.Mode, @splat(null));
    // A group with effects is a picture, like a layer.
    const kind: @TypeOf(n.kind) = if (n.flat != null) .pixel else n.kind;
    if (kind == .pixel) {
        n.face().readWide(local, &scratch.pixels);
        if (drawn) |s| {
            for (&s.behind, &scratch.behind, modes) |*p, *o, m| if (m != null) p.readWide(local, o);
            n.shown().readWide(local, &scratch.own);
        }
    }
    var group: ?*Buf = null;
    defer if (group) |g| gpa.destroy(g);
    if (kind == .group) {
        group = try gpa.create(Buf);
        try nodes(gpa, d, n.id, r, group.?);
    }
    const put = if (how == .clipped) &atop else &over;
    const mode: bl.Mode = if (how == .base) .normal else n.mode;
    const fill = n.faceFill();
    for (0..count) |i| {
        var cover: f32 = if (mask != null) unit(scratch.mask[i]) else 1;
        if (cover <= 0) continue;
        const k = cover * n.opacity;
        if (how != .base) cover = k;
        switch (kind) {
            .pixel => {
                if (drawn != null) {
                    const to = if (how == .base) under else out;
                    const a = unit(scratch.own[i * 4 + 3]);
                    const share = k * style.behindShare(a, unit(scratch.pixels[i * 4 + 3]) * fill * k);
                    for (&scratch.behind, modes) |*b, m| if (m) |v| {
                        to[i] = put(v, to[i], premultiplied(b[i * 4 ..][0..4].*, share));
                    };
                }
                out[i] = put(mode, out[i], premultiplied(scratch.pixels[i * 4 ..][0..4].*, cover * fill));
            },
            .group => {
                const g = group.?[i];
                out[i] = put(mode, out[i], .{ g[0] * cover, g[1] * cover, g[2] * cover, g[3] * cover });
            },
            .adjustment => {
                const b = out[i];
                if (b[3] <= 0) continue;
                const c: bl.Rgb = .{ b[0] / b[3], b[1] / b[3], b[2] / b[3] };
                const m = bl.blend(n.mode, c, if (cube) |*q| q.at(c) else n.adjustment.?.apply(&lut, c));
                for (0..3) |j| out[i][j] = b[j] + (m[j] * b[3] - b[j]) * k;
            },
        }
    }
}

fn premultiplied(p: [4]u16, k: f32) [4]f32 {
    const a = unit(p[3]) * k;
    return .{ unit(p[0]) * a, unit(p[1]) * a, unit(p[2]) * a, a };
}

fn shows(n: *const Node) bool {
    return n.visible and n.opacity > 0;
}

/// Draws what is in a group as an image of its own. `r` is at most one tile in size.
fn nodes(gpa: Allocator, d: *const Document, parent: u32, r: Rect, out: *Buf) error{OutOfMemory}!void {
    @memset(out, @splat(0));
    try onto(gpa, d, parent, r, out);
}

/// Draws a pass-through group: its opacity and mask set how much of the change is kept.
fn through(gpa: Allocator, d: *const Document, n: *const Node, r: Rect, out: *Buf, mask: *[area]u16) error{OutOfMemory}!void {
    const count: usize = @intCast(r.w * r.h);
    const g = try gpa.create(Buf);
    defer gpa.destroy(g);
    @memcpy(g[0..count], out[0..count]);
    try onto(gpa, d, n.id, r, g);
    const m = if (n.mask_enabled) (if (n.mask) |*m| m else null) else null;
    if (m) |p| p.readWide(.{ .x = r.x - n.x, .y = r.y - n.y, .w = r.w, .h = r.h }, mask);
    for (out[0..count], g[0..count], 0..) |*o, p, i| {
        const k = n.opacity * if (m != null) unit(mask[i]) else 1;
        if (k >= 1) o.* = p else for (o, p) |*a, b| a.* += (b - a.*) * k;
    }
}

/// Draws what is in a group on top of what is in `out`.
fn onto(gpa: Allocator, d: *const Document, parent: u32, r: Rect, out: *Buf) error{OutOfMemory}!void {
    const count: usize = @intCast(r.w * r.h);
    const scratch = try gpa.create(Scratch);
    defer gpa.destroy(scratch);
    var joint: ?*Buf = null;
    defer if (joint) |j| gpa.destroy(j);
    for (d.nodes.items, 0..) |*n, i| {
        if (n.parent != parent or !shows(n) or d.base(i) != null) continue;
        // What is clipped to this node, if anything of it shows.
        var at = if (n.kind == .adjustment) null else d.above(i);
        const first = while (at) |j| : (at = d.above(j)) {
            if (!d.nodes.items[j].clip) break null;
            if (shows(&d.nodes.items[j])) break j;
        } else null;
        if (first == null) {
            if (n.through and n.flat == null) try through(gpa, d, n, r, out, &scratch.mask) else try draw(gpa, d, n, r, .plain, out, out, scratch);
            continue;
        }
        const g = joint orelse try gpa.create(Buf);
        joint = g;
        @memset(g, @splat(0));
        try draw(gpa, d, n, r, .base, g, out, scratch);
        at = first;
        while (at) |j| : (at = d.above(j)) {
            const c = &d.nodes.items[j];
            if (!c.clip) break;
            if (shows(c)) try draw(gpa, d, c, r, .clipped, g, g, scratch);
        }
        const k = n.opacity;
        for (out[0..count], g[0..count]) |*o, p| o.* = over(n.mode, o.*, .{ p[0] * k, p[1] * k, p[2] * k, p[3] * k });
    }
}

/// Writes what is in a group as straight RGBA, in 8 or 16 bits. `r` is at most one tile in size.
pub fn inside(gpa: Allocator, d: *const Document, group: u32, r: Rect, comptime T: type, out: []T) error{OutOfMemory}!void {
    const buf = try gpa.create(Buf);
    defer gpa.destroy(buf);
    try nodes(gpa, d, group, r, buf);
    for (buf[0..@intCast(r.w * r.h)], 0..) |p, i| out[i * 4 ..][0..4].* = quantize(T, p);
}

/// Writes straight 8-bit RGBA for the given area of the document.
pub fn render(gpa: Allocator, d: *const Document, r: Rect, out: []u8) error{OutOfMemory}!void {
    return renderAs(gpa, d, r, u8, out);
}

/// The same in 8 or 16 bits.
pub fn renderAs(gpa: Allocator, d: *const Document, r: Rect, comptime T: type, out: []T) error{OutOfMemory}!void {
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
                out[o..][0..4].* = quantize(T, p);
            };
        }
    }
}

/// How often each value of red, green, blue and lightness occurs.
pub const Counts = [4][256]u32;

/// Adds the pixels of an area that are not fully transparent.
pub fn countIn(gpa: Allocator, d: *const Document, r: Rect, out: *Counts) error{OutOfMemory}!void {
    const px = try gpa.alloc(u8, @intCast(r.w * r.h * 4));
    defer gpa.free(px);
    try render(gpa, d, r, px);
    for (std.mem.bytesAsSlice([4]u8, px)) |p| tally(out, p);
}

pub fn tally(out: *Counts, p: [4]u8) void {
    if (p[3] == 0) return;
    for (out[0..3], p[0..3]) |*c, v| c[v] += 1;
    out[3][(@as(u32, p[0]) * 30 + @as(u32, p[1]) * 59 + @as(u32, p[2]) * 11 + 50) / 100] += 1;
}

fn quantize(comptime T: type, p: [4]f32) [4]T {
    if (p[3] <= 0) return .{ 0, 0, 0, 0 };
    const most = std.math.maxInt(T);
    var r: [4]T = undefined;
    for (0..3) |i| r[i] = @intFromFloat(@round(std.math.clamp(p[i] / p[3], 0, 1) * most));
    r[3] = @intFromFloat(@round(std.math.clamp(p[3], 0, 1) * most));
    return r;
}
