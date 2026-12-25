//! Blend functions on straight color in 0..1, as defined by W3C Compositing and Blending Level 1.
//! `web/src/shaders.ts` mirrors this file; the numeric values are shared with it.
const std = @import("std");

pub const Mode = enum(u8) {
    normal,
    multiply,
    screen,
    overlay,
    darken,
    lighten,
    color_dodge,
    color_burn,
    hard_light,
    soft_light,
    difference,
    exclusion,
    hue,
    saturation,
    color,
    luminosity,
    // Added later. The order is also that of the shader.
    add,
    linear_burn,
    vivid_light,
    linear_light,
    pin_light,
    hard_mix,
    subtract,
    divide,
    darker_color,
    lighter_color,
};

pub const Rgb = [3]f32;

fn channel(mode: Mode, b: f32, s: f32) f32 {
    return switch (mode) {
        .normal => s,
        .multiply => b * s,
        .screen => b + s - b * s,
        .overlay => channel(.hard_light, s, b),
        .darken => @min(b, s),
        .lighten => @max(b, s),
        .color_dodge => if (b <= 0) 0 else if (s >= 1) 1 else @min(1, b / (1 - s)),
        .color_burn => if (b >= 1) 1 else if (s <= 0) 0 else 1 - @min(1, (1 - b) / s),
        .hard_light => if (s <= 0.5) b * 2 * s else b + (2 * s - 1) - b * (2 * s - 1),
        .soft_light => if (s <= 0.5)
            b - (1 - 2 * s) * b * (1 - b)
        else
            b + (2 * s - 1) * ((if (b <= 0.25) ((16 * b - 12) * b + 4) * b else @sqrt(b)) - b),
        .difference => @abs(b - s),
        .exclusion => b + s - 2 * b * s,
        .add => @min(1, b + s),
        .linear_burn => @max(0, b + s - 1),
        .vivid_light => if (s <= 0.5) channel(.color_burn, b, 2 * s) else channel(.color_dodge, b, 2 * s - 1),
        .linear_light => std.math.clamp(b + 2 * s - 1, 0, 1),
        .pin_light => if (s <= 0.5) @min(b, 2 * s) else @max(b, 2 * s - 1),
        .hard_mix => if (b + s >= 0.999) 1 else 0,
        .subtract => @max(0, b - s),
        .divide => if (b <= 0) 0 else if (s <= 0) 1 else @min(1, b / s),
        else => unreachable,
    };
}

pub fn lum(c: Rgb) f32 {
    return 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2];
}

fn sat(c: Rgb) f32 {
    return @max(c[0], c[1], c[2]) - @min(c[0], c[1], c[2]);
}

pub fn setLum(c: Rgb, l: f32) Rgb {
    const d = l - lum(c);
    var r: Rgb = .{ c[0] + d, c[1] + d, c[2] + d };
    const n = @min(r[0], r[1], r[2]);
    const x = @max(r[0], r[1], r[2]);
    if (n < 0) for (&r) |*v| {
        v.* = l + (v.* - l) * l / (l - n);
    };
    if (x > 1) for (&r) |*v| {
        v.* = l + (v.* - l) * (1 - l) / (x - l);
    };
    return r;
}

fn setSat(c: Rgb, s: f32) Rgb {
    const n = @min(c[0], c[1], c[2]);
    const d = sat(c);
    if (d <= 0) return .{ 0, 0, 0 };
    return .{ (c[0] - n) * s / d, (c[1] - n) * s / d, (c[2] - n) * s / d };
}

pub fn blend(mode: Mode, b: Rgb, s: Rgb) Rgb {
    return switch (mode) {
        .hue => setLum(setSat(s, sat(b)), lum(b)),
        .saturation => setLum(setSat(b, sat(s)), lum(b)),
        .color => setLum(s, lum(b)),
        .luminosity => setLum(b, lum(s)),
        .darker_color => if (lum(s) < lum(b)) s else b,
        .lighter_color => if (lum(s) > lum(b)) s else b,
        else => .{ channel(mode, b[0], s[0]), channel(mode, b[1], s[1]), channel(mode, b[2], s[2]) },
    };
}
