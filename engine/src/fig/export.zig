//! PNG and SVG export for FigFool documents.
const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const session = @import("session.zig");
const Document = session.Document;
const Error = session.Error;
const Layer = session.Layer;
const render = @import("render.zig");

pub fn svg(d: *const Document, gpa: Allocator) Error![]u8 {
    var min_x: f32 = 1e9;
    var min_y: f32 = 1e9;
    var max_x: f32 = -1e9;
    var max_y: f32 = -1e9;
    var count: usize = 0;
    for (d.layers.items) |l| {
        if (l.hidden or l.page != d.active_page) continue;
        min_x = @min(min_x, l.x);
        min_y = @min(min_y, l.y);
        max_x = @max(max_x, l.x + l.w);
        max_y = @max(max_y, l.y + l.h);
        count += 1;
    }
    if (count == 0) {
        min_x = 0;
        min_y = 0;
        max_x = 400;
        max_y = 300;
    }
    const w = @max(1, max_x - min_x);
    const h = @max(1, max_y - min_y);
    var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 512);
    errdefer out.deinit();
    const writer = &out.writer;
    writeSvg(d, writer, min_x, min_y, w, h) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn writeSvg(d: *const Document, w: *std.Io.Writer, ox: f32, oy: f32, width: f32, height: f32) !void {
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"{d} {d} {d} {d}\" width=\"{d}\" height=\"{d}\">", .{ ox, oy, width, height, width, height });
    for (d.layers.items) |l| {
        if (l.hidden or l.page != d.active_page) continue;
        const fill = l.fill;
        if (l.kind == .ellipse) {
            try w.print("<ellipse cx=\"{d}\" cy=\"{d}\" rx=\"{d}\" ry=\"{d}\" fill=\"rgb({d},{d},{d})\" opacity=\"{d}\"", .{
                l.x + l.w * 0.5, l.y + l.h * 0.5, l.w * 0.5, l.h * 0.5, fill[0], fill[1], fill[2], l.opacity,
            });
            try writeStrokeAndTransform(l, w);
            try w.writeAll("/>");
        } else if (l.kind == .text) {
            try w.print("<text x=\"{d}\" y=\"{d}\" font-size=\"{d}\" font-family=\"sans-serif\" fill=\"rgb({d},{d},{d})\" opacity=\"{d}\"", .{
                l.x, l.y + @as(f32, @floatFromInt(l.font_size)), l.font_size, fill[0], fill[1], fill[2], l.opacity,
            });
            try writeTransform(l, w);
            try w.writeAll(">");
            try writeXmlText(w, if (l.text.len > 0) l.text else l.name);
            try w.writeAll("</text>");
        } else if (l.kind == .pen and l.point_count >= 2) {
            try w.writeAll("<path d=\"");
            var i: u8 = 0;
            while (i < l.point_count) : (i += 1) {
                try w.print("{s}{d} {d}", .{ if (i == 0) "M" else " L", l.pts[i * 2], l.pts[i * 2 + 1] });
            }
            if (l.closed) try w.writeAll(" Z");
            if (l.closed) {
                try w.print("\" fill=\"rgb({d},{d},{d})\"", .{ fill[0], fill[1], fill[2] });
            } else {
                try w.writeAll("\" fill=\"none\"");
            }
            try w.print(" stroke=\"rgb({d},{d},{d})\" stroke-width=\"{d}\" opacity=\"{d}\"/>", .{
                l.stroke_color[0], l.stroke_color[1], l.stroke_color[2], @max(1, l.stroke), l.opacity,
            });
        } else {
            try w.print("<rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" rx=\"{d}\" fill=\"rgb({d},{d},{d})\" opacity=\"{d}\"", .{
                l.x, l.y, l.w, l.h, l.radius, fill[0], fill[1], fill[2], l.opacity,
            });
            try writeStrokeAndTransform(l, w);
            try w.writeAll("/>");
        }
    }
    try w.writeAll("</svg>");
}

