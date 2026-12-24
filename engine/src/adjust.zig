//! Adjustment settings and how they change a color.
const std = @import("std");
const Rgb = @import("blend.zig").Rgb;

pub const Point = struct { x: f32, y: f32 };

pub const Levels = struct { in_black: f32 = 0, in_white: f32 = 255, gamma: f32 = 1, out_black: f32 = 0, out_white: f32 = 255 };
/// Up to 16 points in 0..255, in increasing x order.
pub const Curves = struct {
    points: [16]Point = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 255, .y = 255 } } ++ [_]Point{.{ .x = 0, .y = 0 }} ** 14,
    len: u8 = 2,
};
/// Hue in degrees; saturation and lightness in -100..100.
pub const HueSat = struct { hue: f32 = 0, saturation: f32 = 0, lightness: f32 = 0 };
/// Both in -100..100.
pub const BrightnessContrast = struct { brightness: f32 = 0, contrast: f32 = 0 };

pub const Kind = enum { levels, curves, hue_saturation, brightness_contrast };
pub const Adjustment = union(Kind) {
    levels: Levels,
    curves: Curves,
    hue_saturation: HueSat,
    brightness_contrast: BrightnessContrast,

    pub fn valid(a: Adjustment) bool {
        const in = struct {
            fn f(v: f32, lo: f32, hi: f32) bool {
                return v >= lo and v <= hi; // false for NaN
            }
        }.f;
        switch (a) {
            .levels => |l| return in(l.in_black, 0, 254) and in(l.in_white, l.in_black + 1, 255) and
                in(l.gamma, 0.1, 10) and in(l.out_black, 0, 255) and in(l.out_white, 0, 255),
            .curves => |c| {
                if (c.len < 2 or c.len > c.points.len) return false;
                for (c.points[0..c.len], 0..) |p, i| {
                    if (!in(p.x, 0, 255) or !in(p.y, 0, 255)) return false;
                    if (i > 0 and p.x < c.points[i - 1].x + 1) return false;
                }
                return true;
            },
            .hue_saturation => |h| return in(h.hue, -180, 180) and in(h.saturation, -100, 100) and in(h.lightness, -100, 100),
            .brightness_contrast => |b| return in(b.brightness, -100, 100) and in(b.contrast, -100, 100),
        }
    }

    /// The tone table. Hue and saturation does not use one, so it gets the identity.
    pub fn table(a: Adjustment) [256]u8 {
        var out: [256]u8 = undefined;
        for (&out, 0..) |*o, i| {
            const x: f32 = @floatFromInt(i);
            const y = switch (a) {
                .levels => |l| blk: {
                    const t = std.math.clamp((x - l.in_black) / (l.in_white - l.in_black), 0, 1);
                    break :blk l.out_black + std.math.pow(f32, t, 1 / l.gamma) * (l.out_white - l.out_black);
                },
                .curves => |c| curve(c.points[0..c.len], x),
                .brightness_contrast => |b| blk: {
                    // Contrast is a slope around mid-gray, from 0 to 4.
                    const slope = if (b.contrast < 0) 1 + b.contrast / 100 else 1 + 3 * b.contrast / 100;
                    break :blk (x + b.brightness * 1.275 - 127.5) * slope + 127.5;
                },
                .hue_saturation => x,
            };
            o.* = @intFromFloat(@round(std.math.clamp(y, 0, 255)));
        }
        return out;
    }

    pub fn apply(a: Adjustment, lut: *const [256]u8, c: Rgb) Rgb {
        switch (a) {
            .hue_saturation => |h| return hueSat(h, c),
            else => {
                var r: Rgb = undefined;
                for (&r, c) |*o, v| {
                    const f = std.math.clamp(v, 0, 1) * 255;
                    const i: usize = @intFromFloat(f);
                    const lo: f32 = @floatFromInt(lut[i]);
                    const hi: f32 = @floatFromInt(lut[@min(i + 1, 255)]);
                    o.* = (lo + (hi - lo) * (f - @floor(f))) / 255;
                }
                return r;
            },
        }
    }
};

/// Monotone cubic interpolation (Fritsch-Carlson), which never overshoots its points.
fn curve(p: []const Point, x: f32) f32 {
    if (x <= p[0].x) return p[0].y;
    if (x >= p[p.len - 1].x) return p[p.len - 1].y;
    var i: usize = 0;
    while (x > p[i + 1].x) i += 1;
    const slope = struct {
        fn f(q: []const Point, k: usize) f32 {
            return (q[k + 1].y - q[k].y) / (q[k + 1].x - q[k].x);
        }
        fn tangent(q: []const Point, k: usize) f32 {
            if (k == 0) return f(q, 0);
            if (k == q.len - 1) return f(q, k - 1);
            const a = f(q, k - 1);
            const b = f(q, k);
            return if (a * b <= 0) 0 else 2 * a * b / (a + b);
        }
    };
    const h = p[i + 1].x - p[i].x;
    const t = (x - p[i].x) / h;
    const t2 = t * t;
    const t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * p[i].y + (t3 - 2 * t2 + t) * h * slope.tangent(p, i) +
        (3 * t2 - 2 * t3) * p[i + 1].y + (t3 - t2) * h * slope.tangent(p, i + 1);
}

fn hueSat(a: HueSat, c: Rgb) Rgb {
    const mx = @max(c[0], c[1], c[2]);
    const mn = @min(c[0], c[1], c[2]);
    const d = mx - mn;
    var l = (mx + mn) / 2;
    var s: f32 = 0;
    var h: f32 = 0;
    if (d > 1e-6) {
        s = d / @max(1e-6, 1 - @abs(2 * l - 1));
        if (mx == c[0]) {
            h = (c[1] - c[2]) / d;
        } else if (mx == c[1]) {
            h = (c[2] - c[0]) / d + 2;
        } else h = (c[0] - c[1]) / d + 4;
    }
    h += a.hue / 60;
    h -= 6 * @floor(h / 6);
    s = std.math.clamp(s * (1 + a.saturation / 100), 0, 1);
    const k = a.lightness / 100;
    l = if (k < 0) l * (1 + k) else l + (1 - l) * k;
    const chroma = (1 - @abs(2 * l - 1)) * s;
    var r: Rgb = undefined;
    for (&r, [3]f32{ 0, 4, 2 }) |*o, shift| {
        // Distance around the hue circle gives each channel's share of the chroma.
        const m = h + shift - 6 * @floor((h + shift) / 6);
        o.* = l + chroma * (std.math.clamp(@abs(m - 3) - 1, 0, 1) - 0.5);
    }
    return r;
}
