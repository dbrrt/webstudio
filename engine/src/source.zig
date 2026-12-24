//! Shapes and text: layers whose pixels are drawn from a description that stays editable.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Color = @import("adjust.zig").Color;
const validColor = @import("adjust.zig").validColor;
const font = @import("font.zig");
const raster = @import("raster.zig");
const Matrix = @import("transform.zig").Matrix;

/// Drawn from the layer's origin to `width` and `height`. The outline lies inside the edge. A line runs
/// between two opposite corners, in the outline's color and width.
pub const Shape = struct {
    kind: enum { rectangle, ellipse, line } = .rectangle,
    width: f32,
    height: f32,
    /// Rounds the corners of a rectangle.
    radius: f32 = 0,
    fill: ?Color = null,
    stroke: ?Color = null,
    stroke_width: f32 = 4,

    pub fn valid(s: Shape) bool {
        const most = 32768;
        const size = if (s.kind == .line)
            @abs(s.width) <= most and @abs(s.height) <= most and @abs(s.width) + @abs(s.height) > 0
        else
            s.width > 0 and s.width <= most and s.height > 0 and s.height <= most;
        for ([2]?Color{ s.fill, s.stroke }) |c| if (c) |v| if (!validColor(v)) return false;
        return size and s.radius >= 0 and s.radius <= most and s.stroke_width > 0 and s.stroke_width <= 2000;
    }
};

/// The first line's top is at the layer's origin. The origin is the left end, middle or right end of
/// every line, depending on `alignment`.
pub const Text = struct {
    text: []const u8,
    /// Full name of a font.
    font: []const u8,
    size: f32 = 48,
    color: Color = .{ 0, 0, 0 },
    alignment: enum { left, center, right } = .left,
    /// Distance between lines, as a multiple of the size.
    line_height: f32 = 1.2,
    /// Extra distance between characters, in pixels.
    spacing: f32 = 0,

    pub fn valid(s: Text) bool {
        return s.text.len <= 10_000 and std.unicode.utf8ValidateSlice(s.text) and s.font.len > 0 and s.font.len <= 255 and
            std.unicode.utf8ValidateSlice(s.font) and s.size >= 1 and s.size <= 4000 and validColor(s.color) and
            s.line_height >= 0.1 and s.line_height <= 10 and @abs(s.spacing) <= 1000;
    }
};

pub const Source = struct {
    /// Maps the description to the layer's coordinates.
    matrix: Matrix = .{},
    /// Texts are owned.
    what: union(enum) { shape: Shape, text: Text },

    pub fn clone(s: Source, gpa: Allocator) !Source {
        var c = s;
        if (s.what == .text) {
            const words = try gpa.dupe(u8, s.what.text.text);
            errdefer gpa.free(words);
            c.what.text.font = try gpa.dupe(u8, s.what.text.font);
            c.what.text.text = words;
        }
        return c;
    }

    pub fn deinit(s: *Source, gpa: Allocator) void {
        if (s.what != .text) return;
        gpa.free(s.what.text.text);
        gpa.free(s.what.text.font);
    }

    pub fn valid(s: *const Source) bool {
        inline for (std.meta.fields(Matrix)) |f| if (!(@abs(@field(s.matrix, f.name)) < 1e6)) return false;
        return switch (s.what) {
            .shape => |v| v.valid(),
            .text => |v| v.valid(),
        };
    }
};

/// Draws a description. The caller owns the plane.
pub fn render(gpa: Allocator, s: Source) doc.Error!Plane {
    if (!s.valid()) return error.InvalidParams;
    var out: Plane = .{ .bpp = 4 };
    errdefer out.deinit(gpa);
    var path: raster.Path = .{};
    defer path.deinit(gpa);
    switch (s.what) {
        .text => |t| {
            try letters(gpa, t, s.matrix, &path);
            try paint(gpa, &out, &path, t.color);
        },
        .shape => |v| {
            const w: f64 = v.width;
            const h: f64 = v.height;
            const line: f64 = v.stroke_width;
            if (v.kind == .line) {
                const len = @sqrt(w * w + h * h);
                const nx = -h / len * line / 2;
                const ny = w / len * line / 2;
                for ([4][2]f64{ .{ nx, ny }, .{ w + nx, h + ny }, .{ w - nx, h - ny }, .{ -nx, -ny } }) |q| try path.points.append(gpa, s.matrix.map(q[0], q[1]));
                try path.close(gpa);
                if (v.stroke) |c| try paint(gpa, &out, &path, c);
                return out;
            }
            try ring(gpa, v, 0, s.matrix, &path, false);
            if (v.fill) |c| try paint(gpa, &out, &path, c);
            if (v.stroke) |c| {
                if (2 * line < @min(w, h)) try ring(gpa, v, line, s.matrix, &path, true);
                try paint(gpa, &out, &path, c);
            }
        },
    }
    return out;
}

