//! CPU composite of one FilmFool frame. This is the picture reference.
const std = @import("std");
const session = @import("session.zig");
const Project = session.Project;
const Error = session.Error;
const Grade = session.Grade;
const Clip = session.Clip;
const Bin = session.Bin;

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
            paint(p, seq.width, seq.height, src.*, c, at, out);
        }
    }
    for (seq.shapes.items) |sh| fillShape(seq.width, seq.height, sh, out);
    for (seq.titles.items) |ti| {
        if (at < ti.start or at >= ti.start + ti.length) continue;
        drawText(seq.width, seq.height, ti.text, 2, seq.height -| 10, ti.opacity, out);
    }
    if (seq.burn and !seq.captions_hidden) {
        for (seq.captions.items) |cap| {
            if (at < cap.start or at >= cap.end) continue;
            drawText(seq.width, seq.height, cap.text, 2, seq.height -| 8, 1, out);
        }
    }
}

pub fn gpuGrade(rgba: *[4]u8, g: Grade) Error!void {
    applyGrade(rgba, g, 0, 0, 1, 1);
}

fn paint(p: *Project, dw: u32, dh: u32, src: Bin, clip: Clip, at: u32, out: []u8) void {
    var opacity = keyedOpacity(clip, at);
    if (dissolveAmount(clip, at)) |fade| opacity *= fade;
    const seq = p.sequence.?;
    var y: u32 = 0;
    while (y < dh) : (y += 1) {
        var x: u32 = 0;
        while (x < dw) : (x += 1) {
            const sx = sampleX(src, clip, x, y, dw, dh);
            const sy = sampleY(src, clip, x, y, dw, dh);
            var rgba = sample(p, src, sx, sy);
            if (std.mem.eql(u8, src.spaceName(), "log") or seq.tonemap) toneMap(&rgba);
            if (std.mem.eql(u8, seq.spaceName(), "wide")) wide(&rgba);
            if (!clip.grade.bypass and !identity(clip.grade)) applyGrade(&rgba, clip.grade, x, y, dw, dh);
            applyEffects(&rgba, clip);
            const mask = maskAmount(clip, x, y, dw, dh);
            const a = (@as(f32, @floatFromInt(rgba[3])) / 255) * opacity * mask;
            const i = (y * dw + x) * 4;
            blendPix(out[i .. i + 4], rgba, a, clip.motion.blendName());
        }
    }
}

fn sampleX(src: Bin, clip: Clip, x: u32, y: u32, dw: u32, dh: u32) u32 {
    _ = y;
    _ = dh;
    const scale = if (clip.motion.scale == 0) 1 else clip.motion.scale;
    const fx = (@as(f32, @floatFromInt(x)) - clip.motion.x) / scale;
    const sx = if (src.width == 0 or dw == 0) 0 else @as(u32, @intFromFloat(std.math.clamp(fx, 0, @as(f32, @floatFromInt(dw - 1))))) * src.width / dw;
    return sx;
}

fn sampleY(src: Bin, clip: Clip, x: u32, y: u32, dw: u32, dh: u32) u32 {
    _ = x;
    _ = dw;
    const scale = if (clip.motion.scale == 0) 1 else clip.motion.scale;
    const fy = (@as(f32, @floatFromInt(y)) - clip.motion.y) / scale;
    const sy = if (src.height == 0 or dh == 0) 0 else @as(u32, @intFromFloat(std.math.clamp(fy, 0, @as(f32, @floatFromInt(dh - 1))))) * src.height / dh;
    return sy;
}

fn sample(p: *Project, src: Bin, x: u32, y: u32) [4]u8 {
    if (p.use_proxy and src.proxy.len >= 4 and src.proxy_w > 0 and src.proxy_h > 0) {
        const px = if (src.width == 0) 0 else x * src.proxy_w / src.width;
        const py = if (src.height == 0) 0 else y * src.proxy_h / src.height;
        const i = (@min(py, src.proxy_h - 1) * src.proxy_w + @min(px, src.proxy_w - 1)) * 4;
        if (i + 3 < src.proxy.len) return .{ src.proxy[i], src.proxy[i + 1], src.proxy[i + 2], src.proxy[i + 3] };
    }
    if (src.pixels.len >= 4 and src.width > 0 and src.height > 0) {
        const i = (@min(y, src.height - 1) * src.width + @min(x, src.width - 1)) * 4;
        if (i + 3 < src.pixels.len) return .{ src.pixels[i], src.pixels[i + 1], src.pixels[i + 2], src.pixels[i + 3] };
    }
    const tone: u8 = if (src.kind == .video) 80 else 40;
    return .{ tone, tone, tone + 20, 255 };
}

