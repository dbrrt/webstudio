//! Selections, built as dense 8-bit coverage and stored as sparse planes.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const composite = @import("composite.zig");
const Document = @import("document.zig").Document;

pub const Combine = enum { replace, add, subtract, intersect };
pub const Point = struct { x: f32, y: f32 };

fn len(d: *const Document) usize {
    return @as(usize, @intCast(d.w)) * @as(usize, @intCast(d.h));
}

/// Dense coverage for the whole document. With no selection, everything is covered.
pub fn dense(gpa: Allocator, d: *const Document) ![]u8 {
    const buf = try gpa.alloc(u8, len(d));
    if (d.selection) |*s| s.read(d.canvas(), buf) else @memset(buf, 255);
    return buf;
}

pub fn set(gpa: Allocator, d: *Document, buf: []const u8) !void {
    var p: Plane = .{ .bpp = 1 };
    errdefer p.deinit(gpa);
    try p.write(gpa, d.canvas(), buf);
    p.trim(gpa);
    clear(gpa, d);
    d.selection = p;
}

pub fn clear(gpa: Allocator, d: *Document) void {
    if (d.selection) |*s| s.deinit(gpa);
    d.selection = null;
}

pub fn combine(gpa: Allocator, d: *Document, shape: []u8, how: Combine) !void {
    if (how != .replace and (d.selection != null or how != .add)) {
        const old = try dense(gpa, d);
        defer gpa.free(old);
        for (shape, old) |*s, o| s.* = switch (how) {
            .add => @max(s.*, o),
            .subtract => @min(o, 255 - s.*),
            .intersect => @min(s.*, o),
            .replace => unreachable,
        };
    }
    try set(gpa, d, shape);
}

pub fn ellipse(gpa: Allocator, d: *const Document, x: f32, y: f32, w: f32, h: f32) ![]u8 {
    const n = 128;
    var pts: [n]Point = undefined;
    for (&pts, 0..) |*p, i| {
        const a = @as(f32, @floatFromInt(i)) * std.math.tau / n;
        p.* = .{ .x = x + w / 2 + @cos(a) * w / 2, .y = y + h / 2 + @sin(a) * h / 2 };
    }
    return polygon(gpa, d, &pts);
}

/// Even-odd fill with exact horizontal coverage on four sub-rows per pixel.
pub fn polygon(gpa: Allocator, d: *const Document, pts: []const Point) ![]u8 {
    const buf = try gpa.alloc(u8, len(d));
    errdefer gpa.free(buf);
    @memset(buf, 0);
    const w: usize = @intCast(d.w);
    const row = try gpa.alloc(f32, w);
    defer gpa.free(row);
    const hits = try gpa.alloc(f32, pts.len);
    defer gpa.free(hits);
    for (0..@intCast(d.h)) |y| {
        @memset(row, 0);
        for (0..4) |sub| {
            const sy = @as(f32, @floatFromInt(y)) + (@as(f32, @floatFromInt(sub)) + 0.5) / 4;
            var n: usize = 0;
            for (pts, 0..) |a, i| {
                const b = pts[(i + 1) % pts.len];
                if ((a.y <= sy) == (b.y <= sy)) continue;
                hits[n] = a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x);
                n += 1;
            }
            std.mem.sort(f32, hits[0..n], {}, std.sort.asc(f32));
            var i: usize = 0;
            while (i + 1 < n) : (i += 2) {
                const limit: f32 = @floatFromInt(w);
                const lo = std.math.clamp(hits[i], 0, limit);
                const hi = std.math.clamp(hits[i + 1], 0, limit);
                var x: usize = @intFromFloat(lo);
                while (x < w and @as(f32, @floatFromInt(x)) < hi) : (x += 1) {
                    const fx: f32 = @floatFromInt(x);
                    row[x] += (@min(hi, fx + 1) - @max(lo, fx)) / 4;
                }
            }
        }
        for (row, buf[y * w ..][0..w]) |v, *o| o.* = @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255));
    }
    return buf;
}

/// Pixels of the composited image that resemble the one at (x, y).
pub fn similar(gpa: Allocator, d: *const Document, x: i32, y: i32, tolerance: u8, contiguous: bool) ![]u8 {
    if (x < 0 or y < 0 or x >= d.w or y >= d.h) return error.InvalidParams;
    const w: usize = @intCast(d.w);
    const n = len(d);
    const img = try gpa.alloc(u8, n * 4);
    defer gpa.free(img);
    try composite.render(gpa, d, d.canvas(), img);
    const buf = try gpa.alloc(u8, n);
    errdefer gpa.free(buf);
    const start = @as(usize, @intCast(y)) * w + @as(usize, @intCast(x));
    const ref = img[start * 4 ..][0..4].*;
    for (buf, 0..) |*o, i| {
        const p = img[i * 4 ..][0..4];
        var ok = true;
        for (p, ref) |a, b| ok = ok and @abs(@as(i16, a) - b) <= tolerance;
        o.* = if (ok) 255 else 0;
    }
    if (!contiguous) return buf;
    // Mark reached pixels as 1, then turn marks into full coverage.
    var stack: std.ArrayList(u32) = .empty;
    defer stack.deinit(gpa);
    try stack.append(gpa, @intCast(start));
    while (stack.pop()) |at| {
        if (buf[at] != 255) continue;
        const left = at - at % w;
        var a: usize = at;
        while (a > left and buf[a - 1] == 255) a -= 1;
        var b: usize = at;
        while (b + 1 < left + w and buf[b + 1] == 255) b += 1;
        @memset(buf[a .. b + 1], 1);
        for ([2]bool{ left >= w, left + w < n }, 0..) |inside, side| {
            if (!inside) continue;
            var open = false;
            for (a..b + 1) |i| {
                const j = if (side == 0) i - w else i + w;
                if (buf[j] == 255) {
                    if (!open) try stack.append(gpa, @intCast(j));
                    open = true;
                } else open = false;
            }
        }
    }
    for (buf) |*o| o.* = if (o.* == 1) 255 else 0;
    return buf;
}

/// Three box blurs, which approximate a Gaussian. Outside the document counts as unselected.
pub fn feather(gpa: Allocator, d: *Document, radius: f32) !void {
    if (d.selection == null) return error.NoSelection;
    const buf = try dense(gpa, d);
    defer gpa.free(buf);
    const w: usize = @intCast(d.w);
    const h: usize = @intCast(d.h);
    const line = try gpa.alloc(u8, @max(w, h));
    defer gpa.free(line);
    const r: usize = @max(1, @as(usize, @intFromFloat(@round(radius))));
    for (0..3) |_| {
        for (0..h) |y| box(buf[y * w ..], 1, w, r, line);
        for (0..w) |x| box(buf[x..], w, h, r, line);
    }
    try set(gpa, d, buf);
}

fn box(buf: []u8, step: usize, n: usize, r: usize, line: []u8) void {
    for (0..n) |i| line[i] = buf[i * step];
    var sum: u32 = 0;
    for (0..@min(r, n)) |i| sum += line[i];
    const span: u32 = @intCast(2 * r + 1);
    for (0..n) |i| {
        if (i + r < n) sum += line[i + r];
        if (i > r) sum -= line[i - r - 1];
        buf[i * step] = @intCast((sum + span / 2) / span);
    }
}
