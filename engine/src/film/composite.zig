//! CPU composite of one FilmFool frame. This is the picture reference.
const std = @import("std");
const Project = @import("session.zig").Project;
const Error = @import("session.zig").Error;

pub fn frame(p: *Project, at: u32, out: []u8) Error!void {
    const seq = p.sequence orelse return error.NoSequence;
    if (out.len < seq.width * seq.height * 4) return error.InvalidParams;
    @memset(out[0 .. seq.width * seq.height * 4], 0);
    for (seq.tracks.items) |tr| {
        if (tr.kind != .video or tr.mute) continue;
        for (seq.clips.items) |c| {
            if (c.track != tr.id) continue;
            if (at < c.start or at >= c.start + c.length) continue;
            const src = p.bin(c.source) orelse continue;
            paint(seq.width, seq.height, src.*, c, out);
        }
    }
}

fn paint(dw: u32, dh: u32, src: @import("session.zig").Bin, clip: @import("session.zig").Clip, out: []u8) void {
    const opacity = std.math.clamp(clip.motion.opacity, 0, 1);
    var y: u32 = 0;
    while (y < dh) : (y += 1) {
        var x: u32 = 0;
        while (x < dw) : (x += 1) {
            const sx = if (src.width == 0) 0 else x * src.width / dw;
            const sy = if (src.height == 0) 0 else y * src.height / dh;
            var rgba = sample(src, sx, sy);
            if (!clip.grade.bypass and !identity(clip.grade)) grade(&rgba, clip.grade);
            const i = (y * dw + x) * 4;
            const a = (@as(f32, @floatFromInt(rgba[3])) / 255) * opacity;
            out[i] = mix(out[i], rgba[0], a);
            out[i + 1] = mix(out[i + 1], rgba[1], a);
            out[i + 2] = mix(out[i + 2], rgba[2], a);
            out[i + 3] = 255;
        }
    }
}

fn sample(src: @import("session.zig").Bin, x: u32, y: u32) [4]u8 {
    if (src.pixels.len >= 4 and src.width > 0 and src.height > 0) {
        const i = (@min(y, src.height - 1) * src.width + @min(x, src.width - 1)) * 4;
        if (i + 3 < src.pixels.len) return .{ src.pixels[i], src.pixels[i + 1], src.pixels[i + 2], src.pixels[i + 3] };
    }
    const tone: u8 = if (src.kind == .video) 80 else 40;
    return .{ tone, tone, tone + 20, 255 };
}

fn identity(g: @import("session.zig").Grade) bool {
    return g.exposure == 0 and g.contrast == 0 and g.saturation == 1 and g.temperature == 0 and g.tint == 0;
}

fn grade(rgba: *[4]u8, g: @import("session.zig").Grade) void {
    var r = @as(f32, @floatFromInt(rgba[0])) / 255;
    var gc = @as(f32, @floatFromInt(rgba[1])) / 255;
    var b = @as(f32, @floatFromInt(rgba[2])) / 255;
    const exp = std.math.pow(f32, 2, g.exposure);
    r *= exp;
    gc *= exp;
    b *= exp;
    r = (r - 0.5) * (1 + g.contrast) + 0.5;
    gc = (gc - 0.5) * (1 + g.contrast) + 0.5;
    b = (b - 0.5) * (1 + g.contrast) + 0.5;
    const l = 0.2126 * r + 0.7152 * gc + 0.0722 * b;
    r = l + (r - l) * g.saturation;
    gc = l + (gc - l) * g.saturation;
    b = l + (b - l) * g.saturation;
    r += g.temperature * 0.05;
    b -= g.temperature * 0.05;
    gc += g.tint * 0.05;
    rgba[0] = toByte(r);
    rgba[1] = toByte(gc);
    rgba[2] = toByte(b);
}

fn mix(dst: u8, src: u8, a: f32) u8 {
    const d = @as(f32, @floatFromInt(dst)) / 255;
    const s = @as(f32, @floatFromInt(src)) / 255;
    return toByte(d * (1 - a) + s * a);
}

fn toByte(v: f32) u8 {
    return @intFromFloat(std.math.clamp(v, 0, 1) * 255);
}
