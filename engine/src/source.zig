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
const paintbrush = @import("paint.zig");
const raster = @import("raster.zig");
const Matrix = @import("transform.zig").Matrix;
const vector = @import("vector.zig");

/// Drawn from the layer's origin to `width` and `height`. A line and an arrow run between two opposite corners,
/// in the outline's color and width. A path has points of its own instead of a size.
pub const Shape = struct {
    kind: enum { rectangle, ellipse, line, polygon, star, arrow, path } = .rectangle,
    width: f32 = 100,
    height: f32 = 100,
    /// Rounds the corners of a rectangle.
    radius: f32 = 0,
    /// Corners of a polygon, or tips of a star.
    sides: u16 = 5,
    /// How far out the points between the tips of a star are.
    inner: f32 = 0.5,
    /// Size of an arrow's head, as a multiple of the line's width.
    head: f32 = 4,
    /// The points of a path. Owned.
    outlines: []const vector.Outline = &.{},
    fill: ?Color = null,
    /// Turns the fill into a gradient that starts with its color, across what the shape covers. `angle` is
    /// the direction, counterclockwise from the right.
    fade: ?struct { end: Color = .{ 255, 255, 255 }, opacity: f32 = 1, end_opacity: f32 = 1, angle: f32 = 90, radial: bool = false } = null,
    stroke: ?Color = null,
    stroke_width: f32 = 4,
    /// Where the line lies along the edge. Along an open path it is always centered.
    position: vector.Position = .inside,
    /// Length of a dash and of the gap after it. No dashes when either is 0.
    dash: [2]f32 = .{ 0, 0 },
    cap: vector.Cap = .butt,
    join: vector.Join = .miter,

    pub fn valid(s: Shape) bool {
        const most = 32768;
        const size = switch (s.kind) {
            .path => vector.valid(s.outlines),
            .line, .arrow => @abs(s.width) <= most and @abs(s.height) <= most and @abs(s.width) + @abs(s.height) > 0,
            else => s.width > 0 and s.width <= most and s.height > 0 and s.height <= most,
        };
        if (s.kind != .path and s.outlines.len > 0) return false;
        for ([2]?Color{ s.fill, s.stroke }) |c| if (c) |v| if (!validColor(v)) return false;
        if (s.fade) |f| {
            const shares = f.opacity >= 0 and f.opacity <= 1 and f.end_opacity >= 0 and f.end_opacity <= 1;
            if (!shares or !validColor(f.end) or !(@abs(f.angle) <= 360)) return false;
        }
        for (s.dash) |v| if (!(v >= 0 and v <= most)) return false;
        return size and s.radius >= 0 and s.radius <= most and s.stroke_width > 0 and s.stroke_width <= 2000 and
            s.sides >= 3 and s.sides <= 200 and s.inner >= 0.01 and s.inner <= 1 and s.head >= 1 and s.head <= 100;
    }

    /// The points of any shape, as a path has them. The caller owns them.
    pub fn points(s: Shape, gpa: Allocator) ![]const vector.Outline {
        if (s.kind == .path) return vector.clone(gpa, s.outlines);
        const w: f64 = s.width;
        const h: f64 = s.height;
        const r: f64 = std.math.clamp(s.radius, 0, @min(w, h) / 2);
        const nodes: []const vector.Node = switch (s.kind) {
            .rectangle => try vector.round(gpa, w, h, r, r),
            .ellipse => try vector.round(gpa, w, h, w / 2, h / 2),
            .polygon => try vector.around(gpa, w, h, s.sides, null),
            .star => try vector.around(gpa, w, h, s.sides, s.inner),
            .arrow => try vector.arrow(gpa, w, h, s.stroke_width, s.stroke_width * s.head),
            .line => try gpa.dupe(vector.Node, &.{ vector.corner(0, 0), vector.corner(w, h) }),
            .path => unreachable,
        };
        errdefer gpa.free(nodes);
        const all = try gpa.alloc(vector.Outline, 1);
        all[0] = .{ .nodes = nodes, .closed = s.kind != .line };
        return all;
    }

    /// Whether the older way to draw, which follows the edges of boxes and ovals exactly, can do it.
    fn plain(s: Shape) bool {
        return switch (s.kind) {
            .rectangle, .ellipse => s.fade == null and (s.stroke == null or s.position == .inside and (s.dash[0] == 0 or s.dash[1] == 0) and s.join == .miter),
            .line => (s.dash[0] == 0 or s.dash[1] == 0) and s.cap == .butt,
            else => false,
        };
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

/// Covers the whole canvas, whatever its size.
pub const Cover = struct {
    kind: enum { solid, gradient, pattern } = .solid,
    color: Color = .{ 0, 0, 0 },
    /// The rest is for gradients only.
    end: Color = .{ 255, 255, 255 },
    opacity: f32 = 1,
    end_opacity: f32 = 1,
    radial: bool = false,
    from: [2]f32 = .{ 0, 0 },
    to: [2]f32 = .{ 100, 0 },
    /// Width and height of a pattern, whose pixels are in the layer's table.
    size: [2]u16 = .{ 0, 0 },

    pub fn valid(c: Cover) bool {
        for (c.from ++ c.to) |v| if (!(@abs(v) < 1e6)) return false;
        const far = @abs(c.to[0] - c.from[0]) + @abs(c.to[1] - c.from[1]);
        const sized = c.size[0] >= 1 and c.size[1] >= 1 and c.size[0] <= 1024 and c.size[1] <= 1024;
        return validColor(c.color) and validColor(c.end) and c.opacity >= 0 and c.opacity <= 1 and c.end_opacity >= 0 and c.end_opacity <= 1 and
            (c.kind != .gradient or far >= 0.01) and (c.kind == .pattern) == sized and (c.kind == .pattern or std.meta.eql(c.size, .{ 0, 0 }));
    }
};

/// What the pixels of a fill layer were drawn for.
pub const Covered = struct { area: Rect, matrix: Matrix, cover: Cover };

/// Draws the fill layers again whose settings or canvas are different now.
pub fn refresh(gpa: Allocator, d: *doc.Document) doc.Error!void {
    for (d.nodes.items) |*n| {
        const s = n.source orelse continue;
        if (s.what != .cover) continue;
        const now: Covered = .{ .area = .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h }, .matrix = s.matrix, .cover = s.what.cover };
        if (n.covered) |c| if (std.meta.eql(c, now)) continue;
        const px = try drawCover(gpa, now, if (n.table) |*p| p else null);
        n.pixels.deinit(gpa);
        n.pixels = px;
        n.covered = now;
    }
}

fn drawCover(gpa: Allocator, c: Covered, table: ?*const Plane) doc.Error!Plane {
    var out: Plane = .{ .bpp = 4 };
    errdefer out.deinit(gpa);
    const v = c.cover;
    const inv = c.matrix.inverse() orelse return error.InvalidParams;
    const w: i32 = v.size[0];
    const h: i32 = v.size[1];
    var repeated: []u8 = &.{};
    defer gpa.free(repeated);
    if (v.kind == .pattern) {
        repeated = try gpa.alloc(u8, @intCast(w * h * 4));
        (table orelse return error.InvalidParams).read(.{ .x = 0, .y = 0, .w = w, .h = h }, repeated);
    }
    const g: paintbrush.Gradient = .{
        .brush = .{ .layer = 0, .color = bytes(v.color) },
        .kind = if (v.radial) .radial else .linear,
        .from = v.from,
        .to = v.to,
        .end = bytes(v.end),
    };
    const flat = [4]u8{ g.brush.color[0], g.brush.color[1], g.brush.color[2], 255 };
    // Tiles of one color that are covered in the same way are one tile. Inside, at the edges and in the
    // corners makes nine ways.
    const Way = struct { part: Rect, tile: *tile.Tile };
    var ways: [9]Way = undefined;
    var known: usize = 0;
    const a = c.area;
    var ty = @divFloor(a.y, tile.size);
    while (ty * tile.size < a.y + a.h) : (ty += 1) {
        var tx = @divFloor(a.x, tile.size);
        while (tx * tile.size < a.x + a.w) : (tx += 1) {
            const all: Rect = .{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size };
            const r = all.intersect(a);
            const part: Rect = .{ .x = r.x - all.x, .y = r.y - all.y, .w = r.w, .h = r.h };
            const same = for (ways[0..known]) |k| {
                if (std.meta.eql(k.part, part)) break k.tile;
            } else null;
            if (same) |t| {
                try out.tiles.put(gpa, .{ .x = tx, .y = ty }, t);
                t.refs += 1;
                continue;
            }
            const t = try out.writable(gpa, .{ .x = tx, .y = ty });
            if (v.kind == .solid and known < ways.len) {
                ways[known] = .{ .part = part, .tile = t };
                known += 1;
            }
            for (0..@intCast(r.h)) |j| for (0..@intCast(r.w)) |i| {
                const x = r.x + @as(i32, @intCast(i));
                const y = r.y + @as(i32, @intCast(j));
                const o = t.data[@as(usize, @intCast((y - all.y) * tile.size + x - all.x)) * 4 ..][0..4];
                if (v.kind == .solid) {
                    o.* = flat;
                    continue;
                }
                const q = inv.map(@as(f64, @floatFromInt(x)) + 0.5, @as(f64, @floatFromInt(y)) + 0.5);
                if (v.kind == .gradient) {
                    const k = g.part(.{ @floatCast(q[0]), @floatCast(q[1]) });
                    o[0..3].* = g.mix(k);
                    o[3] = @intFromFloat(@round(255 * (v.opacity + (v.end_opacity - v.opacity) * k)));
                    if (o[3] == 0) o.* = @splat(0);
                } else {
                    const px: i32 = @intFromFloat(@floor(@mod(q[0], @as(f64, @floatFromInt(w)))));
                    const py: i32 = @intFromFloat(@floor(@mod(q[1], @as(f64, @floatFromInt(h)))));
                    o.* = repeated[@as(usize, @intCast(@min(py, h - 1) * w + @min(px, w - 1))) * 4 ..][0..4].*;
                }
            };
        }
    }
    return out;
}

fn bytes(c: Color) [3]u8 {
    return .{ @intCast(c[0]), @intCast(c[1]), @intCast(c[2]) };
}

pub const Source = struct {
    /// Maps the description to the layer's coordinates.
    matrix: Matrix = .{},
    /// Texts are owned.
    what: union(enum) { shape: Shape, text: Text, cover: Cover },

    pub fn clone(s: Source, gpa: Allocator) !Source {
        var c = s;
        if (s.what == .shape) c.what.shape.outlines = try vector.clone(gpa, s.what.shape.outlines);
        if (s.what == .text) {
            const words = try gpa.dupe(u8, s.what.text.text);
            errdefer gpa.free(words);
            c.what.text.font = try gpa.dupe(u8, s.what.text.font);
            c.what.text.text = words;
        }
        return c;
    }

    pub fn deinit(s: *Source, gpa: Allocator) void {
        if (s.what == .shape) vector.free(gpa, s.what.shape.outlines);
        if (s.what != .text) return;
        gpa.free(s.what.text.text);
        gpa.free(s.what.text.font);
    }

    pub fn valid(s: *const Source) bool {
        inline for (std.meta.fields(Matrix)) |f| if (!(@abs(@field(s.matrix, f.name)) < 1e6)) return false;
        return switch (s.what) {
            .shape => |v| v.valid(),
            .text => |v| v.valid(),
            .cover => |v| v.valid(),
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
        // Needs to know the canvas; see `refresh`.
        .cover => {},
        .text => |t| {
            try letters(gpa, t, s.matrix, &path);
            try paint(gpa, &out, &path, t.color);
        },
        .shape => |v| {
            if (!v.plain()) {
                try drawShape(gpa, &out, v, s.matrix);
                return out;
            }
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

/// Draws any shape from its points.
fn drawShape(gpa: Allocator, out: *Plane, v: Shape, m: Matrix) doc.Error!void {
    const outlines = try v.points(gpa);
    defer vector.free(gpa, outlines);
    const scale = @max(@abs(m.a) + @abs(m.c), @abs(m.b) + @abs(m.d));
    var lines: vector.Lines = try .init(gpa, outlines, scale);
    defer lines.deinit();
    const b = lines.box();
    var edge: raster.Path = .{};
    defer edge.deinit(gpa);
    for (lines.lines) |l| for (l.points) |p| try edge.points.append(gpa, m.map(p[0], p[1]));
    const r = edge.bounds() orelse return error.TooLarge;
    if (@as(i64, r.w) * r.h > doc.max_pixels) return error.TooLarge;
    var inside: []f32 = &.{};
    defer gpa.free(inside);
    if (!r.empty()) inside = try lines.cover(gpa, m, r);
    // An arrow has the color of a line, and a line has no inside.
    const fill = if (v.kind == .arrow) v.stroke else if (v.kind == .line) null else v.fill;
    if (fill) |c| if (inside.len > 0) {
        const fade: ?Fade = if (v.fade) |f| .of(c, f, b, m) else null;
        try put(gpa, out, inside, r, c, if (fade) |*f| f else null);
    };
    if (v.kind == .arrow) return;
    const color = v.stroke orelse return;
    const position = if (lines.closed()) v.position else .center;
    const pen: vector.Pen = .{ .width = if (position == .center) v.stroke_width else v.stroke_width * 2, .cap = v.cap, .join = v.join, .dash = .{ v.dash[0], v.dash[1] } };
    const line = try vector.stroke(gpa, try lines.result(), pen, m, scale) orelse return;
    defer gpa.free(line.cover);
    if (position != .center) for (0..@intCast(line.area.h)) |y| for (0..@intCast(line.area.w)) |x| {
        const px = line.area.x + @as(i32, @intCast(x)) - r.x;
        const py = line.area.y + @as(i32, @intCast(y)) - r.y;
        const in = if (px < 0 or py < 0 or px >= r.w or py >= r.h) 0 else inside[@intCast(py * r.w + px)];
        line.cover[y * @as(usize, @intCast(line.area.w)) + x] *= if (position == .inside) in else 1 - in;
    };
    try put(gpa, out, line.cover, line.area, color, null);
}

/// A gradient across a shape.
const Fade = struct {
    g: paintbrush.Gradient,
    opacity: [2]f32,
    back: Matrix,

    /// `b` is what the shape covers: left, top, right, bottom.
    fn of(from: Color, f: anytype, b: [4]f64, m: Matrix) Fade {
        const angle = std.math.degreesToRadians(@as(f64, f.angle));
        const along = [2]f64{ @cos(angle), -@sin(angle) };
        const size = [2]f64{ b[2] - b[0], b[3] - b[1] };
        const mid = [2]f64{ (b[0] + b[2]) / 2, (b[1] + b[3]) / 2 };
        const far = @max(1e-3, if (f.radial) @max(size[0], size[1]) / 2 else (@abs(along[0]) * size[0] + @abs(along[1]) * size[1]) / 2);
        const start = if (f.radial) mid else [2]f64{ mid[0] - along[0] * far, mid[1] - along[1] * far };
        return .{
            .g = .{
                .brush = .{ .layer = 0, .color = bytes(from) },
                .kind = if (f.radial) .radial else .linear,
                .from = .{ @floatCast(start[0]), @floatCast(start[1]) },
                .to = .{ @floatCast(mid[0] + along[0] * far), @floatCast(mid[1] + along[1] * far) },
                .end = bytes(f.end),
            },
            .opacity = .{ f.opacity, f.end_opacity },
            .back = m.inverse() orelse .{},
        };
    }
};

/// Puts one color over what is there, through the area of a path.
fn paint(gpa: Allocator, out: *Plane, path: *const raster.Path, color: Color) doc.Error!void {
    if (path.points.items.len == 0) return;
    const r = path.bounds() orelse return error.TooLarge;
    if (r.empty()) return;
    if (@as(i64, r.w) * r.h > doc.max_pixels) return error.TooLarge;
    const cover = try raster.fill(gpa, path, r);
    defer gpa.free(cover);
    try put(gpa, out, cover, r, color, null);
}

/// Puts a color or a gradient over what is there. `cover` has a value for every pixel of `r`.
fn put(gpa: Allocator, out: *Plane, cover: []const f32, r: Rect, color: Color, fade: ?*const Fade) doc.Error!void {
    const w: usize = @intCast(r.w);
    var ty = @divFloor(r.y, tile.size);
    while (ty * tile.size < r.y + r.h) : (ty += 1) {
        var tx = @divFloor(r.x, tile.size);
        while (tx * tile.size < r.x + r.w) : (tx += 1) {
            const c = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
            var t: ?*tile.Tile = null;
            for (0..@intCast(c.h)) |y| for (0..@intCast(c.w)) |x| {
                var k = cover[(@as(usize, @intCast(c.y - r.y)) + y) * w + @as(usize, @intCast(c.x - r.x)) + x];
                var mix = color;
                if (fade) |f| {
                    const p = f.back.map(@as(f64, @floatFromInt(c.x + @as(i32, @intCast(x)))) + 0.5, @as(f64, @floatFromInt(c.y + @as(i32, @intCast(y)))) + 0.5);
                    const q = f.g.part(.{ @floatCast(p[0]), @floatCast(p[1]) });
                    for (&mix, f.g.mix(q)) |*o, b| o.* = b;
                    k *= f.opacity[0] + (f.opacity[1] - f.opacity[0]) * q;
                }
                if (k < 1.0 / 512.0) continue;
                if (t == null) t = try out.writable(gpa, .{ .x = tx, .y = ty });
                const px = t.?.data[((@as(usize, @intCast(c.y - ty * tile.size)) + y) * tile.size + @as(usize, @intCast(c.x - tx * tile.size)) + x) * 4 ..][0..4];
                const below = @as(f32, @floatFromInt(px[3])) / 255 * (1 - k);
                const a = k + below;
                for (px[0..3], mix) |*o, v| o.* = @intFromFloat(@round((@as(f32, @floatFromInt(v)) * k + @as(f32, @floatFromInt(o.*)) * below) / a));
                px[3] = @intFromFloat(@round(@min(1, a) * 255));
            };
        }
    }
}