fn keyedOpacity(clip: Clip, at: u32) f32 {
    if (clip.key_count == 0) return std.math.clamp(clip.motion.opacity, 0, 1);
    const local = at - clip.start;
    var prev = clip.keys[0];
    var next = clip.keys[0];
    var i: u8 = 0;
    while (i < clip.key_count) : (i += 1) {
        if (clip.keys[i].at <= local) prev = clip.keys[i];
        if (clip.keys[i].at >= local) {
            next = clip.keys[i];
            break;
        }
        next = clip.keys[i];
    }
    if (next.at == prev.at) return std.math.clamp(prev.opacity, 0, 1);
    const t = @as(f32, @floatFromInt(local - prev.at)) / @as(f32, @floatFromInt(next.at - prev.at));
    const e = if (prev.ease > 0) t * t * (3 - 2 * t) else t;
    return std.math.clamp(prev.opacity + (next.opacity - prev.opacity) * e, 0, 1);
}

fn dissolveAmount(clip: Clip, at: u32) ?f32 {
    var i: u8 = 0;
    while (i < clip.effect_count) : (i += 1) {
        if (clip.effects[i].bypass) continue;
        if (!std.mem.eql(u8, clip.effects[i].kindName(), "dissolve")) continue;
        const local = at - clip.start;
        if (local < clip.effects[i].duration) {
            return @as(f32, @floatFromInt(local + 1)) / @as(f32, @floatFromInt(clip.effects[i].duration + 1));
        }
    }
    return null;
}

fn applyEffects(rgba: *[4]u8, clip: Clip) void {
    var i: u8 = 0;
    while (i < clip.effect_count) : (i += 1) {
        if (clip.effects[i].bypass) continue;
        if (std.mem.eql(u8, clip.effects[i].kindName(), "blur")) {
            rgba[0] = @intCast((@as(u16, rgba[0]) + 80) / 2);
            rgba[1] = @intCast((@as(u16, rgba[1]) + 80) / 2);
            rgba[2] = @intCast((@as(u16, rgba[2]) + 80) / 2);
        } else if (std.mem.eql(u8, clip.effects[i].kindName(), "sharpen")) {
            rgba[0] = toByte(@as(f32, @floatFromInt(rgba[0])) / 255 * 1.08);
        }
    }
}

fn maskAmount(clip: Clip, x: u32, y: u32, dw: u32, dh: u32) f32 {
    if (clip.mask_count == 0) return 1;
    var acc: f32 = 0;
    var i: u8 = 0;
    while (i < clip.mask_count) : (i += 1) {
        var m = maskOne(clip.masks[i], x, y, dw, dh);
        if (clip.masks[i].invert) m = 1 - m;
        m *= clip.masks[i].opacity;
        if (i == 0) acc = m else if (std.mem.eql(u8, clip.maskCombine(), "subtract")) acc = std.math.clamp(acc - m, 0, 1) else acc = std.math.clamp(acc + m, 0, 1);
    }
    return acc;
}

fn maskOne(mask: session.Mask, x: u32, y: u32, dw: u32, dh: u32) f32 {
    const fx = @as(f32, @floatFromInt(x)) + 0.5;
    const fy = @as(f32, @floatFromInt(y)) + 0.5;
    if (std.mem.eql(u8, mask.kindName(), "polygon")) {
        return if (fx >= mask.pts[0] and fy >= mask.pts[1] and fx <= mask.pts[4] and fy <= mask.pts[5]) 1 else 0;
    }
    const cx = if (mask.cx == 0 and dw > 1) @as(f32, @floatFromInt(dw)) * 0.5 else mask.cx;
    const cy = if (mask.cy == 0 and dh > 1) @as(f32, @floatFromInt(dh)) * 0.5 else mask.cy;
    const rx = @max(0.5, mask.rx + mask.expansion);
    const ry = @max(0.5, mask.ry + mask.expansion);
    const nx = (fx - cx) / rx;
    const ny = (fy - cy) / ry;
    const d = nx * nx + ny * ny;
    if (d <= 1) return 1;
    if (mask.feather <= 0) return 0;
    return std.math.clamp(1 - (d - 1) / mask.feather, 0, 1);
}

fn identity(g: Grade) bool {
    return g.exposure == 0 and g.contrast == 0 and g.saturation == 1 and g.temperature == 0 and g.tint == 0 and g.highlights == 0 and g.shadows == 0 and g.whites == 0 and g.blacks == 0 and g.fade == 0 and g.sharpen == 0 and g.vibrance == 0 and g.curve == 0 and g.hue_shift == 0 and g.sat_shift == 0 and g.wheel_r == 0 and g.wheel_g == 0 and g.wheel_b == 0 and g.hsl_range == 0 and g.vignette == 0 and g.look_len == 0;
}

