//! Brush tips and patterns made from images. They belong to no document, and stay until the engine is unloaded.
const std = @import("std");
const Allocator = std.mem.Allocator;
const composite = @import("composite.zig");
const doc = @import("document.zig");
const transform = @import("transform.zig");

pub const max_side = 1024;
const max_tips = 256;

/// A tip says how much each pixel paints, and a pattern has colors that repeat.
pub const Kind = enum(u32) { tip, pattern };

pub const Tip = struct {
    /// Made from the content, so that equal tips are one.
    id: u32,
    w: i32,
    h: i32,
    /// One byte for each pixel of a tip, four for a pattern. Owned.
    data: []u8,

    fn at(t: *const Tip, x: i32, y: i32) f32 {
        if (x < 0 or y < 0 or x >= t.w or y >= t.h) return 0;
        return @floatFromInt(t.data[@intCast(y * t.w + x)]);
    }

    fn isPattern(t: *const Tip) bool {
        return t.data.len == 4 * @as(usize, @intCast(t.w * t.h));
    }

    /// The color of a pattern at a point of the document.
    pub fn repeated(t: *const Tip, x: i32, y: i32) [4]u8 {
        return t.data[@as(usize, @intCast(@mod(y, t.h) * t.w + @mod(x, t.w))) * 4 ..][0..4].*;
    }

    /// Between pixels, in 0..255. Whole numbers lie between pixels too.
    fn between(t: *const Tip, x: f32, y: f32) f32 {
        const ix = @floor(x - 0.5);
        const iy = @floor(y - 0.5);
        const fx = x - 0.5 - ix;
        const fy = y - 0.5 - iy;
        const px: i32 = @intFromFloat(ix);
        const py: i32 = @intFromFloat(iy);
        return (t.at(px, py) * (1 - fx) + t.at(px + 1, py) * fx) * (1 - fy) + (t.at(px, py + 1) * (1 - fx) + t.at(px + 1, py + 1) * fx) * fy;
    }

    /// The average over a square with sides of `step`, from the middle of the tip.
    pub fn sample(t: *const Tip, x: f32, y: f32, step: [2]f32) f32 {
        const mx = x + @as(f32, @floatFromInt(t.w)) / 2;
        const my = y + @as(f32, @floatFromInt(t.h)) / 2;
        const edge = step[0] + step[1] + 1;
        if (mx < -edge or my < -edge or mx > @as(f32, @floatFromInt(t.w)) + edge or my > @as(f32, @floatFromInt(t.h)) + edge) return 0;
        const n: [2]usize = .{ @intFromFloat(std.math.clamp(@ceil(step[0]), 1, 12)), @intFromFloat(std.math.clamp(@ceil(step[1]), 1, 12)) };
        var sum: f32 = 0;
        for (0..n[1]) |j| for (0..n[0]) |i| {
            const dx = ((@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(n[0])) - 0.5) * step[0];
            const dy = ((@as(f32, @floatFromInt(j)) + 0.5) / @as(f32, @floatFromInt(n[1])) - 0.5) * step[1];
            sum += t.between(mx + dx, my + dy);
        };
        return sum / @as(f32, @floatFromInt(n[0] * n[1]));
    }
};

var tips: std.ArrayList(Tip) = .empty;

pub fn clear(gpa: Allocator) void {
    for (tips.items) |t| gpa.free(t.data);
    tips.deinit(gpa);
    tips = .empty;
}

/// A tip or a pattern.
pub fn any(id: u32) ?*const Tip {
    for (tips.items) |*t| if (t.id == id) return t;
    return null;
}

pub fn find(id: u32) ?*const Tip {
    const t = any(id) orelse return null;
    return if (t.isPattern()) null else t;
}

pub fn pattern(id: u32) ?*const Tip {
    const t = any(id) orelse return null;
    return if (t.isPattern()) t else null;
}

/// Adds a copy of `data` and returns its number.
pub fn add(gpa: Allocator, w: i32, h: i32, data: []const u8) doc.Error!u32 {
    if (w < 1 or h < 1 or w > max_side or h > max_side) return error.InvalidParams;
    const n: usize = @intCast(w * h);
    if (data.len != n and data.len != 4 * n) return error.InvalidParams;
    if (std.mem.allEqual(u8, data, 0)) return error.Empty;
    var hash = std.hash.Fnv1a_32.init();
    hash.update(std.mem.asBytes(&[2]i32{ w, h }));
    hash.update(data);
    const id = @max(1, hash.final());
    if (any(id) != null) return id;
    if (tips.items.len >= max_tips) return error.TooLarge;
    try tips.ensureUnusedCapacity(gpa, 1);
    tips.appendAssumeCapacity(.{ .id = id, .w = w, .h = h, .data = try gpa.dupe(u8, data) });
    return id;
}

/// Makes a tip or pattern from what is visible in the selection. In a tip, dark and solid pixels paint most.
pub fn fromDocument(gpa: Allocator, kind: Kind, d: *const doc.Document) doc.Error!u32 {
    const r = if (d.selection) |*s| transform.content(s) orelse return error.Empty else d.canvas();
    if (r.w > max_side or r.h > max_side) return error.TooLarge;
    const n: usize = @intCast(r.w * r.h);
    const px = try gpa.alloc(u8, n * 4);
    defer gpa.free(px);
    const out = try gpa.alloc(u8, n);
    defer gpa.free(out);
    try composite.render(gpa, d, r, px);
    if (d.selection) |*s| s.read(r, out) else @memset(out, 255);
    if (kind == .pattern) {
        for (out, 0..) |o, i| {
            const q = px[i * 4 ..][0..4];
            q[3] = @intCast((@as(u32, q[3]) * o + 127) / 255);
            if (q[3] == 0) q.* = @splat(0);
        }
        return add(gpa, r.w, r.h, px);
    }
    for (out, 0..) |*o, i| {
        const q = px[i * 4 ..][0..4];
        const light = (@as(u32, q[0]) * 299 + @as(u32, q[1]) * 587 + @as(u32, q[2]) * 114 + 500) / 1000;
        o.* = @intCast(((255 - light) * q[3] * o.* + 255 * 255 / 2) / (255 * 255));
    }
    return add(gpa, r.w, r.h, out);
}
