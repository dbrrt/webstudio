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

/// Finds the pixels of the composited image that resemble one of them, in steps of a few milliseconds.
pub const Search = struct {
    tolerance: u8,
    contiguous: bool,
    start: usize,
    img: []u8,
    /// The result, once finished.
    buf: []u8,
    stack: std.ArrayList(u32) = .empty,
    stage: enum { compose, compare, spread, clean } = .compose,
    at: usize = 0,

    const portion = 1 << 17;

    pub fn init(gpa: Allocator, d: *const Document, x: i32, y: i32, tolerance: u8, contiguous: bool) !Search {
        if (x < 0 or y < 0 or x >= d.w or y >= d.h) return error.InvalidParams;
        const img = try gpa.alloc(u8, len(d) * 4);
        errdefer gpa.free(img);
        return .{
            .tolerance = tolerance,
            .contiguous = contiguous,
            .start = @as(usize, @intCast(y)) * @as(usize, @intCast(d.w)) + @as(usize, @intCast(x)),
            .img = img,
            .buf = try gpa.alloc(u8, len(d)),
        };
    }

    pub fn deinit(s: *Search, gpa: Allocator) void {
        gpa.free(s.img);
        gpa.free(s.buf);
        s.stack.deinit(gpa);
    }

    pub fn progress(s: *const Search) f64 {
        const done = @as(f64, @floatFromInt(s.at)) / @as(f64, @floatFromInt(s.buf.len));
        return switch (s.stage) {
            .compose => done / 2,
            .compare => 0.5 + done / 4,
            .spread => 0.75,
            .clean => 0.9 + done / 10,
        };
    }

    /// Returns whether the result is ready.
    pub fn step(s: *Search, gpa: Allocator, d: *const Document) !bool {
        const w: usize = @intCast(d.w);
        const n = s.buf.len;
        const from = s.at;
        s.at = @min(n, from + portion);
        switch (s.stage) {
            .compose => {
                const y = from / w;
                const rows = @min(@max(1, portion / w), @as(usize, @intCast(d.h)) - y);
                s.at = from + rows * w;
                try composite.render(gpa, d, .{ .x = 0, .y = @intCast(y), .w = d.w, .h = @intCast(rows) }, s.img[from * 4 .. s.at * 4]);
                if (s.at < n) return false;
                s.stage = .compare;
            },
            .compare => {
                const ref = s.img[s.start * 4 ..][0..4].*;
                for (s.buf[from..s.at], from..) |*o, i| {
                    const p = s.img[i * 4 ..][0..4];
                    var ok = true;
                    for (p, ref) |a, b| ok = ok and @abs(@as(i16, a) - b) <= s.tolerance;
                    o.* = if (ok) 255 else 0;
                }
                if (s.at < n) return false;
                if (!s.contiguous) return true;
                try s.stack.append(gpa, @intCast(s.start));
                s.stage = .spread;
            },
            .spread => {
                if (try s.spread(gpa, w)) return false;
                s.stage = .clean;
            },
            .clean => {
                for (s.buf[from..s.at]) |*o| o.* = if (o.* == 1) 255 else 0;
                return s.at == n;
            },
        }
        s.at = 0;
        return false;
    }

    /// Marks reached pixels as 1, which `clean` turns into full coverage. Returns whether there is more.
    fn spread(s: *Search, gpa: Allocator, w: usize) !bool {
        const buf = s.buf;
        var count: usize = 0;
        while (s.stack.pop()) |at| {
            if (buf[at] != 255) continue;
            const left = at - at % w;
            var a: usize = at;
            while (a > left and buf[a - 1] == 255) a -= 1;
            var b: usize = at;
            while (b + 1 < left + w and buf[b + 1] == 255) b += 1;
            @memset(buf[a .. b + 1], 1);
            for ([2]bool{ left >= w, left + w < buf.len }, 0..) |inside, side| {
                if (!inside) continue;
                var open = false;
                for (a..b + 1) |i| {
                    const j = if (side == 0) i - w else i + w;
                    if (buf[j] == 255) {
                        if (!open) try s.stack.append(gpa, @intCast(j));
                        open = true;
                    } else open = false;
                }
            }
            count += b + 1 - a;
            if (count > portion) return true;
        }
        return false;
    }
};

pub fn similar(gpa: Allocator, d: *const Document, x: i32, y: i32, tolerance: u8, contiguous: bool) ![]u8 {
    var s: Search = try .init(gpa, d, x, y, tolerance, contiguous);
    defer s.deinit(gpa);
    while (!try s.step(gpa, d)) {}
    defer s.buf = &.{};
    return s.buf;
}

/// Three box blurs, which approximate a Gaussian. Outside the document counts as unselected.
pub fn feather(gpa: Allocator, d: *Document, radius: f32) !void {
    if (d.selection == null) return error.NoSelection;
    const buf = try dense(gpa, d);
    defer gpa.free(buf);
    try blur(gpa, buf, @intCast(d.w), @intCast(d.h), radius);
    try set(gpa, d, buf);
}