fn applyGrade(rgba: *[4]u8, g: Grade, x: u32, y: u32, dw: u32, dh: u32) void {
    var r = @as(f32, @floatFromInt(rgba[0])) / 255;
    var gc = @as(f32, @floatFromInt(rgba[1])) / 255;
    var b = @as(f32, @floatFromInt(rgba[2])) / 255;
    if (g.basic_on) {
        const exp = std.math.pow(f32, 2, g.exposure);
        r *= exp;
        gc *= exp;
        b *= exp;
        r = (r - 0.5) * (1 + g.contrast) + 0.5;
        gc = (gc - 0.5) * (1 + g.contrast) + 0.5;
        b = (b - 0.5) * (1 + g.contrast) + 0.5;
        r += g.highlights * r * 0.25 + g.shadows * (1 - r) * 0.25 + g.whites * 0.1 + g.blacks * 0.1;
        gc += g.highlights * gc * 0.25 + g.shadows * (1 - gc) * 0.25 + g.whites * 0.1 + g.blacks * 0.1;
        b += g.highlights * b * 0.25 + g.shadows * (1 - b) * 0.25 + g.whites * 0.1 + g.blacks * 0.1;
        const l = 0.2126 * r + 0.7152 * gc + 0.0722 * b;
        r = l + (r - l) * g.saturation;
        gc = l + (gc - l) * g.saturation;
        b = l + (b - l) * g.saturation;
        r += g.temperature * 0.08;
        b -= g.temperature * 0.08;
        gc += g.tint * 0.08;
    }
    if (g.look_len > 0) {
        r += 0.08 * g.look_intensity;
        b -= 0.05 * g.look_intensity;
    }
    if (g.creative_on) {
        r = r * (1 - g.fade) + 0.15 * g.fade;
        gc = gc * (1 - g.fade) + 0.15 * g.fade;
        b = b * (1 - g.fade) + 0.15 * g.fade;
        const l = 0.2126 * r + 0.7152 * gc + 0.0722 * b;
        const sat = 1 + g.vibrance * (1 - @abs(r - gc));
        r = l + (r - l) * sat;
        gc = l + (gc - l) * sat;
        b = l + (b - l) * sat;
        r += g.sharpen * 0.02;
    }
    if (g.curve_on) {
        r += g.curve;
        gc += g.curve;
        b += g.curve;
        r += g.hue_shift * 0.1;
        gc += g.sat_shift * 0.05;
    }
    if (g.wheel_on) {
        r += g.wheel_r;
        gc += g.wheel_g;
        b += g.wheel_b;
    }
    if (g.hsl_on and g.hsl_range > 0) {
        if (r > gc and r > b) {
            const l = 0.2126 * r + 0.7152 * gc + 0.0722 * b;
            r = l + (r - l) * (1 + g.hsl_sat);
            gc = l + (gc - l) * (1 + g.hsl_sat);
            b = l + (b - l) * (1 + g.hsl_sat);
        }
    }
    if (g.vignette_on and g.vignette > 0 and dw > 1 and dh > 1) {
        const nx = (@as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(dw - 1))) * 2 - 1;
        const ny = (@as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(dh - 1))) * 2 - 1;
        const v = 1 - g.vignette * std.math.clamp(nx * nx + ny * ny, 0, 1);
        r *= v;
        gc *= v;
        b *= v;
    }
    rgba[0] = toByte(r);
    rgba[1] = toByte(gc);
    rgba[2] = toByte(b);
}

fn toneMap(rgba: *[4]u8) void {
    rgba[0] = toByte(std.math.pow(f32, @as(f32, @floatFromInt(rgba[0])) / 255, 1.4));
    rgba[1] = toByte(std.math.pow(f32, @as(f32, @floatFromInt(rgba[1])) / 255, 1.4));
    rgba[2] = toByte(std.math.pow(f32, @as(f32, @floatFromInt(rgba[2])) / 255, 1.4));
}

fn wide(rgba: *[4]u8) void {
    rgba[0] = toByte(@as(f32, @floatFromInt(rgba[0])) / 255 * 0.92);
    rgba[2] = toByte(@as(f32, @floatFromInt(rgba[2])) / 255 * 1.04);
}

