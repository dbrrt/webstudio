//! Adjustment settings and how they change a color.
const std = @import("std");
const bl = @import("blend.zig");
const Rgb = bl.Rgb;
const lookup = @import("lookup.zig");

pub const Point = struct { x: f32, y: f32 };

pub const Tones = struct {
    in_black: f32 = 0,
    in_white: f32 = 255,
    gamma: f32 = 1,
    out_black: f32 = 0,
    out_white: f32 = 255,

    fn valid(l: Tones) bool {
        return in(l.in_black, 0, 254) and in(l.in_white, l.in_black + 1, 255) and in(l.gamma, 0.1, 10) and in(l.out_black, 0, 255) and in(l.out_white, 0, 255);
    }

    fn at(l: Tones, x: f32) f32 {
        const t = std.math.clamp((x - l.in_black) / (l.in_white - l.in_black), 0, 1);
        return l.out_black + std.math.pow(f32, t, 1 / l.gamma) * (l.out_white - l.out_black);
    }
};
pub const Levels = struct {
    in_black: f32 = 0,
    in_white: f32 = 255,
    gamma: f32 = 1,
    out_black: f32 = 0,
    out_white: f32 = 255,
    /// For red, green and blue alone. These come first.
    channels: [3]Tones = @splat(.{}),

    fn all(l: Levels) Tones {
        return .{ .in_black = l.in_black, .in_white = l.in_white, .gamma = l.gamma, .out_black = l.out_black, .out_white = l.out_white };
    }
};
/// Up to 16 points in 0..255, in increasing x order.
pub const Curve = struct {
    points: [16]Point = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 255, .y = 255 } } ++ [_]Point{.{ .x = 0, .y = 0 }} ** 14,
    len: u8 = 2,

    /// Returns null when there are too many points.
    pub fn of(points: []const Point) ?Curve {
        var c: Curve = .{};
        if (points.len > c.points.len) return null;
        @memcpy(c.points[0..points.len], points);
        c.len = @intCast(points.len);
        return c;
    }

    fn valid(c: *const Curve) bool {
        if (c.len < 2 or c.len > c.points.len) return false;
        for (c.points[0..c.len], 0..) |p, i| {
            if (!in(p.x, 0, 255) or !in(p.y, 0, 255)) return false;
            if (i > 0 and p.x < c.points[i - 1].x + 1) return false;
        }
        return true;
    }
};
pub const Curves = struct {
    all: Curve = .{},
    /// For red, green and blue alone. These come first.
    channels: [3]Curve = @splat(.{}),
};
/// Hue in degrees; saturation and lightness in -100..100.
pub const HueSat = struct {
    hue: f32 = 0,
    saturation: f32 = 0,
    lightness: f32 = 0,
    /// Limits the change to hues around `center`, in degrees. Beyond `width` it fades out over `soft` on both
    /// sides. The full circle includes grays, which have no hue.
    center: f32 = 0,
    width: f32 = 360,
    soft: f32 = 30,

    /// How much of the change applies to a hue in sixths of the circle.
    fn weight(a: HueSat, h: f32, gray: bool) f32 {
        if (a.width >= 360) return 1;
        if (gray) return 0;
        const turn = h - a.center / 60 + 3;
        const away = @abs(turn - 6 * @floor(turn / 6) - 3) * 60 - a.width / 2;
        return if (away <= 0) 1 else if (away >= a.soft) 0 else 1 - away / a.soft;
    }
};
/// Both in -100..100.
pub const BrightnessContrast = struct { brightness: f32 = 0, contrast: f32 = 0 };