fn blur(gpa: Allocator, buf: []u8, w: usize, h: usize, radius: f32) !void {
    const line = try gpa.alloc(u8, @max(w, h));
    defer gpa.free(line);
    const r: usize = @max(1, @as(usize, @intFromFloat(@round(radius))));
    for (0..3) |_| {
        for (0..h) |y| box(buf[y * w ..], 1, w, r, line);
        for (0..w) |x| box(buf[x..], w, h, r, line);
    }
}

/// Removes what is smaller than about `radius`, and rounds corners. Edges end up one pixel soft.
pub fn soften(gpa: Allocator, buf: []u8, w: usize, h: usize, radius: f32) !void {
    try blur(gpa, buf, w, h, radius);
    // Near the edge of the document, part of the blur came from outside. What a full one loses there is made up for.
    const across = try gpa.alloc(u8, w + h);
    defer gpa.free(across);
    @memset(across, 255);
    const down = across[w..];
    try blurLine(gpa, across[0..w], radius);
    try blurLine(gpa, down, radius);
    const steep = @max(1, 2 * radius);
    for (0..h) |y| for (0..w) |x| {
        const o = &buf[y * w + x];
        const v = @as(f32, @floatFromInt(o.*)) * 255 * 255 / (@as(f32, @floatFromInt(across[x])) * @as(f32, @floatFromInt(down[y])));
        o.* = @intFromFloat(@round(std.math.clamp((v - 127.5) * steep + 127.5, 0, 255)));
    };
}

fn blurLine(gpa: Allocator, buf: []u8, radius: f32) !void {
    const line = try gpa.alloc(u8, buf.len);
    defer gpa.free(line);
    for (0..3) |_| box(buf, 1, buf.len, @max(1, @as(usize, @intFromFloat(@round(radius)))), line);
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

/// Moves the edge outward by `by` pixels, or inward when negative. Corners become round, and the edge of
/// the document is not treated as an edge of the selection.
pub fn offset(gpa: Allocator, d: *const Document, buf: []u8, by: f32) !void {
    if (by < 0) for (buf) |*v| {
        v.* = 255 - v.*;
    };
    try grow(gpa, buf, @intCast(d.w), @intCast(d.h), @abs(by));
    if (by < 0) for (buf) |*v| {
        v.* = 255 - v.*;
    };
}

/// Finds the distance to the nearest covered pixel, first along columns and then across them, in a time
/// that does not depend on the radius (Meijster, Roerdink and Hesselink, 2000).
fn grow(gpa: Allocator, buf: []u8, w: usize, h: usize, radius: f32) !void {
    const far = 40000; // more than any distance in a document
    const dist = try gpa.alloc(u16, buf.len);
    defer gpa.free(dist);
    for (buf, dist, 0..) |v, *o, i| o.* = if (v >= 128) 0 else if (i < w) far else @min(far, dist[i - w] + 1);
    var i = buf.len - w;
    while (i > 0) {
        i -= 1;
        dist[i] = @min(dist[i], dist[i + w] + 1);
    }
    // The columns that are nearest somewhere in the row, and where each one starts to be.
    const near = try gpa.alloc(i64, w);
    defer gpa.free(near);
    const from = try gpa.alloc(i64, w);
    defer gpa.free(from);
    const limit: i64 = @intFromFloat(@ceil((radius + 1) * (radius + 1)));
    for (0..h) |y| {
        const g = dist[y * w ..][0..w];
        const square = struct {
            fn f(row: []const u16, x: i64, c: i64) i64 {
                const v: i64 = row[@intCast(c)];
                return (x - c) * (x - c) + v * v;
            }
        }.f;
        var n: usize = 1;
        near[0] = 0;
        from[0] = 0;
        for (1..w) |xi| {
            const x: i64 = @intCast(xi);
            while (n > 0 and square(g, from[n - 1], near[n - 1]) > square(g, from[n - 1], x)) n -= 1;
            if (n == 0) {
                near[0] = x;
                from[0] = 0;
                n = 1;
                continue;
            }
            const c = near[n - 1];
            const at = 1 + @divFloor(square(g, 0, x) - square(g, 0, c), 2 * (x - c));
            if (at >= @as(i64, @intCast(w))) continue;
            near[n] = x;
            from[n] = at;
            n += 1;
        }
        var x = w;
        while (x > 0) {
            x -= 1;
            const d2 = square(g, @intCast(x), near[n - 1]);
            if (d2 < limit) {
                const k = std.math.clamp(radius + 1 - @sqrt(@as(f32, @floatFromInt(d2))), 0, 1);
                const o = &buf[y * w + x];
                o.* = @max(o.*, @as(u8, @intFromFloat(@round(k * 255))));
            }
            if (x == from[n - 1]) n -= 1;
        }
    }
}