/// The edge of a shape, moved inward by `inset`.
fn ring(gpa: Allocator, v: Shape, inset: f64, m: Matrix, path: *raster.Path, reverse: bool) !void {
    const w = v.width - 2 * inset;
    const h = v.height - 2 * inset;
    const rx = if (v.kind == .ellipse) w / 2 else std.math.clamp(v.radius - inset, 0, @min(w, h) / 2);
    const ry = if (v.kind == .ellipse) h / 2 else rx;
    const scale = @max(@abs(m.a) + @abs(m.c), @abs(m.b) + @abs(m.d));
    // Enough lines that the curve is within a twentieth of a pixel.
    const n: usize = if (rx <= 0) 0 else @intFromFloat(std.math.clamp(@ceil(@sqrt(@max(rx, ry) * scale) * 2.5), 4, 400));
    const start = path.points.items.len;
    // Corners from the bottom right, clockwise on screen.
    for ([4][2]f64{ .{ 1, 1 }, .{ 0, 1 }, .{ 0, 0 }, .{ 1, 0 } }, 0..) |corner, q| {
        const cx = inset + (if (corner[0] == 1) w - rx else rx);
        const cy = inset + (if (corner[1] == 1) h - ry else ry);
        for (0..n + 1) |i| {
            const a = (@as(f64, @floatFromInt(q)) + (if (n == 0) 0 else @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n)))) * std.math.pi / 2;
            try path.points.append(gpa, m.map(cx + @cos(a) * rx, cy + @sin(a) * ry));
        }
    }
    if (reverse) std.mem.reverse(raster.Point, path.points.items[start..]);
    try path.close(gpa);
}

fn letters(gpa: Allocator, t: Text, m: Matrix, path: *raster.Path) doc.Error!void {
    const f = font.find(t.font) orelse return error.NoFont;
    const k = t.size / f.units;
    // A twentieth of a pixel, in font units.
    const tolerance = 0.05 / @max(1e-9, k * @max(@abs(m.a) + @abs(m.c), @abs(m.b) + @abs(m.d)));
    var y = f.ascent * k;
    var lines = std.mem.splitScalar(u8, t.text, '\n');
    while (lines.next()) |line| : (y += @as(f64, t.size) * t.line_height) {
        var x: f64 = 0;
        // The first round measures and the second one draws.
        for (0..2) |round| {
            var before: ?u16 = null;
            var it = (std.unicode.Utf8View.init(line) catch return error.InvalidParams).iterator();
            while (it.nextCodepoint()) |c| {
                if (c == '\r') continue;
                const g = f.glyph(if (c == '\t') ' ' else c);
                if (before) |b| x += f.pair(b, g) * k + t.spacing;
                if (round == 1) try f.outline(gpa, g, .{ m.a * k, m.b * k, -m.c * k, -m.d * k, m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f }, tolerance, path);
                x += f.advance(g) * k;
                before = g;
            }
            if (round == 0) x = switch (t.alignment) {
                .left => 0,
                .center => -x / 2,
                .right => -x,
            };
        }
    }
}

/// Puts one color over what is there, through the area of a path.
fn paint(gpa: Allocator, out: *Plane, path: *const raster.Path, color: Color) doc.Error!void {
    if (path.points.items.len == 0) return;
    const r = path.bounds() orelse return error.TooLarge;
    if (r.empty()) return;
    if (@as(i64, r.w) * r.h > doc.max_pixels) return error.TooLarge;
    const cover = try raster.fill(gpa, path, r);
    defer gpa.free(cover);
    const w: usize = @intCast(r.w);
    var ty = @divFloor(r.y, tile.size);
    while (ty * tile.size < r.y + r.h) : (ty += 1) {
        var tx = @divFloor(r.x, tile.size);
        while (tx * tile.size < r.x + r.w) : (tx += 1) {
            const c = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
            var t: ?*tile.Tile = null;
            for (0..@intCast(c.h)) |y| for (0..@intCast(c.w)) |x| {
                const k = cover[(@as(usize, @intCast(c.y - r.y)) + y) * w + @as(usize, @intCast(c.x - r.x)) + x];
                if (k < 1.0 / 512.0) continue;
                if (t == null) t = try out.writable(gpa, .{ .x = tx, .y = ty });
                const px = t.?.data[((@as(usize, @intCast(c.y - ty * tile.size)) + y) * tile.size + @as(usize, @intCast(c.x - tx * tile.size)) + x) * 4 ..][0..4];
                const below = @as(f32, @floatFromInt(px[3])) / 255 * (1 - k);
                const a = k + below;
                for (px[0..3], color) |*o, v| o.* = @intFromFloat(@round((@as(f32, @floatFromInt(v)) * k + @as(f32, @floatFromInt(o.*)) * below) / a));
                px[3] = @intFromFloat(@round(@min(1, a) * 255));
            };
        }
    }
}