pub const Invert = struct {};
/// Lightness from `level` up becomes white, and the rest black.
pub const Threshold = struct { level: f32 = 128 };
pub const Posterize = struct { levels: f32 = 4 };
/// `stops` and `offset` act on linear light.
pub const Exposure = struct { stops: f32 = 0, offset: f32 = 0, gamma: f32 = 1 };
/// Both in -100..100. Vibrance spares colors that are already strong.
pub const Vibrance = struct { vibrance: f32 = 0, saturation: f32 = 0 };
/// Both in -100..100: from blue to yellow light, and from green to magenta.
pub const Temperature = struct { warmth: f32 = 0, tint: f32 = 0 };
/// All in -100..100, for dark, middle and light tones.
pub const ColorBalance = struct {
    low_red: f32 = 0,
    low_green: f32 = 0,
    low_blue: f32 = 0,
    mid_red: f32 = 0,
    mid_green: f32 = 0,
    mid_blue: f32 = 0,
    high_red: f32 = 0,
    high_green: f32 = 0,
    high_blue: f32 = 0,
};
/// The share of each channel in the gray, in percent.
pub const BlackWhite = struct { red: f32 = 30, green: f32 = 59, blue: f32 = 11 };
/// What each channel becomes: shares of red, green and blue, and a constant, in percent.
pub const ChannelMixer = struct {
    red_red: f32 = 100,
    red_green: f32 = 0,
    red_blue: f32 = 0,
    green_red: f32 = 0,
    green_green: f32 = 100,
    green_blue: f32 = 0,
    blue_red: f32 = 0,
    blue_green: f32 = 0,
    blue_blue: f32 = 100,
    red_add: f32 = 0,
    green_add: f32 = 0,
    blue_add: f32 = 0,
};
/// A stored color in 0..255. Not bytes, because the JSON writer turns bytes into text where it can.
pub const Color = [3]u16;
pub fn validColor(c: Color) bool {
    return @max(c[0], c[1], c[2]) <= 255;
}
pub const Stop = struct { at: f32, color: Color };
/// Colors for black and for white, and for lightnesses in between, in increasing order.
pub const GradientMap = struct {
    from: Color = .{ 0, 0, 0 },
    to: Color = .{ 255, 255, 255 },
    stops: [14]Stop = @splat(.{ .at = 0, .color = .{ 0, 0, 0 } }),
    len: u8 = 0,

    fn valid(g: *const GradientMap) bool {
        if (!validColor(g.from) or !validColor(g.to) or g.len > g.stops.len) return false;
        var last: f32 = 0;
        for (g.stops[0..g.len]) |s| {
            if (!in(s.at, last + 1, 254) or !validColor(s.color)) return false;
            last = s.at;
        }
        return true;
    }

    fn color(g: *const GradientMap, x: f32) [3]f32 {
        var a: Stop = .{ .at = 0, .color = g.from };
        const b: Stop = for (g.stops[0..g.len]) |s| {
            if (s.at >= x) break s;
            a = s;
        } else .{ .at = 255, .color = g.to };
        var c: [3]f32 = undefined;
        for (&c, a.color, b.color) |*o, p, q| {
            const from: f32 = @floatFromInt(p);
            o.* = from + (@as(f32, @floatFromInt(q)) - from) * (x - a.at) / (b.at - a.at);
        }
        return c;
    }
};
/// Light through colored glass. `density` in percent; `keep` restores the lightness.
pub const PhotoFilter = struct { color: Color = .{ 236, 138, 0 }, density: f32 = 25, keep: bool = true };

fn in(v: f32, lo: f32, hi: f32) bool {
    return v >= lo and v <= hi; // false for NaN
}

/// Red, green and blue tables.
pub const Table = [3][256]u8;
/// The same without rounding, in 0..255.
pub const Fine = [3][256]f32;