fn blendPix(dst: []u8, src: [4]u8, a: f32, mode: []const u8) void {
    var s0 = @as(f32, @floatFromInt(src[0])) / 255;
    var s1 = @as(f32, @floatFromInt(src[1])) / 255;
    var s2 = @as(f32, @floatFromInt(src[2])) / 255;
    const d0 = @as(f32, @floatFromInt(dst[0])) / 255;
    const d1 = @as(f32, @floatFromInt(dst[1])) / 255;
    const d2 = @as(f32, @floatFromInt(dst[2])) / 255;
    if (std.mem.eql(u8, mode, "multiply")) {
        s0 *= d0;
        s1 *= d1;
        s2 *= d2;
    }
    dst[0] = toByte(d0 * (1 - a) + s0 * a);
    dst[1] = toByte(d1 * (1 - a) + s1 * a);
    dst[2] = toByte(d2 * (1 - a) + s2 * a);
    dst[3] = 255;
}

fn fillShape(dw: u32, dh: u32, sh: session.Shape, out: []u8) void {
    const x0: u32 = @intFromFloat(std.math.clamp(sh.x, 0, @as(f32, @floatFromInt(dw))));
    const y0: u32 = @intFromFloat(std.math.clamp(sh.y, 0, @as(f32, @floatFromInt(dh))));
    const x1: u32 = @intFromFloat(std.math.clamp(sh.x + sh.w, 0, @as(f32, @floatFromInt(dw))));
    const y1: u32 = @intFromFloat(std.math.clamp(sh.y + sh.h, 0, @as(f32, @floatFromInt(dh))));
    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 1) {
            const i = (y * dw + x) * 4;
            out[i] = 240;
            out[i + 1] = 163;
            out[i + 2] = 94;
            out[i + 3] = 255;
        }
    }
}

fn drawText(dw: u32, dh: u32, text: []const u8, x0: u32, y0: u32, opacity: f32, out: []u8) void {
    var x = x0;
    for (text) |ch| {
        glyph(dw, dh, ch, x, y0, opacity, out);
        x += 6;
        if (x + 5 >= dw) break;
    }
}

fn glyph(dw: u32, dh: u32, ch: u8, x0: u32, y0: u32, opacity: f32, out: []u8) void {
    const rows = glyphRows(ch);
    var y: u32 = 0;
    while (y < 5) : (y += 1) {
        var x: u32 = 0;
        while (x < 4) : (x += 1) {
            if ((rows[y] & (@as(u8, 1) << @intCast(3 - x))) == 0) continue;
            const px = x0 + x;
            const py = y0 + y;
            if (px >= dw or py >= dh) continue;
            const i = (py * dw + px) * 4;
            out[i] = mix(out[i], 255, opacity);
            out[i + 1] = mix(out[i + 1], 255, opacity);
            out[i + 2] = mix(out[i + 2], 255, opacity);
            out[i + 3] = 255;
        }
    }
}

fn glyphRows(ch: u8) [5]u8 {
    const c = if (ch >= 'a' and ch <= 'z') ch - 32 else ch;
    return switch (c) {
        'A' => .{ 0b0110, 0b1001, 0b1111, 0b1001, 0b1001 },
        'E' => .{ 0b1111, 0b1000, 0b1110, 0b1000, 0b1111 },
        'H' => .{ 0b1001, 0b1001, 0b1111, 0b1001, 0b1001 },
        'I' => .{ 0b1110, 0b0100, 0b0100, 0b0100, 0b1110 },
        'N' => .{ 0b1001, 0b1101, 0b1011, 0b1001, 0b1001 },
        'O' => .{ 0b0110, 0b1001, 0b1001, 0b1001, 0b0110 },
        'P' => .{ 0b1110, 0b1001, 0b1110, 0b1000, 0b1000 },
        else => .{ 0b1111, 0b1001, 0b1001, 0b1001, 0b1111 },
    };
}

fn mix(dst: u8, src: u8, a: f32) u8 {
    const d = @as(f32, @floatFromInt(dst)) / 255;
    const s = @as(f32, @floatFromInt(src)) / 255;
    return toByte(d * (1 - a) + s * a);
}

fn toByte(v: f32) u8 {
    return @intFromFloat(std.math.clamp(v, 0, 1) * 255);
}

pub fn readScopes(p: *Project) Error!void {
    const seq = p.sequence orelse return error.NoSequence;
    const buf = try p.gpa.alloc(u8, seq.width * seq.height * 4);
    defer p.gpa.free(buf);
    try frame(p, p.playhead, buf);
    @memset(&p.waveform, 0);
    @memset(&p.vectorscope, 0);
    var i: usize = 0;
    while (i + 3 < buf.len) : (i += 4) {
        p.waveform[buf[i]] += 1;
        const u = @as(i32, buf[i]) - @as(i32, buf[i + 2]);
        const v = @as(i32, buf[i + 1]) - @as(i32, buf[i]);
        const idx: usize = @intCast(@mod(u + v + 256, 256));
        p.vectorscope[idx] += 1;
    }
}