fn writeStrokeAndTransform(l: Layer, w: *std.Io.Writer) !void {
    if (l.stroke > 0) {
        try w.print(" stroke=\"rgb({d},{d},{d})\" stroke-width=\"{d}\"", .{ l.stroke_color[0], l.stroke_color[1], l.stroke_color[2], l.stroke });
    }
    try writeTransform(l, w);
}

fn writeTransform(l: Layer, w: *std.Io.Writer) !void {
    if (l.rotation != 0) {
        try w.print(" transform=\"rotate({d} {d} {d})\"", .{ l.rotation, l.x + l.w * 0.5, l.y + l.h * 0.5 });
    }
}

fn writeXmlText(w: *std.Io.Writer, text: []const u8) !void {
    for (text) |c| switch (c) {
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '"' => try w.writeAll("&quot;"),
        else => try w.writeByte(c),
    };
}

pub fn png(d: *Document, gpa: Allocator, scale: f32) Error![]u8 {
    var min_x: f32 = 1e9;
    var min_y: f32 = 1e9;
    var max_x: f32 = -1e9;
    var max_y: f32 = -1e9;
    var count: usize = 0;
    for (d.layers.items) |l| {
        if (l.hidden or l.page != d.active_page) continue;
        min_x = @min(min_x, l.x);
        min_y = @min(min_y, l.y);
        max_x = @max(max_x, l.x + l.w);
        max_y = @max(max_y, l.y + l.h);
        count += 1;
    }
    if (count == 0) {
        min_x = 0;
        min_y = 0;
        max_x = 64;
        max_y = 64;
    }
    const s = std.math.clamp(scale, 0.25, 4);
    const w: u32 = @intFromFloat(std.math.clamp(@ceil((max_x - min_x) * s), 1, 2048));
    const h: u32 = @intFromFloat(std.math.clamp(@ceil((max_y - min_y) * s), 1, 2048));
    const rgba = try gpa.alloc(u8, @as(usize, w) * h * 4);
    defer gpa.free(rgba);
    try render.view(d, w, h, min_x, min_y, s, .{ 0, 0, 0, 0 }, rgba);
    return encodePng(gpa, w, h, rgba);
}

fn encodePng(gpa: Allocator, w: u32, h: u32, rgba: []const u8) Error![]u8 {
    const stride = @as(usize, w) * 4 + 1;
    const raw = try gpa.alloc(u8, stride * h);
    defer gpa.free(raw);
    for (0..h) |y| {
        raw[y * stride] = 0; // filter none
        @memcpy(raw[y * stride + 1 .. (y + 1) * stride], rgba[y * w * 4 .. (y + 1) * w * 4]);
    }
    const compressed = deflate(gpa, raw) catch return error.OutOfMemory;
    defer gpa.free(compressed);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, "\x89PNG\r\n\x1a\n");
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], w, .big);
    std.mem.writeInt(u32, ihdr[4..8], h, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // RGBA
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = 0;
    try writeChunk(gpa, &out, "IHDR", &ihdr);
    try writeChunk(gpa, &out, "IDAT", compressed);
    try writeChunk(gpa, &out, "IEND", &.{});
    return out.toOwnedSlice(gpa);
}

fn deflate(gpa: Allocator, data: []const u8) ![]u8 {
    var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 1024);
    errdefer out.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    const c = try gpa.create(flate.Compress);
    defer gpa.destroy(c);
    c.* = flate.Compress.init(&out.writer, window, .zlib, .level_3) catch return error.OutOfMemory;
    c.writer.writeAll(data) catch return error.OutOfMemory;
    c.finish() catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn writeChunk(gpa: Allocator, out: *std.ArrayList(u8), name: *const [4]u8, data: []const u8) Error!void {
    var n: [4]u8 = undefined;
    std.mem.writeInt(u32, &n, @intCast(data.len), .big);
    try out.appendSlice(gpa, &n);
    const start = out.items.len;
    try out.appendSlice(gpa, name);
    try out.appendSlice(gpa, data);
    std.mem.writeInt(u32, &n, std.hash.Crc32.hash(out.items[start..]), .big);
    try out.appendSlice(gpa, &n);
}