pub const Kind = enum {
    levels,
    curves,
    hue_saturation,
    brightness_contrast,
    invert,
    threshold,
    posterize,
    exposure,
    vibrance,
    color_balance,
    black_white,
    gradient_map,
    channel_mixer,
    temperature,
    photo_filter,
    lookup,
};
pub const Adjustment = union(Kind) {
    levels: Levels,
    curves: Curves,
    hue_saturation: HueSat,
    brightness_contrast: BrightnessContrast,
    invert: Invert,
    threshold: Threshold,
    posterize: Posterize,
    exposure: Exposure,
    vibrance: Vibrance,
    color_balance: ColorBalance,
    black_white: BlackWhite,
    gradient_map: GradientMap,
    channel_mixer: ChannelMixer,
    temperature: Temperature,
    photo_filter: PhotoFilter,
    lookup: lookup.Lookup,

    pub fn valid(a: Adjustment) bool {
        switch (a) {
            .levels => |l| return l.all().valid() and l.channels[0].valid() and l.channels[1].valid() and l.channels[2].valid(),
            .curves => |c| return c.all.valid() and c.channels[0].valid() and c.channels[1].valid() and c.channels[2].valid(),
            .hue_saturation => |h| return in(h.hue, -180, 180) and in(h.saturation, -100, 100) and in(h.lightness, -100, 100) and
                in(h.center, -360, 360) and in(h.width, 0, 360) and in(h.soft, 0, 180),
            .brightness_contrast => |b| return in(b.brightness, -100, 100) and in(b.contrast, -100, 100),
            .invert => return true,
            .lookup => |v| return v.valid(),
            .gradient_map => |v| return v.valid(),
            .threshold => |v| return in(v.level, 1, 255),
            .posterize => |v| return in(v.levels, 2, 64) and @floor(v.levels) == v.levels,
            .exposure => |v| return in(v.stops, -10, 10) and in(v.offset, -0.5, 0.5) and in(v.gamma, 0.1, 10),
            .vibrance => |v| return in(v.vibrance, -100, 100) and in(v.saturation, -100, 100),
            .temperature => |v| return in(v.warmth, -100, 100) and in(v.tint, -100, 100),
            .photo_filter => |v| return validColor(v.color) and in(v.density, 0, 100),
            .color_balance => |v| {
                inline for (std.meta.fields(ColorBalance)) |f| if (!in(@field(v, f.name), -100, 100)) return false;
                return true;
            },
            .black_white => |v| return in(v.red, -200, 300) and in(v.green, -200, 300) and in(v.blue, -200, 300),
            .channel_mixer => |v| {
                inline for (std.meta.fields(ChannelMixer)) |f| if (!in(@field(v, f.name), -200, 200)) return false;
                return true;
            },
        }
    }

    /// The tone tables. Adjustments that work on whole colors get the identity.
    pub fn table(a: Adjustment) Table {
        var out: Table = undefined;
        for (&out, a.fine()) |*o, f| for (o, f) |*q, v| {
            q.* = @intFromFloat(@round(v));
        };
        return out;
    }

    pub fn fine(a: Adjustment) Fine {
        var out: Fine = undefined;
        for (0..256) |i| {
            const x: f32 = @floatFromInt(i);
            const y: [3]f32 = switch (a) {
                .levels => |l| blk: {
                    var c: [3]f32 = undefined;
                    for (&c, l.channels) |*o, one| o.* = l.all().at(one.at(x));
                    break :blk c;
                },
                .curves => |c| blk: {
                    var o: [3]f32 = undefined;
                    for (&o, c.channels) |*v, one| v.* = curve(c.all.points[0..c.all.len], curve(one.points[0..one.len], x));
                    break :blk o;
                },
                .brightness_contrast => |b| blk: {
                    // Contrast is a slope around mid-gray, from 0 to 4.
                    const slope = if (b.contrast < 0) 1 + b.contrast / 100 else 1 + 3 * b.contrast / 100;
                    break :blk @splat((x + b.brightness * 1.275 - 127.5) * slope + 127.5);
                },
                .invert => @splat(255 - x),
                .threshold => |v| @splat(if (x >= v.level) 255 else 0),
                .posterize => |v| @splat(@floor(x * v.levels / 256) * 255 / (v.levels - 1)),
                .temperature => |v| blk: {
                    // Stops of light for each channel, then all by the same amount, so that gray keeps its brightness.
                    var gain: [3]f32 = .{ v.warmth + v.tint / 2, -v.tint / 2, -v.warmth + v.tint / 2 };
                    for (&gain) |*g| g.* = std.math.pow(f32, 2, g.* / 125);
                    const all = 0.2126 * gain[0] + 0.7152 * gain[1] + 0.0722 * gain[2];
                    var c: [3]f32 = undefined;
                    for (&c, gain) |*o, g| o.* = if (v.warmth == 0 and v.tint == 0) x else 255 * fromLinear(@min(1, toLinear(x / 255) * g / all));
                    break :blk c;
                },
                .exposure => |v| blk: {
                    const light = toLinear(x / 255) * std.math.pow(f32, 2, v.stops) + v.offset;
                    break :blk @splat(255 * fromLinear(std.math.pow(f32, std.math.clamp(light, 0, 1), 1 / v.gamma)));
                },
                .color_balance => |v| blk: {
                    const u = x / 255;
                    const low = (1 - u) * (1 - u);
                    const high = u * u;
                    const mid = 1 - low - high;
                    // At most a fifth of the range, so that the order of tones never changes.
                    break :blk .{
                        x + 0.51 * (low * v.low_red + mid * v.mid_red + high * v.high_red),
                        x + 0.51 * (low * v.low_green + mid * v.mid_green + high * v.high_green),
                        x + 0.51 * (low * v.low_blue + mid * v.mid_blue + high * v.high_blue),
                    };
                },
                .gradient_map => |v| v.color(x),
                .hue_saturation, .vibrance, .black_white, .channel_mixer, .photo_filter, .lookup => @splat(x),
            };
            for (&out, y) |*o, v| o[i] = std.math.clamp(v, 0, 255);
        }
        return out;
    }

    /// For everything but lookup tables, whose colors are not part of the settings; see `lookup.Cube.at`.
    pub fn apply(a: Adjustment, tables: *const Fine, c: Rgb) Rgb {
        // Tables with jumps are read at the nearest entry. Between entries, a jump would become a slope.
        const stepped = a == .threshold or a == .posterize;
        const gray: f32 = switch (a) {
            .hue_saturation => |h| return hueSat(h, c),
            .vibrance => |v| return vibrance(v, c),
            .lookup => unreachable,
            .photo_filter => |v| {
                const k = v.density;
                var m: [3][4]f32 = @splat(@splat(0));
                for (0..3) |i| m[i][i] = 100 - k + k * @as(f32, @floatFromInt(v.color[i])) / 255;
                const r = matrix(&m, c);
                return if (v.keep) bl.setLum(r, bl.lum(c)) else r;
            },
            .channel_mixer => |v| return matrix(&.{
                .{ v.red_red, v.red_green, v.red_blue, v.red_add },
                .{ v.green_red, v.green_green, v.green_blue, v.green_add },
                .{ v.blue_red, v.blue_green, v.blue_blue, v.blue_add },
            }, c),
            .threshold, .gradient_map => bl.lum(c),
            .black_white => |v| (c[0] * v.red + c[1] * v.green + c[2] * v.blue) / 100,
            else => return .{ look(&tables[0], c[0], stepped), look(&tables[1], c[1], stepped), look(&tables[2], c[2], stepped) },
        };
        return .{ look(&tables[0], gray, stepped), look(&tables[1], gray, stepped), look(&tables[2], gray, stepped) };
    }
};

