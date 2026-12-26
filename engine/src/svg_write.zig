//! Writes SVG files. Shapes, text and fills stay sharp at any size, and other layers become pictures inside the
//! file. The work is cut into steps, as for the other exports.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const Node = doc.Node;
const Color = @import("adjust.zig").Color;
const Matrix = @import("transform.zig").Matrix;
const Mode = @import("blend.zig").Mode;
const png = @import("png.zig");
const source = @import("source.zig");
const letters = @import("letters.zig");
const vector = @import("vector.zig");

const Item = struct { node: usize, end: bool = false };
const rows_per_step = 64;

/// The name in CSS, for the modes that browsers have.
pub fn modeName(m: Mode) ?[]const u8 {
    return switch (m) {
        .normal => "normal",
        .multiply => "multiply",
        .screen => "screen",
        .overlay => "overlay",
        .darken => "darken",
        .lighten => "lighten",
        .color_dodge => "color-dodge",
        .color_burn => "color-burn",
        .hard_light => "hard-light",
        .soft_light => "soft-light",
        .difference => "difference",
        .exclusion => "exclusion",
        .hue => "hue",
        .saturation => "saturation",
        .color => "color",
        .luminosity => "luminosity",
        .add => "plus-lighter",
        else => null,
    };
}

pub const Writer = struct {
    gpa: Allocator,
    d: *const Document,
    items: std.ArrayList(Item) = .empty,
    out: std.ArrayList(u8) = .empty,
    item: usize = 0,
    /// Numbers for what is referred to.
    ids: usize = 0,
    /// The picture that is being written, and its next row.
    encoder: ?*png.Encoder = null,
    area: Rect = undefined,
    y: i32 = 0,

    pub fn init(gpa: Allocator, d: *const Document) doc.Error!Writer {
        var w: Writer = .{ .gpa = gpa, .d = d };
        errdefer w.deinit();
        try w.list(0);
        try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\">\n", .{ d.w, d.h, d.w, d.h });
        return w;
    }

    pub fn deinit(w: *Writer) void {
        if (w.encoder) |e| e.destroy();
        w.items.deinit(w.gpa);
        w.out.deinit(w.gpa);
    }

    pub fn progress(w: *const Writer) f64 {
        return @as(f64, @floatFromInt(w.item)) / @as(f64, @floatFromInt(w.items.items.len + 1));
    }

    fn list(w: *Writer, parent: u32) doc.Error!void {
        for (w.d.nodes.items, 0..) |*n, i| {
            if (n.parent != parent or n.kind == .adjustment) continue;
            try w.items.append(w.gpa, .{ .node = i });
            if (n.kind != .group) continue;
            try w.list(n.id);
            try w.items.append(w.gpa, .{ .node = i, .end = true });
        }
    }

    fn print(w: *Writer, comptime f: []const u8, args: anytype) !void {
        try w.out.print(w.gpa, f, args);
    }

    /// Returns whether there is more to do. Then `out` holds the file.
    pub fn step(w: *Writer) doc.Error!bool {
        if (w.item == w.items.items.len) {
            try w.print("</svg>\n", .{});
            return false;
        }
        const it = w.items.items[w.item];
        const n = &w.d.nodes.items[it.node];
        if (w.encoder != null) {
            if (try w.rows(n)) w.item += 1;
            return true;
        }
        if (it.end) {
            try w.print("</g>\n", .{});
        } else if (n.kind == .group) {
            try w.print("<g", .{});
            try w.common(n);
            try w.print(">\n", .{});
        } else if (!try w.drawn(n)) {
            if (!try w.picture(n)) return true;
        }
        w.item += 1;
        return true;
    }

    /// Name, opacity, mode and visibility.
    fn common(w: *Writer, n: *const Node) !void {
        try w.print(" data-name=\"", .{});
        for (n.name) |c| switch (c) {
            '&' => try w.print("&amp;", .{}),
            '<' => try w.print("&lt;", .{}),
            '"' => try w.print("&quot;", .{}),
            0...31 => try w.print(" ", .{}),
            else => try w.out.append(w.gpa, c),
        };
        try w.print("\"", .{});
        const opacity = n.opacity * n.fill;
        if (opacity != 1) try w.print(" opacity=\"{d}\"", .{opacity});
        if (!n.visible) try w.print(" display=\"none\"", .{});
        const mode = modeName(n.mode) orelse "normal";
        const alone = n.kind == .group and !n.through;
        if (n.mode != .normal or alone) {
            try w.print(" style=\"", .{});
            if (n.mode != .normal) try w.print("mix-blend-mode:{s};", .{mode});
            if (alone) try w.print("isolation:isolate", .{});
            try w.print("\"", .{});
        }
    }

    fn place(w: *Writer, m: Matrix) !void {
        if (std.meta.eql(m, Matrix{})) return;
        try w.print(" transform=\"matrix({d} {d} {d} {d} {d} {d})\"", .{ m.a, m.b, m.c, m.d, m.e, m.f });
    }

    /// Writes what has a description. Returns false when only the pixels can be written.
    fn drawn(w: *Writer, n: *const Node) doc.Error!bool {
        const s = n.source orelse return false;
        // Filters work on pixels.
        if (n.filters.len > 0) return false;
        const m = s.matrix.then(.{ .e = @floatFromInt(n.x), .f = @floatFromInt(n.y) });
        switch (s.what) {
            .shape => |v| try w.shape(n, v, m),
            .text => |t| {
                const all = letters.layout(w.gpa, t) catch |e| return if (e == error.NoFont) false else e;
                defer w.gpa.free(all);
                try w.print("<g", .{});
                try w.common(n);
                try w.place(m);
                try w.print(">\n", .{});
                var from: usize = 0;
                while (from < all.len) {
                    var to = from + 1;
                    while (to < all.len and std.meta.eql(all[to].color, all[from].color)) to += 1;
                    const outlines = try letters.outlines(w.gpa, all[from..to]);
                    defer vector.free(w.gpa, outlines);
                    if (outlines.len > 0) {
                        try w.print("<path", .{});
                        try w.path(outlines);
                        try w.color("fill", all[from].color);
                        try w.print("/>\n", .{});
                    }
                    from = to;
                }
                try w.print("</g>\n", .{});
            },
            .cover => |c| {
                if (c.kind == .pattern) return false;
                var id: usize = 0;
                if (c.kind == .gradient) {
                    const a = m.map(c.from[0], c.from[1]);
                    const b = m.map(c.to[0], c.to[1]);
                    id = try w.gradient(c.radial, a, b, c.color, c.end, .{ c.opacity, c.end_opacity });
                }
                try w.print("<rect width=\"{d}\" height=\"{d}\"", .{ w.d.w, w.d.h });
                if (id > 0) try w.print(" fill=\"url(#p{d})\"", .{id}) else try w.color("fill", c.color);
                try w.common(n);
                try w.print("/>\n", .{});
            },
        }
        return true;
    }

    fn color(w: *Writer, name: []const u8, c: ?Color) !void {
        if (c) |v| try w.print(" {s}=\"#{x:0>2}{x:0>2}{x:0>2}\"", .{ name, v[0], v[1], v[2] }) else try w.print(" {s}=\"none\"", .{name});
    }

    fn gradient(w: *Writer, radial: bool, a: [2]f64, b: [2]f64, first: Color, last: Color, opacity: [2]f32) !usize {
        w.ids += 1;
        const name = if (radial) "radialGradient" else "linearGradient";
        try w.print("<{s} id=\"p{d}\" gradientUnits=\"userSpaceOnUse\"", .{ name, w.ids });
        if (radial) try w.print(" cx=\"{d}\" cy=\"{d}\" r=\"{d}\">", .{ a[0], a[1], std.math.hypot(b[0] - a[0], b[1] - a[1]) }) else {
            try w.print(" x1=\"{d}\" y1=\"{d}\" x2=\"{d}\" y2=\"{d}\">", .{ a[0], a[1], b[0], b[1] });
        }
        for ([2]Color{ first, last }, opacity, 0..) |c, o, i| {
            try w.print("<stop offset=\"{d}\"", .{i});
            try w.color("stop-color", c);
            if (o != 1) try w.print(" stop-opacity=\"{d}\"", .{o});
            try w.print("/>", .{});
        }
        try w.print("</{s}>\n", .{name});
        return w.ids;
    }

    /// The element with its geometry, still open for more attributes.
    fn geometry(w: *Writer, v: source.Shape) !void {
        switch (v.kind) {
            .rectangle => {
                try w.print("<rect width=\"{d}\" height=\"{d}\"", .{ v.width, v.height });
                if (v.radius > 0) try w.print(" rx=\"{d}\"", .{v.radius});
            },
            .ellipse => try w.print("<ellipse cx=\"{d}\" cy=\"{d}\" rx=\"{d}\" ry=\"{d}\"", .{ v.width / 2, v.height / 2, v.width / 2, v.height / 2 }),
            .line => try w.print("<line x2=\"{d}\" y2=\"{d}\"", .{ v.width, v.height }),
            else => {
                const outlines = try v.points(w.gpa);
                defer vector.free(w.gpa, outlines);
                try w.print("<path", .{});
                try w.path(outlines);
            },
        }
    }

    fn line(w: *Writer, v: source.Shape, width: f32) !void {
        try w.color("stroke", v.stroke);
        try w.print(" stroke-width=\"{d}\"", .{width});
        if (v.kind != .ellipse) try w.print(" stroke-miterlimit=\"{d}\"", .{vector.miter_limit});
        if (v.cap != .butt) try w.print(" stroke-linecap=\"{s}\"", .{@tagName(v.cap)});
        if (v.join != .miter) try w.print(" stroke-linejoin=\"{s}\"", .{@tagName(v.join)});
        if (v.dash[0] > 0 and v.dash[1] > 0) try w.print(" stroke-dasharray=\"{d} {d}\"", .{ v.dash[0], v.dash[1] });
    }

    fn shape(w: *Writer, n: *const Node, given: source.Shape, m: Matrix) doc.Error!void {
        var v = given;
        if (v.kind == .arrow) {
            v.fill = v.stroke;
            v.fade = null;
        }
        if (v.kind == .line) v.fill = null;
        const lined = v.stroke != null and v.kind != .arrow;
        const open = v.kind == .line or v.kind == .path and for (v.outlines) |o| {
            if (!o.closed) break true;
        } else false;
        const position: vector.Position = if (open) .center else v.position;
        var paint: usize = 0;
        if (v.fill != null) if (v.fade) |f| {
            const g = source.Fade.of(v.fill.?, f, try v.box(w.gpa), .{}).g;
            paint = try w.gradient(f.radial, .{ g.from[0], g.from[1] }, .{ g.to[0], g.to[1] }, v.fill.?, f.end, .{ f.opacity, f.end_opacity });
        };
        // A line inside is a wider one that the shape cuts off, and one outside is what the shape leaves of it.
        if (lined and position != .center) {
            w.ids += 1;
            const id = w.ids;
            if (position == .inside) {
                try w.print("<clipPath id=\"c{d}\">", .{id});
                try w.geometry(v);
                try w.print("/></clipPath>\n", .{});
            } else {
                const b = try v.box(w.gpa);
                const far: f64 = @as(f64, v.stroke_width) * 2 * vector.miter_limit;
                const all = .{ b[0] - far, b[1] - far, b[2] - b[0] + far * 2, b[3] - b[1] + far * 2 };
                try w.print("<mask id=\"c{d}\" maskUnits=\"userSpaceOnUse\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\">", .{id} ++ all);
                try w.print("<rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#fff\"/>", all);
                try w.geometry(v);
                try w.print("/></mask>\n<g data-outline=\"outside\"", .{});
                try w.common(n);
                try w.place(m);
                try w.print(">\n", .{});
                try w.geometry(v);
                try w.inner(v, paint);
                try w.print("/>\n", .{});
                try w.geometry(v);
                try w.print(" fill=\"none\"", .{});
                try w.line(v, v.stroke_width * 2);
                try w.print(" mask=\"url(#c{d})\"/>\n</g>\n", .{id});
                return;
            }
        }
        try w.geometry(v);
        try w.common(n);
        try w.place(m);
        try w.inner(v, paint);
        if (lined) try w.line(v, if (position == .inside) v.stroke_width * 2 else v.stroke_width);
        if (lined and position == .inside) try w.print(" data-outline=\"inside\" clip-path=\"url(#c{d})\"", .{w.ids});
        try w.print("/>\n", .{});
    }

    fn inner(w: *Writer, v: source.Shape, paint: usize) !void {
        if (paint > 0) return w.print(" fill=\"url(#p{d})\"", .{paint});
        try w.color("fill", v.fill);
    }

    fn path(w: *Writer, all: []const vector.Outline) !void {
        var alternate = all.len > 1;
        var groups: usize = 0;
        for (all, 0..) |o, i| {
            if (i == 0 or o.op != .same) groups += 1;
            if (i > 0 and o.op != .exclude) alternate = false;
        }
        if (groups > 1 and !alternate) {
            // Only the result of the other ways to combine can be written.
            var lines: vector.Lines = try .init(w.gpa, all, 4);
            defer lines.deinit();
            try w.print(" d=\"", .{});
            for (try lines.result()) |l| {
                for (l.points, 0..) |p, i| try w.print("{s}{d} {d}", .{ if (i == 0) "M" else "L", @as(f32, @floatCast(p[0])), @as(f32, @floatCast(p[1])) });
                try w.print("Z", .{});
            }
            return w.print("\"", .{});
        }
        if (alternate) try w.print(" fill-rule=\"evenodd\" clip-rule=\"evenodd\"", .{});
        try w.print(" d=\"", .{});
        for (all) |o| {
            const count = o.nodes.len;
            try w.print("M{d} {d}", .{ o.nodes[0][0], o.nodes[0][1] });
            for (1..count + @intFromBool(o.closed)) |i| {
                const a = o.nodes[i - 1];
                const b = o.nodes[i % count];
                if (a[4] == 0 and a[5] == 0 and b[2] == 0 and b[3] == 0) {
                    if (i < count) try w.print("L{d} {d}", .{ b[0], b[1] });
                    continue;
                }
                // Added with more digits, so that reading gives the same handles again.
                try w.print("C{d} {d} {d} {d} {d} {d}", .{ sum(a[0], a[4]), sum(a[1], a[5]), sum(b[0], b[2]), sum(b[1], b[3]), b[0], b[1] });
            }
            if (o.closed) try w.print("Z", .{});
        }
        try w.print("\"", .{});
    }

    fn sum(a: f32, b: f32) f64 {
        return @as(f64, a) + b;
    }

    /// Starts a picture. Returns true when there is nothing more to do for this layer.
    fn picture(w: *Writer, n: *const Node) doc.Error!bool {
        const p = n.shown();
        var r = p.bounds();
        r.x += n.x;
        r.y += n.y;
        r = r.intersect(w.d.canvas());
        if (r.empty()) return true;
        if (n.mask == null and std.meta.eql(r, w.d.canvas())) if (try w.plain(n, r)) |c| {
            try w.print("<rect width=\"{d}\" height=\"{d}\"", .{ r.w, r.h });
            try w.color("fill", c);
            try w.common(n);
            try w.print("/>\n", .{});
            return true;
        };
        w.area = r;
        w.y = 0;
        w.encoder = try .create(w.gpa, @intCast(r.w), @intCast(r.h), false, 8);
        return false;
    }

    /// The color of a layer that has only one, as a background has.
    fn plain(w: *Writer, n: *const Node, r: Rect) !?Color {
        const row = try w.gpa.alloc(u8, @intCast(r.w * 4));
        defer w.gpa.free(row);
        const first = n.shown().rgba(r.x - n.x, r.y - n.y);
        if (first[3] != 255) return null;
        for (0..@intCast(r.h)) |y| {
            n.shown().read(.{ .x = r.x - n.x, .y = r.y - n.y + @as(i32, @intCast(y)), .w = r.w, .h = 1 }, row);
            for (std.mem.bytesAsSlice([4]u8, row)) |v| if (!std.meta.eql(v, first)) return null;
        }
        return .{ first[0], first[1], first[2] };
    }

    /// Returns whether the picture is complete.
    fn rows(w: *Writer, n: *const Node) doc.Error!bool {
        const e = w.encoder.?;
        const r: Rect = .{ .x = w.area.x - n.x, .y = w.area.y - n.y + w.y, .w = w.area.w, .h = @min(rows_per_step, w.area.h - w.y) };
        const count: usize = @intCast(r.w * r.h);
        const px = try w.gpa.alloc(u8, count * 5);
        defer w.gpa.free(px);
        n.shown().read(r, px[0 .. count * 4]);
        if (n.mask_enabled) if (n.mask) |*m| {
            m.read(r, px[count * 4 ..]);
            for (px[count * 4 ..], 0..) |v, i| px[i * 4 + 3] = @intCast((@as(u32, px[i * 4 + 3]) * v + 127) / 255);
        };
        try e.write(u8, px[0 .. count * 4]);
        w.y += r.h;
        if (w.y < w.area.h) return false;
        const file = try e.finish();
        defer w.gpa.free(file);
        e.destroy();
        w.encoder = null;
        try w.print("<image x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"", .{ w.area.x, w.area.y, w.area.w, w.area.h });
        try w.common(n);
        try w.print(" href=\"data:image/png;base64,", .{});
        const code = std.base64.standard.Encoder;
        _ = code.encode(try w.out.addManyAsSlice(w.gpa, code.calcSize(file.len)), file);
        try w.print("\"/>\n", .{});
        return true;
    }
};
