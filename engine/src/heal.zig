//! Healing: copies texture from elsewhere and shifts its colors, so that they meet the surroundings of
//! the stroke. The shift is known around the stroke, and spreads smoothly into it.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const doc = @import("document.zig");
const filter = @import("filter.zig");
const paint = @import("paint.zig");
const transform = @import("transform.zig");

/// Color shift times weight, and the weight.
const Cell = @Vector(4, f32);

/// How much of the surroundings counts, in pixels.
const margin = 4;

pub fn apply(gpa: Allocator, d: *doc.Document, s: *const paint.Stroke) doc.Error!void {
    const b = s.brush;
    const p = try paint.target(d, b.layer, b.target);
    const n = try d.node(b.layer);
    const inner = transform.content(&s.coverage) orelse return;
    const r: Rect = .{ .x = inner.x - margin, .y = inner.y - margin, .w = inner.w + 2 * margin, .h = inner.h + 2 * margin };
    if (@as(i64, r.w) * r.h > doc.max_pixels / 4) return error.TooLarge;
    const w: usize = @intCast(r.w);
    const h: usize = @intCast(r.h);
    const cells = try gpa.alloc(Cell, w * h);
    defer gpa.free(cells);
    const row = try gpa.alloc(u8, w * 10);
    defer gpa.free(row);
    const old = row[0 .. w * 4];
    const new = row[w * 4 ..][0 .. w * 4];
    const cover = row[w * 8 ..][0..w];
    const selected = row[w * 9 ..][0..w];
    for (0..h) |y| {
        const line: Rect = .{ .x = r.x, .y = r.y + @as(i32, @intCast(y)), .w = r.w, .h = 1 };
        s.base.read(.{ .x = line.x - n.x, .y = line.y - n.y, .w = r.w, .h = 1 }, old);
        s.base.read(.{ .x = line.x - n.x + b.offset[0], .y = line.y - n.y + b.offset[1], .w = r.w, .h = 1 }, new);
        s.coverage.read(line, cover);
        for (cells[y * w ..][0..w], 0..) |*c, x| {
            const a = old[x * 4 ..][0..4];
            const q = new[x * 4 ..][0..4];
            c.* = if (cover[x] > 0 or a[3] == 0 or q[3] == 0) @splat(0) else .{
                @as(f32, @floatFromInt(a[0])) - @as(f32, @floatFromInt(q[0])),
                @as(f32, @floatFromInt(a[1])) - @as(f32, @floatFromInt(q[1])),
                @as(f32, @floatFromInt(a[2])) - @as(f32, @floatFromInt(q[2])),
                1,
            };
        }
    }
    try spread(gpa, cells, w, h);
    for (0..h) |y| {
        const line: Rect = .{ .x = r.x, .y = r.y + @as(i32, @intCast(y)), .w = r.w, .h = 1 };
        s.coverage.read(line, cover);
        if (std.mem.allEqual(u8, cover, 0)) continue;
        s.base.read(.{ .x = line.x - n.x, .y = line.y - n.y, .w = r.w, .h = 1 }, old);
        s.base.read(.{ .x = line.x - n.x + b.offset[0], .y = line.y - n.y + b.offset[1], .w = r.w, .h = 1 }, new);
        if (d.selection) |*q| q.read(line, selected) else @memset(selected, 255);
        for (0..w) |x| {
            const k = @as(f32, @floatFromInt(@as(u32, cover[x]) * selected[x])) / 255 * b.opacity;
            if (k <= 0) continue;
            const a = old[x * 4 ..][0..4];
            const q = new[x * 4 ..][0..4];
            // Without anything to copy, or anything there, the pixel stays as it is.
            if (a[3] == 0 or q[3] == 0) continue;
            const shift: [4]f32 = cells[y * w + x];
            for (q[0..3], shift[0..3]) |*o, v| o.* = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(o.*)) + v, 0, 255)));
            q[3] = a[3];
            a.* = filter.mix(filter.load(a.*), filter.load(q.*), @intFromFloat(@round(k)));
        }
        try p.write(gpa, .{ .x = line.x - n.x, .y = line.y - n.y, .w = r.w, .h = 1 }, old);
    }
}

/// Fills the cells of weight 0 from the others: averages at half the size until nothing is missing, and
/// blends the averages back in.
fn spread(gpa: Allocator, cells: []Cell, w: usize, h: usize) error{OutOfMemory}!void {
    var missing = false;
    for (cells) |c| missing = missing or c[3] == 0;
    if (!missing or (w <= 1 and h <= 1)) return;
    const cw = (w + 1) / 2;
    const ch = (h + 1) / 2;
    const half = try gpa.alloc(Cell, cw * ch);
    defer gpa.free(half);
    @memset(half, @splat(0));
    for (0..h) |y| for (0..w) |x| {
        half[y / 2 * cw + x / 2] += cells[y * w + x];
    };
    for (half) |*c| if (c[3] > 0) {
        c.* /= @splat(c[3]);
    };
    try spread(gpa, half, cw, ch);
    for (0..h) |y| for (0..w) |x| {
        const c = &cells[y * w + x];
        if (c[3] > 0) continue;
        // Between the centers of the four nearest averages.
        const fx = std.math.clamp((@as(f32, @floatFromInt(x)) - 0.5) / 2, 0, @as(f32, @floatFromInt(cw - 1)));
        const fy = std.math.clamp((@as(f32, @floatFromInt(y)) - 0.5) / 2, 0, @as(f32, @floatFromInt(ch - 1)));
        const x0: usize = @intFromFloat(fx);
        const y0: usize = @intFromFloat(fy);
        const x1 = @min(x0 + 1, cw - 1);
        const y1 = @min(y0 + 1, ch - 1);
        const u: Cell = @splat(fx - @floor(fx));
        const v: Cell = @splat(fy - @floor(fy));
        const one: Cell = @splat(1);
        c.* = (half[y0 * cw + x0] * (one - u) + half[y0 * cw + x1] * u) * (one - v) + (half[y1 * cw + x0] * (one - u) + half[y1 * cw + x1] * u) * v;
    };
}