fn look(lut: *const [256]f32, v: f32, stepped: bool) f32 {
    const f = std.math.clamp(v, 0, 1) * 255;
    if (stepped) return lut[@intFromFloat(@floor(f + 0.5))] / 255;
    const i: usize = @intFromFloat(f);
    const lo = lut[i];
    const hi = lut[@min(i + 1, 255)];
    return (lo + (hi - lo) * (f - @floor(f))) / 255;
}

/// The sRGB transfer function (IEC 61966-2-1).
fn toLinear(v: f32) f32 {
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}
fn fromLinear(v: f32) f32 {
    return if (v <= 0.0031308) v * 12.92 else 1.055 * std.math.pow(f32, v, 1.0 / 2.4) - 0.055;
}

/// Rows hold the shares of red, green and blue, and a constant, in percent.
fn matrix(m: *const [3][4]f32, c: Rgb) Rgb {
    var r: Rgb = undefined;
    for (&r, m) |*o, v| o.* = std.math.clamp((c[0] * v[0] + c[1] * v[1] + c[2] * v[2] + v[3]) / 100, 0, 1);
    return r;
}

fn vibrance(a: Vibrance, c: Rgb) Rgb {
    const strong = @max(c[0], c[1], c[2]) - @min(c[0], c[1], c[2]);
    const k = (1 + a.vibrance / 100 * (1 - strong)) * (1 + a.saturation / 100);
    const l = bl.lum(c);
    var r: Rgb = undefined;
    for (&r, c) |*o, v| o.* = std.math.clamp(l + (v - l) * k, 0, 1);
    return r;
}

/// Monotone cubic interpolation (Fritsch-Carlson), which never overshoots its points.
pub fn curve(p: []const Point, x: f32) f32 {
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
    const part = a.weight(h, d <= 1e-6);
    if (part == 0) return c;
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
    if (part < 1) for (&r, c) |*o, v| {
        o.* = v + (o.* - v) * part;
    };
    return r;
}
