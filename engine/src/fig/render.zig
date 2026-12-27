//! CPU render of a FigFool document. This is the picture reference.
const std = @import("std");
const Document = @import("session.zig").Document;
const Error = @import("session.zig").Error;

pub fn frame(d: *Document, width: u32, height: u32, ox: f32, oy: f32, out: []u8) Error!void {
    if (width == 0 or height == 0 or out.len < width * height * 4) return error.InvalidParams;
    @memset(out[0 .. width * height * 4], 0);
    for (d.layers.items) |layer| {
        if (layer.hidden) continue;
        paint(d, layer, width, height, ox, oy, out);
    }
}

fn paint(d: *Document, layer: @import("session.zig").Layer, width: u32, height: u32, ox: f32, oy: f32, out: []u8) void {
    const x0: i32 = @intFromFloat(@floor(layer.x - ox));
    const y0: i32 = @intFromFloat(@floor(layer.y - oy));
    const x1: i32 = @intFromFloat(@ceil(layer.x + layer.w - ox));
    const y1: i32 = @intFromFloat(@ceil(layer.y + layer.h - oy));
    var y = @max(y0, 0);
    while (y < y1 and y < height) : (y += 1) {
        var x = @max(x0, 0);
        while (x < x1 and x < width) : (x += 1) {
            if (layer.kind == .ellipse) {
                const cx = layer.x + layer.w * 0.5 - ox;
                const cy = layer.y + layer.h * 0.5 - oy;
                const nx = (@as(f32, @floatFromInt(x)) + 0.5 - cx) / @max(layer.w * 0.5, 0.5);
                const ny = (@as(f32, @floatFromInt(y)) + 0.5 - cy) / @max(layer.h * 0.5, 0.5);
                if (nx * nx + ny * ny > 1) continue;
            }
            if (layer.mask != 0) {
                const mask = d.layer(layer.mask) catch continue;
                const mx = @as(f32, @floatFromInt(x)) + ox;
                const my = @as(f32, @floatFromInt(y)) + oy;
                if (mx < mask.x or my < mask.y or mx > mask.x + mask.w or my > mask.y + mask.h) continue;
            }
            var rgba = layer.fill;
            if (layer.gradient) {
                const t = if (layer.w <= 0) 0 else (@as(f32, @floatFromInt(x)) - @as(f32, @floatFromInt(x0))) / layer.w;
                rgba[0] = lerp(layer.fill[0], layer.fill2[0], t);
                rgba[1] = lerp(layer.fill[1], layer.fill2[1], t);
                rgba[2] = lerp(layer.fill[2], layer.fill2[2], t);
            }
            if (layer.glass > 0) {
                rgba[0] = lerp(rgba[0], 220, layer.glass);
                rgba[1] = lerp(rgba[1], 230, layer.glass);
                rgba[2] = lerp(rgba[2], 240, layer.glass);
            }
            const i = (@as(usize, @intCast(y)) * width + @as(usize, @intCast(x))) * 4;
            const a = layer.opacity;
            out[i] = mix(out[i], rgba[0], a);
            out[i + 1] = mix(out[i + 1], rgba[1], a);
            out[i + 2] = mix(out[i + 2], rgba[2], a);
            out[i + 3] = 255;
        }
    }
}

fn lerp(a: u8, b: u8, t: f32) u8 {
    return @intFromFloat(std.math.clamp(@as(f32, @floatFromInt(a)) + (@as(f32, @floatFromInt(b)) - @as(f32, @floatFromInt(a))) * t, 0, 255));
}

fn mix(dst: u8, src: u8, a: f32) u8 {
    return @intFromFloat(std.math.clamp(@as(f32, @floatFromInt(dst)) * (1 - a) + @as(f32, @floatFromInt(src)) * a, 0, 255));
}
