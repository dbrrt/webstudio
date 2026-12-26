//! What makes PSD layers editable: adjustments, fills, shapes, text and effects. Everything follows Adobe's
//! published format specification, or how the program behaves with files where that is silent.
const std = @import("std");
const Allocator = std.mem.Allocator;
const adjust = @import("adjust.zig");
const Adjustment = adjust.Adjustment;
const Color = adjust.Color;
const Curve = adjust.Curve;
const Point = adjust.Point;
const bl = @import("blend.zig");
const Mode = bl.Mode;
const Rgb = bl.Rgb;
const Converter = @import("color.zig").Converter;
const descriptor = @import("descriptor.zig");
const Object = descriptor.Object;
const font = @import("font.zig");
const letters = @import("letters.zig");
const lookup = @import("lookup.zig");
const Plane = @import("tile.zig").Plane;
const source = @import("source.zig");
const Matrix = @import("transform.zig").Matrix;
const Style = @import("style.zig").Style;
const vector = @import("vector.zig");

const Error = error{ BadFile, OutOfMemory };

/// Numbers in a block, with the high byte first.
const Bytes = struct {
    b: []const u8,
    i: usize = 0,

    fn int(r: *Bytes, comptime T: type) !T {
        const n = @sizeOf(T);
        if (r.b.len - r.i < n) return error.BadFile;
        defer r.i += n;
        return std.mem.readInt(T, r.b[r.i..][0..n], .big);
    }
    fn float(r: *Bytes, comptime T: type) !f32 {
        return switch (@typeInfo(T)) {
            .float => @bitCast(try r.int(u32)),
            else => @floatFromInt(try r.int(T)),
        };
    }
    fn skip(r: *Bytes, n: usize) !void {
        if (r.b.len - r.i < n) return error.BadFile;
        r.i += n;
    }
};

// Adjustments.

pub const Adjusted = struct {
    adjustment: Adjustment,
    /// For color tables. The caller owns it.
    table: ?Plane = null,
    /// Whether the result can be a little different from the other program.
    close: bool = false,
};

pub const adjustments = std.StaticStringMap(void).initComptime(.{
    .{"levl"}, .{"curv"}, .{"hue2"}, .{"brit"}, .{"blnc"}, .{"expA"}, .{"vibA"}, .{"blwh"},
    .{"phfl"}, .{"mixr"}, .{"selc"}, .{"grdm"}, .{"nvrt"}, .{"post"}, .{"thrs"}, .{"clrL"},
});

/// Returns null for an adjustment that has no counterpart here. `modern` holds the newer settings of brightness
/// and contrast, which are in a block of their own.
pub fn readAdjustment(gpa: Allocator, arena: Allocator, key: []const u8, b: []const u8, modern: ?[]const u8) Error!?Adjusted {
    var r: Bytes = .{ .b = b };
    const is = struct {
        k: []const u8,
        fn f(s: @This(), other: []const u8) bool {
            return std.mem.eql(u8, s.k, other);
        }
    }{ .k = key };
    var out: Adjusted = .{ .adjustment = .{ .invert = .{} } };
    if (is.f("nvrt")) {} else if (is.f("thrs")) {
        out.adjustment = .{ .threshold = .{ .level = std.math.clamp(try r.float(u16), 1, 255) } };
    } else if (is.f("post")) {
        out.adjustment = .{ .posterize = .{ .levels = std.math.clamp(try r.float(u16), 2, 64) } };
    } else if (is.f("levl")) {
        _ = try r.int(u16);
        var all: [4]adjust.Tones = undefined;
        for (&all) |*t| {
            t.in_black = @min(254, try r.float(u16));
            t.in_white = std.math.clamp(try r.float(u16), t.in_black + 1, 255);
            t.out_black = @min(255, try r.float(u16));
            t.out_white = @min(255, try r.float(u16));
            t.gamma = std.math.clamp(try r.float(u16) / 100, 0.1, 10);
        }
        out.adjustment = .{ .levels = .{ .in_black = all[0].in_black, .in_white = all[0].in_white, .gamma = all[0].gamma, .out_black = all[0].out_black, .out_white = all[0].out_white, .channels = all[1..4].* } };
    } else if (is.f("curv")) {
        const drawn = (try r.int(u8)) != 0;
        const version = try r.int(u16);
        const which = try r.int(u32);
        var c: adjust.Curves = .{};
        // The older form has a bit for each curve, and the newer one their number.
        for (0..4) |i| {
            if (if (version == 1) which >> @intCast(i) & 1 == 0 else i >= which) continue;
            const to = if (i == 0) &c.all else &c.channels[i - 1];
            if (drawn) {
                var table: [256]f32 = undefined;
                for (&table) |*v| v.* = try r.float(u8);
                to.* = sampled(&table);
                continue;
            }
            const n = try r.int(u16);
            if (n < 2 or n > 19) return error.BadFile;
            var points: [19]Point = undefined;
            for (points[0..n]) |*p| {
                const y = try r.float(u16);
                p.* = .{ .x = @min(255, try r.float(u16)), .y = @min(255, y) };
            }
            for (points[1..n], points[0 .. n - 1]) |p, q| if (p.x <= q.x) return error.BadFile;
            to.* = natural(points[0..n]);
        }
        out.adjustment = .{ .curves = c };
    } else if (is.f("brit")) {
        var light: f32 = try r.float(i16);
        var contrast: f32 = try r.float(i16);
        var old = true;
        if (modern) |m| if (descriptor.read(arena, m, null)) |o| {
            old = o.yes("useLegacy", true);
            light = num(o, "Brgh", light);
            contrast = num(o, "Cntr", contrast);
        } else |e| if (e == error.OutOfMemory) return e;
        light = std.math.clamp(light, -150, 150);
        contrast = std.math.clamp(contrast, -100, 100);
        out.adjustment = if (old) .{ .levels = plainContrast(light, contrast) } else .{ .curves = .{ .all = softContrast(light, contrast) } };
        // What the simple form can say stays simple.
        if (old) if (simple(light, contrast)) |v| {
            out.adjustment = .{ .brightness_contrast = v };
        };
        out.close = !old;
    } else if (is.f("expA")) {
        _ = try r.int(u16);
        out.adjustment = .{ .exposure = .{ .stops = lim(try r.float(f32), -10, 10), .offset = lim(try r.float(f32), -0.5, 0.5), .gamma = lim(try r.float(f32), 0.1, 10) } };
        out.close = true;
    } else if (is.f("vibA")) {
        const o = try descriptor.read(arena, b, null);
        out.adjustment = .{ .vibrance = .{ .vibrance = lim(num(o, "vibrance", 0), -100, 100), .saturation = lim(num(o, "Strt", 0), -100, 100) } };
        out.close = true;
    } else if (is.f("blnc")) {
        var v: [9]f32 = undefined;
        for (&v) |*x| x.* = std.math.clamp(try r.float(i16), -100, 100);
        out.adjustment = .{ .color_balance = .{ .low_red = v[0], .low_green = v[1], .low_blue = v[2], .mid_red = v[3], .mid_green = v[4], .mid_blue = v[5], .high_red = v[6], .high_green = v[7], .high_blue = v[8] } };
        out.close = true;
    } else if (is.f("mixr")) {
        _ = try r.int(u16);
        const gray = try r.int(u16) != 0;
        var v: [3][4]f32 = undefined;
        for (v[0..if (gray) 1 else 3]) |*row| {
            for (row[0..3]) |*x| x.* = std.math.clamp(try r.float(i16), -200, 200);
            try r.skip(2);
            row[3] = std.math.clamp(try r.float(i16), -200, 200);
        }
        if (gray and v[0][3] == 0) {
            out.adjustment = .{ .black_white = .{ .red = v[0][0], .green = v[0][1], .blue = v[0][2] } };
        } else {
            if (gray) v[1..3].* = .{ v[0], v[0] };
            out.adjustment = .{ .channel_mixer = .{
                .red_red = v[0][0],
                .red_green = v[0][1],
                .red_blue = v[0][2],
                .red_add = v[0][3],
                .green_red = v[1][0],
                .green_green = v[1][1],
                .green_blue = v[1][2],
                .green_add = v[1][3],
                .blue_red = v[2][0],
                .blue_green = v[2][1],
                .blue_blue = v[2][2],
                .blue_add = v[2][3],
            } };
        }
    } else if (is.f("blwh")) {
        const o = try descriptor.read(arena, b, null);
        var g: SixGrays = .{ .shares = undefined };
        for (&g.shares, [_][]const u8{ "Rd  ", "Yllw", "Grn ", "Cyn ", "Bl  ", "Mgnt" }, [_]f64{ 40, 60, 40, 60, 20, 80 }) |*s, k, d| s.* = @floatCast((o.number(k) orelse d) / 100);
        if (o.yes("useTint", false)) if (o.object("tintColor")) |c| {
            var plain: Converter = .{ .space = .rgb };
            g.tint = colorOf(c, &plain);
        };
        if (g.tint == null and g.plain()) {
            const s = g.shares;
            out.adjustment = .{ .black_white = .{ .red = s[0] * 100, .green = s[2] * 100, .blue = s[4] * 100 } };
        } else try cubeOf(gpa, &out, 33, g);
    } else if (is.f("hue2")) {
        if (try r.int(u16) != 2) return error.BadFile;
        const one = try r.int(u8) != 0;
        try r.skip(1);
        var v: [2][3]f32 = undefined;
        for (&v) |*row| for (row) |*x| {
            x.* = try r.float(i16);
        };
        var h: Hues = .{ .one = if (one) v[0] else null, .all = v[1] };
        for (&h.parts) |*p| {
            for (&p.range) |*x| x.* = try r.float(i16);
            for (&p.change) |*x| x.* = try r.float(i16);
        }
        if (h.simple()) |s| {
            out.adjustment = .{ .hue_saturation = s };
        } else try cubeOf(gpa, &out, 64, h);
        out.close = true;
    } else if (is.f("phfl")) {
        const version = try r.int(u16);
        var c: [3]f32 = undefined;
        if (version == 3) {
            for (&c) |*x| x.* = @as(f32, @floatFromInt(try r.int(u32))) / 65536;
            // Relative to the light of print, as the format keeps colors.
            c = fromLab(.{ c[0], c[1], c[2] }, true);
        } else if (version == 2) {
            const space = try r.int(u16);
            var raw: [4]u16 = undefined;
            for (&raw) |*x| x.* = try r.int(u16);
            c = if (space == 7) fromLab(.{ @as(f32, @floatFromInt(raw[0])) / 100, @as(f32, @floatFromInt(@as(i16, @bitCast(raw[1])))) / 100, @as(f32, @floatFromInt(@as(i16, @bitCast(raw[2])))) / 100 }, false) else blk: {
                if (space != 0) return null;
                break :blk .{ @as(f32, @floatFromInt(raw[0])) / 65535, @as(f32, @floatFromInt(raw[1])) / 65535, @as(f32, @floatFromInt(raw[2])) / 65535 };
            };
        } else return error.BadFile;
        const density: f32 = @floatFromInt(@min(100, try r.int(u32)));
        out.adjustment = .{ .photo_filter = .{ .color = bytes(c), .density = density, .keep = try r.int(u8) != 0 } };
        out.close = true;
    } else if (is.f("grdm")) {
        out.adjustment = .{ .gradient_map = try gradientMap(&r, &out.close) orelse return null };
    } else if (is.f("clrL")) {
        if (b.len < 2) return error.BadFile;
        const o = try descriptor.read(arena, b[2..], null);
        const v = o.get("LUT3DFileData") orelse return null;
        if (v != .raw) return null;
        const l, const p = lookup.parse(gpa, v.raw) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else null;
        out = .{ .adjustment = .{ .lookup = l }, .table = p };
    } else return null;
    if (!out.adjustment.valid()) {
        if (out.table) |*p| p.deinit(gpa);
        return error.BadFile;
    }
    return out;
}

fn lim(v: f32, lo: f32, hi: f32) f32 {
    return if (std.math.isNan(v)) 0 else std.math.clamp(v, lo, hi);
}
fn num(o: Object, key: []const u8, default: f32) f32 {
    const v = o.number(key) orelse return default;
    return if (@abs(v) < 1e6) @floatCast(v) else default;
}

/// Up to 16 points of a table with a value for each of 256 steps, where they help most.
fn sampled(t: *const [256]f32) Curve {
    var c: Curve = .{ .len = 2 };
    c.points[0] = .{ .x = 0, .y = std.math.clamp(t[0], 0, 255) };
    c.points[1] = .{ .x = 255, .y = std.math.clamp(t[255], 0, 255) };
    while (c.len < c.points.len) {
        var worst: f32 = 0.25;
        var at: usize = 0;
        for (t, 0..) |want, x| {
            const off = @abs(adjust.curve(c.points[0..c.len], @floatFromInt(x)) - want);
            if (off > worst) {
                worst = off;
                at = x;
            }
        }
        if (at == 0) break;
        var i: usize = c.len;
        while (c.points[i - 1].x > @as(f32, @floatFromInt(at))) : (i -= 1) c.points[i] = c.points[i - 1];
        c.points[i] = .{ .x = @floatFromInt(at), .y = std.math.clamp(t[at], 0, 255) };
        c.len += 1;
    }
    const even = evenly(t);
    return if (missed(t, c) <= missed(t, even)) c else even;
}

fn missed(t: *const [256]f32, c: Curve) f32 {
    var worst: f32 = 0;
    for (t, 0..) |want, x| worst = @max(worst, @abs(adjust.curve(c.points[0..c.len], @floatFromInt(x)) - want));
    return worst;
}

fn evenly(t: *const [256]f32) Curve {
    var c: Curve = .{ .len = 16 };
    for (&c.points, 0..) |*p, i| {
        const x = i * 17;
        p.* = .{ .x = @floatFromInt(x), .y = std.math.clamp(t[x], 0, 255) };
    }
    return c;
}

const Line = struct { len: usize, points: [19]Point };

/// Points for which the other program shows the same curve. Null when that takes too many.
fn lineOf(c: Curve) ?Line {
    var out: Line = .{ .len = c.len, .points = undefined };
    for (out.points[0..c.len], c.points[0..c.len]) |*p, q| p.* = .{ .x = @round(q.x), .y = @round(q.y) };
    const want = tableOf(c);
    var t: [256]f32 = undefined;
    while (true) {
        spline(out.points[0..out.len], &t);
        var worst: f32 = 1.01;
        var at: ?usize = null;
        for (want, t, 0..) |a, b, x| if (@abs(a - b) > worst) {
            const taken = for (out.points[0..out.len]) |p| {
                if (@abs(p.x - @as(f32, @floatFromInt(x))) < 1) break true;
            } else false;
            if (taken) continue;
            worst = @abs(a - b);
            at = x;
        };
        const x = at orelse return if (near(&want, &t)) out else null;
        if (out.len == out.points.len) return null;
        var i = out.len;
        while (i > 0 and out.points[i - 1].x > @as(f32, @floatFromInt(x))) : (i -= 1) out.points[i] = out.points[i - 1];
        out.points[i] = .{ .x = @floatFromInt(x), .y = want[x] };
        out.len += 1;
    }
}

/// Points of a rising table up to where it reaches white. From there on, a curve stays level by itself.
fn reaching(t: *const [256]u8) Curve {
    var end: usize = 255;
    while (end > 16 and t[end - 1] == 255) end -= 1;
    var c: Curve = .{ .len = 0 };
    for (0..16) |i| {
        const x = (i * end + 7) / 15;
        c.points[i] = .{ .x = @floatFromInt(x), .y = @floatFromInt(t[x]) };
        c.len += 1;
    }
    return c;
}

/// The other program puts a natural spline through its points, which can overshoot. Where the curve of this one
/// looks the same, the points stay; otherwise there are more of them.
fn natural(p: []const Point) Curve {
    var t: [256]f32 = undefined;
    spline(p, &t);
    if (Curve.of(p)) |c| if (near(&t, &tableOf(c))) return c;
    return sampled(&t);
}

fn tableOf(c: Curve) [256]f32 {
    const t = (Adjustment{ .curves = .{ .all = c } }).table();
    var out: [256]f32 = undefined;
    for (&out, t[0]) |*o, v| o.* = @floatFromInt(v);
    return out;
}

fn near(a: *const [256]f32, b: *const [256]f32) bool {
    for (a, b) |x, y| if (@abs(x - y) > 1.01) return false;
    return true;
}

fn spline(p: []const Point, out: *[256]f32) void {
    // Second derivatives, from the usual equations with three unknowns each.
    var bend: [19]f64 = @splat(0);
    var share: [19]f64 = @splat(0);
    const n = p.len;
    if (n > 2) {
        for (1..n - 1) |i| {
            const a: f64 = p[i].x - p[i - 1].x;
            const b: f64 = p[i + 1].x - p[i].x;
            const d = 6 * ((p[i + 1].y - p[i].y) / b - (p[i].y - p[i - 1].y) / a);
            const m = 2 * (a + b) - a * share[i - 1];
            share[i] = b / m;
            bend[i] = (d - a * bend[i - 1]) / m;
        }
        var i = n - 1;
        while (i > 1) {
            i -= 1;
            bend[i] -= share[i] * bend[i + 1];
        }
    }
    var i: usize = 0;
    for (out, 0..) |*o, at| {
        const x = std.math.clamp(@as(f64, @floatFromInt(at)), p[0].x, p[n - 1].x);
        while (i + 2 < n and x > p[i + 1].x) i += 1;
        const h: f64 = p[i + 1].x - p[i].x;
        const a = (p[i + 1].x - x) / h;
        const b = 1 - a;
        const y = a * p[i].y + b * p[i + 1].y + ((a * a * a - a) * bend[i] + (b * b * b - b) * bend[i + 1]) * h * h / 6;
        o.* = @floatCast(std.math.clamp(y, 0, 255));
    }
}

/// The older form: a shift, and a slope around the middle.
fn plainContrast(light: f32, contrast: f32) adjust.Levels {
    if (contrast >= 100) {
        const at = std.math.clamp(127 - light, 0, 254);
        return .{ .in_black = at, .in_white = at + 1 };
    }
    return if (contrast > 0) lineLevels(100 / (100 - contrast), light) else lineLevels(1 + contrast / 100, light / @max(0.01, 1 + contrast / 100));
}

/// Levels for (x + shift - 127) * slope + 127.
fn lineLevels(slope: f32, shift: f32) adjust.Levels {
    const t = line(slope, 127 - slope * (127 - shift));
    return .{ .in_black = t.in_black, .in_white = t.in_white, .out_black = t.out_black, .out_white = t.out_white };
}

/// Levels for x * slope + add, limited to what a channel holds.
fn line(slope: f32, add: f32) adjust.Tones {
    const at = struct {
        fn y(k: f32, b: f32, x: f32) f32 {
            return std.math.clamp(x * k + b, 0, 255);
        }
    }.y;
    if (slope < 1e-3) return .{ .out_black = at(slope, add, 127), .out_white = at(slope, add, 127) };
    const lo = std.math.clamp(-add / slope, 0, 254);
    const hi = std.math.clamp((255 - add) / slope, lo + 1, 255);
    return .{ .in_black = lo, .in_white = hi, .out_black = at(slope, add, lo), .out_white = at(slope, add, hi) };
}

/// The older form in this program's terms, where that is the same.
fn simple(light: f32, contrast: f32) ?adjust.BrightnessContrast {
    const v: adjust.BrightnessContrast = .{
        .brightness = light / 1.275 / (if (contrast < 0) @max(0.01, 1 + contrast / 100) else 1),
        .contrast = if (contrast <= 0) contrast else (100 / @max(1, 100 - contrast) - 1) * 100 / 3,
    };
    const a: Adjustment = .{ .brightness_contrast = v };
    if (!a.valid()) return null;
    const want = (Adjustment{ .levels = plainContrast(light, contrast) }).table();
    return if (same(&want, &a.table(), 1)) v else null;
}

fn same(a: *const adjust.Table, b: *const adjust.Table, most: u8) bool {
    for (a, b) |p, q| for (p, q) |x, y| if (@max(x, y) - @min(x, y) > most) return false;
    return true;
}

/// The newer form keeps black and white where they are. The numbers were found by others by trying.
fn softContrast(light: f32, contrast: f32) Curve {
    const c = contrast / 100 * 25;
    var steep: [256]f32 = undefined;
    spline(&.{ .{ .x = 0, .y = 0 }, .{ .x = 63, .y = 63 - c }, .{ .x = 191, .y = 191 + c }, .{ .x = 255, .y = 255 } }, &steep);
    const b = light / 150;
    var xs: [256]f32 = undefined;
    var ys: [256]f32 = undefined;
    for (&xs, &ys, steep, 0..) |*x, *y, s, i| {
        const t = @as(f32, @floatFromInt(i)) / 255;
        const pow = struct {
            fn f(a: f32, v: f32, e: f32) f32 {
                return a * std.math.pow(f32, v, e);
            }
        }.f;
        const h = (@abs(b) * (pow(1.65, t, 0.35) - pow(1, t, 10)) + (1 - @abs(b)) * (pow(1.96, t, 0.4) + pow(1, t, 4)) + pow(1, t, 1.25)) / 2;
        const shift = b * t * (1 - t) * h;
        x.* = t - shift;
        y.* = s / 255 + shift;
    }
    var out: [256]f32 = undefined;
    var k: usize = 0;
    for (&out, 0..) |*o, i| {
        const t = @as(f32, @floatFromInt(i)) / 255;
        while (k + 2 < 256 and xs[k + 1] < t) k += 1;
        const span = xs[k + 1] - xs[k];
        const f = if (span > 1e-9) std.math.clamp((t - xs[k]) / span, 0, 1) else 0;
        o.* = std.math.clamp((ys[k] + (ys[k + 1] - ys[k]) * f) * 255, 0, 255);
    }
    return sampled(&out);
}

/// How the other program makes grays: from six shares around the circle of hues.
const SixGrays = struct {
    /// Red, yellow, green, cyan, blue and magenta.
    shares: [6]f32,
    tint: ?Color = null,

    /// Whether shares of red, green and blue say the same.
    fn plain(g: SixGrays) bool {
        const s = g.shares;
        const pairs = [3][3]usize{ .{ 1, 0, 2 }, .{ 3, 2, 4 }, .{ 5, 4, 0 } };
        for (pairs) |p| if (@abs(s[p[0]] - s[p[1]] - s[p[2]]) > 0.004) return false;
        // White stays white only in the other program.
        return @abs(s[0] + s[2] + s[4] - 1) <= 0.004;
    }

    pub fn at(g: SixGrays, c: Rgb) Rgb {
        const top = @max(c[0], c[1], c[2]);
        const low = @min(c[0], c[1], c[2]);
        const span = top - low;
        const h = hueOf(c, top, span);
        const i: usize = @intFromFloat(@min(5, @floor(h)));
        const f = h - @as(f32, @floatFromInt(i));
        const v = std.math.clamp(low + span * (g.shares[i] * (1 - f) + g.shares[(i + 1) % 6] * f), 0, 1);
        const t = g.tint orelse return @splat(v);
        return bl.setLum(.{ @as(f32, @floatFromInt(t[0])) / 255, @as(f32, @floatFromInt(t[1])) / 255, @as(f32, @floatFromInt(t[2])) / 255 }, v);
    }
};

/// In sixths of the circle, from 0 to 6.
fn hueOf(c: Rgb, top: f32, span: f32) f32 {
    if (span <= 1e-6) return 0;
    const h = if (top == c[0]) (c[1] - c[2]) / span else if (top == c[1]) (c[2] - c[0]) / span + 2 else (c[0] - c[1]) / span + 4;
    return if (h < 0) h + 6 else h;
}

/// Hue, saturation and lightness as the other program has them: for everything, and for six ranges of hues.
const Hues = struct {
    /// One color for everything.
    one: ?[3]f32,
    all: [3]f32,
    parts: [6]struct { range: [4]f32 = @splat(0), change: [3]f32 = @splat(0) } = @splat(.{}),

    fn simple(h: Hues) ?adjust.HueSat {
        if (h.one != null) return null;
        var used: ?usize = null;
        for (h.parts, 0..) |p, i| if (!std.meta.eql(p.change, @as([3]f32, @splat(0)))) {
            if (used != null) return null;
            used = i;
        };
        if (used != null and !std.meta.eql(h.all, @as([3]f32, @splat(0)))) return null;
        const c = if (used) |i| h.parts[i].change else h.all;
        const s = if (c[1] <= 0) c[1] else 100 * (100 / @max(1, 101 - c[1]) - 1);
        // More than this has no setting. Lightness works differently on dark colors that are strong.
        if (!(@abs(c[0]) <= 180 and s <= 100 and s >= -100 and c[2] == 0)) return null;
        var out: adjust.HueSat = .{ .hue = c[0], .saturation = s, .lightness = c[2] };
        if (used) |i| {
            var r = h.parts[i].range;
            for (1..4) |k| while (r[k] < r[k - 1]) {
                r[k] += 360;
            };
            // Both ends have to fade out over the same distance.
            if (@abs((r[1] - r[0]) - (r[3] - r[2])) > 2 or r[3] - r[0] > 360) return null;
            out.center = @mod((r[1] + r[2]) / 2, 360);
            out.width = r[2] - r[1];
            out.soft = (r[1] - r[0] + r[3] - r[2]) / 2;
        }
        return out;
    }

    pub fn at(h: Hues, from: Rgb) Rgb {
        var c = from;
        const light = (if (h.one) |o| o[2] else h.all[2]) / 100;
        for (&c) |*v| v.* = if (light > 0) v.* * (1 - light) + light else v.* * (1 + light);
        if (h.one) |o| {
            const l = (@max(c[0], c[1], c[2]) + @min(c[0], c[1], c[2])) / 2;
            return color(o[0], o[1] / 100, l);
        }
        const top = @max(c[0], c[1], c[2]);
        const low = @min(c[0], c[1], c[2]);
        const first = hueOf(c, top, top - low) * 60;
        // The ranges are found with the hue from before, and what they do adds up.
        var turn = h.all[0];
        var more: f32 = 0;
        var lift: f32 = 0;
        for (h.parts) |p| {
            const w = weight(p.range, first);
            turn += p.change[0] * w;
            more += gain(p.change[1]) * w;
            lift = std.math.clamp(lift + p.change[2] / 100 * w, -1, 1);
        }
        // Lightness of a range moves toward the strongest or the weakest channel, so that grays stay.
        for (&c) |*v| v.* += (if (lift > 0) top - v.* else v.* - low) * lift;
        const high = @max(c[0], c[1], c[2]);
        const deep = @min(c[0], c[1], c[2]);
        const l = (high + deep) / 2;
        const s = if (high - deep > 1e-6) (high - deep) / @max(1e-6, 1 - @abs(2 * l - 1)) else 0;
        return color(first + turn, std.math.clamp(std.math.clamp(s * (1 + gain(h.all[1])), 0, 1) * (1 + @max(-1, more)), 0, 1), l);
    }

    /// How much stronger a setting makes colors.
    fn gain(by: f32) f32 {
        const v = std.math.clamp(by, -100, 100) / 100;
        return if (v > 0) v / (1.004 - v) else v;
    }

    fn weight(r: [4]f32, h: f32) f32 {
        const x = @mod(h - r[0], 360);
        const a = @mod(r[1] - r[0], 360);
        const b = @mod(r[2] - r[0], 360);
        const c = @mod(r[3] - r[0], 360);
        if (x < a) return x / a;
        if (x <= b) return 1;
        return if (x < c) (c - x) / (c - b) else 0;
    }

    fn color(hue: f32, s: f32, l: f32) Rgb {
        const chroma = (1 - @abs(2 * l - 1)) * s;
        var out: Rgb = undefined;
        for (&out, [3]f32{ 0, 4, 2 }) |*o, shift| {
            const m = @mod(hue / 60 + shift, 6);
            o.* = std.math.clamp(l + chroma * (std.math.clamp(@abs(m - 3) - 1, 0, 1) - 0.5), 0, 1);
        }
        return out;
    }
};

/// Turns what cannot be said with settings into a table of colors.
fn cubeOf(gpa: Allocator, out: *Adjusted, comptime n: u8, f: anytype) !void {
    var maker: lookup.Maker = .{ .size = n };
    errdefer maker.plane.deinit(gpa);
    for (0..n) |b| for (0..n) |g| for (0..n) |r| {
        const most: f32 = n - 1;
        try maker.add(gpa, f.at(.{ @as(f32, @floatFromInt(r)) / most, @as(f32, @floatFromInt(g)) / most, @as(f32, @floatFromInt(b)) / most }));
    };
    out.table = maker.plane;
    out.adjustment = .{ .lookup = .{ .size = n } };
}

fn gradientMap(r: *Bytes, close: *bool) !?adjust.GradientMap {
    const version = try r.int(u16);
    if (version != 1 and version != 3) return error.BadFile;
    const reversed = try r.int(u8) != 0;
    try r.skip(1);
    if (version == 3) {
        if (r.b.len - r.i < 4) return error.BadFile;
        // The classic way mixes stored values, as here.
        close.* = !std.mem.eql(u8, r.b[r.i..][0..4], "Gcls");
        r.i += 4;
    }
    const name = try r.int(u32);
    if (name > r.b.len) return error.BadFile;
    try r.skip(name * 2);
    const n = try r.int(u16);
    if (n < 2 or n > 1000) return error.BadFile;
    var stops: [64]adjust.Stop = undefined;
    var used: usize = 0;
    var before: f32 = 0;
    for (0..n) |i| {
        const at = @as(f32, @floatFromInt(@min(4096, try r.int(u32)))) / 4096 * 255;
        const middle = @as(f32, @floatFromInt(@min(100, try r.int(u32)))) / 100;
        const space = try r.int(u16);
        var c: [4]f32 = undefined;
        for (&c) |*v| v.* = @as(f32, @floatFromInt(try r.int(u16))) / 65535;
        try r.skip(2);
        if (space != 0) return null;
        if (used + 2 > stops.len) return null;
        const color = bytes(c[0..3].*);
        // Where two colors are equally strong can be anywhere between them. The number belongs to the first one.
        if (i > 0 and @abs(before - 0.5) > 0.01) {
            const last = stops[used - 1];
            var half: Color = undefined;
            for (&half, last.color, color) |*o, a, b| o.* = (a + b + 1) / 2;
            stops[used] = .{ .at = last.at + (at - last.at) * before, .color = half };
            used += 1;
        }
        stops[used] = .{ .at = at, .color = color };
        used += 1;
        before = middle;
    }
    if (reversed) {
        std.mem.reverse(adjust.Stop, stops[0..used]);
        for (stops[0..used]) |*s| s.at = 255 - s.at;
    }
    var g: adjust.GradientMap = .{ .from = stops[0].color, .to = stops[used - 1].color };
    var last: f32 = 0;
    for (stops[0..used]) |s| {
        if (s.at < last + 1 or s.at > 254) continue;
        if (g.len == g.stops.len) {
            close.* = true;
            break;
        }
        g.stops[g.len] = s;
        g.len += 1;
        last = s.at;
    }
    return g;
}

fn bytes(c: [3]f32) Color {
    var out: Color = undefined;
    for (&out, c) |*o, v| o.* = @intFromFloat(@round(std.math.clamp(if (std.math.isNan(v)) 0 else v, 0, 1) * 255));
    return out;
}

/// From Lab, or from XYZ, both relative to the light of print, to sRGB.
fn fromLab(v: [3]f32, xyz: bool) [3]f32 {
    var p = v;
    if (!xyz) {
        const y = (v[0] + 16) / 116;
        const back = struct {
            fn f(t: f32) f32 {
                return if (t > 6.0 / 29.0) t * t * t else 3 * (6.0 / 29.0) * (6.0 / 29.0) * (t - 4.0 / 29.0);
            }
        }.f;
        p = .{ 0.9642 * back(y + v[1] / 500), back(y), 0.8249 * back(y - v[2] / 200) };
    }
    const m = [3][3]f32{ .{ 3.1338561, -1.6168667, -0.4906146 }, .{ -0.9787684, 1.9161415, 0.0334540 }, .{ 0.0719453, -0.2289914, 1.4052427 } };
    var out: [3]f32 = undefined;
    for (&out, m) |*o, w| {
        const x = std.math.clamp(w[0] * p[0] + w[1] * p[1] + w[2] * p[2], 0, 1);
        o.* = if (x <= 0.0031308) x * 12.92 else 1.055 * std.math.pow(f32, x, 1.0 / 2.4) - 0.055;
    }
    return out;
}

/// A block for an adjustment.
pub const Block = struct { key: *const [4]u8, close: bool = false };

/// Appends the content of a block that describes an adjustment. Returns null, without any, for color tables.
pub fn writeAdjustment(gpa: Allocator, out: *std.ArrayList(u8), a: Adjustment) !?Block {
    const w = struct {
        gpa: Allocator,
        out: *std.ArrayList(u8),
        fn int(o: @This(), comptime T: type, v: T) !void {
            try o.out.appendSlice(o.gpa, &std.mem.toBytes(std.mem.nativeToBig(T, v)));
        }
        fn round(o: @This(), comptime T: type, v: f32) !void {
            const lo: f64 = std.math.minInt(T);
            const hi: f64 = std.math.maxInt(T);
            try o.int(T, @intFromFloat(@round(std.math.clamp(@as(f64, v), lo, hi))));
        }
        fn levels(o: @This(), all: [4]adjust.Tones) !void {
            try o.int(u16, 2);
            for (0..29) |i| {
                const t: adjust.Tones = if (i < 4) all[i] else .{};
                for ([_]f32{ t.in_black, t.in_white, t.out_black, t.out_white, t.gamma * 100 }) |v| try o.round(u16, v);
            }
        }
        fn curves(o: @This(), all: [4]Curve) !void {
            var lines: [4]?Line = undefined;
            var points = true;
            for (&lines, all) |*l, c| {
                l.* = lineOf(c);
                if (l.* == null) points = false;
            }
            // Where points cannot say it, there is a value for every step.
            try o.int(u8, @intFromBool(!points));
            try o.int(u16, 1);
            try o.int(u32, 0b1111);
            for (all, lines) |c, l| {
                if (!points) {
                    for (tableOf(c)) |v| try o.round(u8, v);
                    continue;
                }
                try o.int(u16, @intCast(l.?.len));
                for (l.?.points[0..l.?.len]) |q| {
                    try o.round(u16, q.y);
                    try o.round(u16, q.x);
                }
            }
        }
        /// A descriptor without a name.
        fn begin(o: @This(), count: u32) !void {
            try o.int(u32, 16);
            try o.int(u32, 1);
            try o.int(u16, 0);
            try o.int(u32, 0);
            try o.out.appendSlice(o.gpa, "null");
            try o.int(u32, count);
        }
        fn long(o: @This(), key: []const u8, v: f32) !void {
            try o.int(u32, if (key.len == 4) 0 else @intCast(key.len));
            try o.out.appendSlice(o.gpa, key);
            try o.out.appendSlice(o.gpa, "long");
            try o.round(i32, v);
        }
    }{ .gpa = gpa, .out = out };
    switch (a) {
        .lookup => return null,
        .invert => return .{ .key = "nvrt" },
        .threshold => |v| {
            try w.round(u16, v.level);
            try w.int(u16, 0);
            return .{ .key = "thrs" };
        },
        .posterize => |v| {
            try w.round(u16, v.levels);
            try w.int(u16, 0);
            return .{ .key = "post" };
        },
        .levels => |v| {
            try w.levels(.{ .{ .in_black = v.in_black, .in_white = v.in_white, .gamma = v.gamma, .out_black = v.out_black, .out_white = v.out_white }, v.channels[0], v.channels[1], v.channels[2] });
            return .{ .key = "levl" };
        },
        .temperature => {
            try w.curves(.{ .{}, reaching(&a.table()[0]), reaching(&a.table()[1]), reaching(&a.table()[2]) });
            return .{ .key = "curv" };
        },
        .brightness_contrast => |v| {
            const slope = if (v.contrast < 0) 1 + v.contrast / 100 else 1 + 3 * v.contrast / 100;
            // The older form, where it says the same.
            const contrast = @round(if (slope < 1) (slope - 1) * 100 else 100 - 100 / slope);
            const light = @round(v.brightness * 1.275 * @min(1, slope));
            if (@abs(light) <= 100 and same(&a.table(), &(Adjustment{ .levels = plainContrast(light, contrast) }).table(), 1)) {
                try w.round(i16, light);
                try w.round(i16, contrast);
                try w.int(i16, 127);
                try w.int(u16, 0);
                return .{ .key = "brit" };
            }
            const t = line(slope, 127.5 + (v.brightness * 1.275 - 127.5) * slope);
            try w.levels(.{ t, .{}, .{}, .{} });
            return .{ .key = "levl" };
        },
        .curves => |v| {
            try w.curves(.{ v.all, v.channels[0], v.channels[1], v.channels[2] });
            return .{ .key = "curv" };
        },
        .exposure => |v| {
            try w.int(u16, 1);
            for ([3]f32{ v.stops, v.offset, v.gamma }) |x| try w.int(u32, @bitCast(x));
            try w.int(u16, 0);
            return .{ .key = "expA", .close = true };
        },
        .vibrance => |v| {
            try w.begin(2);
            try w.long("vibrance", v.vibrance);
            try w.long("Strt", v.saturation);
            return .{ .key = "vibA", .close = true };
        },
        .color_balance => |v| {
            for ([_]f32{ v.low_red, v.low_green, v.low_blue, v.mid_red, v.mid_green, v.mid_blue, v.high_red, v.high_green, v.high_blue }) |x| try w.round(i16, x);
            try w.int(u16, 0);
            return .{ .key = "blnc", .close = true };
        },
        .black_white => |v| {
            const whole = @abs(v.red + v.green + v.blue - 100) < 0.5;
            if (@max(v.red, v.green, v.blue) > 200 and whole) {
                // Mixtures of two colors have the shares of both. This block always keeps white.
                try w.begin(6);
                for ([_][]const u8{ "Rd  ", "Yllw", "Grn ", "Cyn ", "Bl  ", "Mgnt" }, [_]f32{ v.red, v.red + v.green, v.green, v.green + v.blue, v.blue, v.blue + v.red }) |k, x| try w.long(k, x);
                return .{ .key = "blwh" };
            }
            try w.int(u16, 1);
            try w.int(u16, 1);
            for ([_]f32{ v.red, v.green, v.blue, 0, 0 }) |x| try w.round(i16, x);
            try w.out.appendNTimes(gpa, 0, 30);
            return .{ .key = "mixr" };
        },
        .channel_mixer => |v| {
            try w.int(u16, 1);
            try w.int(u16, 0);
            for ([_]f32{
                v.red_red,   v.red_green,   v.red_blue,   0, v.red_add,
                v.green_red, v.green_green, v.green_blue, 0, v.green_add,
                v.blue_red,  v.blue_green,  v.blue_blue,  0, v.blue_add,
                40,          40,            20,           0, 0,
            }) |x| try w.round(i16, x);
            return .{ .key = "mixr" };
        },
        .hue_saturation => |v| {
            const s = if (v.saturation <= 0) v.saturation else 101 - 100 / (1 + v.saturation / 100);
            const change = [3]f32{ v.hue, s, v.lightness };
            const some = v.width < 360;
            try w.int(u16, 2);
            try w.int(u16, 0);
            for ([_]f32{ 0, 25, 0 }) |x| try w.round(i16, x);
            for (0..3) |i| try w.round(i16, if (some) 0 else change[i]);
            for (0..6) |i| {
                const center: f32 = @floatFromInt(i * 60);
                var r = [4]f32{ center - 45, center - 15, center + 15, center + 45 };
                if (some and i == 0) r = .{ v.center - v.width / 2 - v.soft, v.center - v.width / 2, v.center + v.width / 2, v.center + v.width / 2 + v.soft };
                for (r) |x| try w.round(i16, @mod(@round(x), 360));
                for (0..3) |k| try w.round(i16, if (some and i == 0) change[k] else 0);
            }
            return .{ .key = "hue2", .close = true };
        },
        .photo_filter => |v| {
            try w.int(u16, 2);
            try w.int(u16, 0);
            for (v.color) |c| try w.int(u16, c * 257);
            try w.int(u16, 0);
            try w.round(u32, v.density);
            try w.int(u8, @intFromBool(v.keep));
            try w.out.appendNTimes(gpa, 0, 3);
            return .{ .key = "phfl", .close = true };
        },
        .gradient_map => |*v| {
            try w.int(u16, 1);
            try w.int(u16, 0);
            try w.int(u32, 1);
            try w.int(u16, 0);
            try w.int(u16, v.len + 2);
            for (0..@as(usize, v.len) + 2) |i| {
                const s: adjust.Stop = if (i == 0) .{ .at = 0, .color = v.from } else if (i > v.len) .{ .at = 255, .color = v.to } else v.stops[i - 1];
                try w.round(u32, s.at / 255 * 4096);
                try w.int(u32, 50);
                try w.int(u16, 0);
                for (s.color) |c| try w.int(u16, c * 257);
                try w.int(u32, 0);
            }
            try w.int(u16, 2);
            for ([_]u32{ 0, 4096 }) |at| {
                try w.int(u32, at);
                try w.int(u32, 50);
                try w.int(u16, 100);
            }
            // Straight from color to color, and nothing random.
            for ([_]u16{ 2, 0, 32, 0 }) |x| try w.int(u16, x);
            try w.int(u32, 0);
            for ([_]u16{ 0, 0 }) |x| try w.int(u16, x);
            try w.int(u32, 2048);
            for ([_]u16{ 3, 0, 0, 0, 0, 32768, 32768, 32768, 32768, 0 }) |x| try w.int(u16, x);
            return .{ .key = "grdm" };
        },
    }
}

// Colors, gradients and effects.

/// Null for kinds of colors that are not known here.
fn colorOf(o: Object, k: *Converter) ?Color {
    if (o.number("Rd  ")) |r| return bytes(k.one(.rgb, .{ unit(@floatCast(r / 255)), unit(num(o, "Grn ", 0) / 255), unit(num(o, "Bl  ", 0) / 255), 0 }));
    if (o.number("redFloat")) |r| return bytes(k.one(.rgb, .{ unit(@floatCast(r)), unit(num(o, "greenFloat", 0)), unit(num(o, "blueFloat", 0)), 0 }));
    if (std.mem.eql(u8, o.class, "Grsc")) return bytes(k.one(.gray, .{ unit(1 - num(o, "Gry ", 0) / 100), 0, 0, 0 }));
    if (std.mem.eql(u8, o.class, "CMYC")) return bytes(k.one(.cmyk, .{ unit(num(o, "Cyn ", 0) / 100), unit(num(o, "Mgnt", 0) / 100), unit(num(o, "Ylw ", 0) / 100), unit(num(o, "Blck", 0) / 100) }));
    if (std.mem.eql(u8, o.class, "HSBC")) {
        const s = num(o, "Strt", 0) / 100;
        const v = num(o, "Brgh", 0) / 100;
        var c: [3]f32 = undefined;
        for (&c, [3]f32{ 5, 3, 1 }) |*x, turn| {
            const h = @mod(turn + num(o, "H   ", 0) / 60, 6);
            x.* = v - v * s * std.math.clamp(@min(h, 4 - h), 0, 1);
        }
        return bytes(c);
    }
    if (std.mem.eql(u8, o.class, "LbCl")) return bytes(fromLab(.{ num(o, "Lmnc", 0), num(o, "A   ", 0), num(o, "B   ", 0) }, false));
    return null;
}

const Fade = struct { color: Color, end: Color, opacity: f32, end_opacity: f32, angle: f32, radial: bool, many: bool };

/// Between 0 and 1.
fn unit(v: f32) f32 {
    return if (v > 0) @min(v, 1) else 0;
}

fn fadeOf(o: Object, k: *Converter) ?Fade {
    const g = o.object("Grad") orelse return null;
    const colors = g.list("Clrs");
    if (colors.len < 2) return null;
    var out: Fade = .{ .color = undefined, .end = undefined, .opacity = 1, .end_opacity = 1, .angle = num(o, "Angl", 90), .radial = false, .many = colors.len > 2 };
    const kind = o.choice("Type");
    if (std.mem.eql(u8, kind, "Rdl ")) out.radial = true else if (kind.len > 0 and !std.mem.eql(u8, kind, "Lnr ")) return null;
    for ([2]descriptor.Value{ colors[0], colors[colors.len - 1] }, 0..) |v, i| {
        if (v != .object) return null;
        const c = colorOf(v.object.object("Clr ") orelse return null, k) orelse return null;
        if (i == 0) out.color = c else out.end = c;
        // Colors that do not begin and end with the gradient.
        const at = v.object.number("Lctn") orelse 0;
        if (@abs(at - @as(f64, if (i == 0) 0 else 4096)) > 41) out.many = true;
    }
    const clear = g.list("Trns");
    if (clear.len >= 2) {
        if (clear[0] == .object) out.opacity = part(clear[0].object, "Opct", 1);
        const last = clear[clear.len - 1];
        if (last == .object) out.end_opacity = part(last.object, "Opct", 1);
        if (clear.len > 2) out.many = true;
    }
    if (o.yes("Rvrs", false)) {
        std.mem.swap(Color, &out.color, &out.end);
        std.mem.swap(f32, &out.opacity, &out.end_opacity);
    }
    return out;
}

/// A share in percent.
fn part(o: Object, key: []const u8, default: f32) f32 {
    return if (o.number(key) != null) std.math.clamp(num(o, key, 0) / 100, 0, 1) else default;
}

const mode_names = std.StaticStringMap(Mode).initComptime(.{
    .{ "Nrml", .normal },               .{ "Drkn", .darken },              .{ "Mltp", .multiply },              .{ "CBrn", .color_burn },
    .{ "linearBurn", .linear_burn },    .{ "darkerColor", .darker_color }, .{ "Lghn", .lighten },               .{ "Scrn", .screen },
    .{ "CDdg", .color_dodge },          .{ "linearDodge", .add },          .{ "lighterColor", .lighter_color }, .{ "Ovrl", .overlay },
    .{ "SftL", .soft_light },           .{ "HrdL", .hard_light },          .{ "vividLight", .vivid_light },     .{ "linearLight", .linear_light },
    .{ "pinLight", .pin_light },        .{ "hardMix", .hard_mix },         .{ "Dfrn", .difference },            .{ "Xclu", .exclusion },
    .{ "blendSubtraction", .subtract }, .{ "blendDivide", .divide },       .{ "H   ", .hue },                   .{ "Strt", .saturation },
    .{ "Clr ", .color },                .{ "Lmns", .luminosity },
});

fn modeOf(o: Object, key: []const u8) Mode {
    return mode_names.get(o.choice(key)) orelse .normal;
}

pub const Effects = struct { style: ?Style = null, lost: bool = false, changed: bool = false };

/// Reads the effects of a layer. `angle` is the light that all layers of the file share.
pub fn readStyle(arena: Allocator, b: []const u8, angle: f32, k: *Converter) Error!Effects {
    if (b.len < 4) return error.BadFile;
    const o = try descriptor.read(arena, b[4..], null);
    var out: Effects = .{};
    if (!o.yes("masterFXSwitch", true)) return out;
    var s: Style = .{};
    const one = struct {
        o: Object,
        e: *Effects,
        /// The first enabled effect of a kind. Newer files can have several.
        fn get(f: @This(), key: []const u8, multi: []const u8) ?Object {
            var found: ?Object = null;
            for (f.o.list(multi)) |v| if (v == .object and v.object.yes("enab", true) and v.object.yes("present", true)) {
                if (found != null) f.e.lost = true else found = v.object;
            };
            if (found != null) return found;
            const v = f.o.object(key) orelse return null;
            return if (v.yes("enab", true)) v else null;
        }
    }{ .o = o, .e = &out };
    const light = struct {
        fn f(e: Object, all: f32) f32 {
            return if (e.yes("uglg", true)) all else @rem(num(e, "lagl", 120), 360);
        }
    }.f;
    const c = struct {
        fn f(e: Object, key: []const u8, to: *Converter) Color {
            return colorOf(e.object(key) orelse return .{ 0, 0, 0 }, to) orelse .{ 0, 0, 0 };
        }
    }.f;
    if (one.get("DrSh", "dropShadowMulti")) |e| s.shadow = .{ .color = c(e, "Clr ", k), .opacity = part(e, "Opct", 0.75), .angle = light(e, angle), .distance = lim(num(e, "Dstn", 5), 0, 500), .size = lim(num(e, "blur", 5), 0, 250), .mode = modeOf(e, "Md  ") };
    if (one.get("IrSh", "innerShadowMulti")) |e| s.inner_shadow = .{ .color = c(e, "Clr ", k), .opacity = part(e, "Opct", 0.75), .angle = light(e, angle), .distance = lim(num(e, "Dstn", 5), 0, 500), .size = lim(num(e, "blur", 5), 0, 250), .mode = modeOf(e, "Md  ") };
    if (one.get("OrGl", "")) |e| {
        if (e.object("Clr ") == null) out.changed = true;
        s.glow = .{ .color = if (e.object("Clr ") == null) (if (fadeOf(e, k)) |f| f.color else .{ 255, 255, 190 }) else c(e, "Clr ", k), .opacity = part(e, "Opct", 0.75), .size = lim(num(e, "blur", 5), 0, 250), .mode = modeOf(e, "Md  ") };
    }
    if (one.get("IrGl", "")) |e| {
        if (e.object("Clr ") == null or std.mem.eql(u8, e.choice("glwS"), "SrcC")) out.changed = true;
        s.inner_glow = .{ .color = if (e.object("Clr ") == null) (if (fadeOf(e, k)) |f| f.color else .{ 255, 255, 190 }) else c(e, "Clr ", k), .opacity = part(e, "Opct", 0.75), .size = lim(num(e, "blur", 5), 0, 250), .mode = modeOf(e, "Md  ") };
    }
    if (one.get("SoFi", "solidFillMulti")) |e| s.overlay = .{ .color = c(e, "Clr ", k), .opacity = part(e, "Opct", 1), .mode = modeOf(e, "Md  ") };
    if (one.get("GrFl", "gradientFillMulti")) |e| {
        if (fadeOf(e, k)) |f| {
            const all = part(e, "Opct", 1);
            s.gradient = .{ .color = f.color, .end = f.end, .opacity = f.opacity * all, .end_opacity = f.end_opacity * all, .angle = @rem(f.angle, 360), .radial = f.radial, .mode = modeOf(e, "Md  ") };
            if (f.many or num(e, "Scl ", 100) != 100) out.changed = true;
        } else out.lost = true;
    }
    if (one.get("FrFX", "frameFXMulti")) |e| {
        const at = e.choice("Styl");
        const kind = e.choice("PntT");
        if (kind.len > 0 and !std.mem.eql(u8, kind, "SClr")) out.changed = true;
        const color = if (e.object("Clr ") != null) c(e, "Clr ", k) else if (fadeOf(e, k)) |f| f.color else Color{ 0, 0, 0 };
        s.stroke = .{ .color = color, .opacity = part(e, "Opct", 1), .width = lim(num(e, "Sz  ", 3), 0, 100), .position = if (std.mem.eql(u8, at, "InsF")) .inside else if (std.mem.eql(u8, at, "CtrF")) .center else .outside, .mode = modeOf(e, "Md  ") };
    }
    if (one.get("ebbl", "")) |e| {
        const inner = std.mem.eql(u8, e.choice("bvlS"), "InrB") or e.choice("bvlS").len == 0;
        if (!inner) out.changed = true;
        const depth = lim(num(e, "srgR", 100) / 100, 0, 10);
        const down = std.mem.eql(u8, e.choice("bvlD"), "Out ");
        const from = light(e, angle);
        s.bevel = .{
            .size = lim(num(e, "blur", 5), 1, 250),
            .soft = lim(num(e, "Sftn", 0), 0, 100),
            .strength = depth,
            .angle = if (down) @rem(from + 180, 360) else from,
            .light = c(e, "hglC", k),
            .light_opacity = part(e, "hglO", 0.75),
            .light_mode = modeOf(e, "hglM"),
            .shade = c(e, "sdwC", k),
            .shade_opacity = part(e, "sdwO", 0.75),
            .shade_mode = modeOf(e, "sdwM"),
        };
    }
    if (one.get("patternFill", "") != null or one.get("ChFX", "") != null) out.lost = true;
    if (std.meta.eql(s, Style{})) return out;
    if (!s.valid()) return error.BadFile;
    out.style = s;
    return out;
}

// Fills and shapes.

pub const Filled = struct { cover: ?source.Cover = null, fade: ?Fade = null };

/// Reads the settings of a fill layer for an image of this size. Null for patterns, and for gradients of kinds
/// that are not known here.
pub fn readFill(arena: Allocator, key: []const u8, b: []const u8, w: f32, h: f32, k: *Converter) Error!?Filled {
    const o = try descriptor.read(arena, b, null);
    if (std.mem.eql(u8, key, "SoCo")) return .{ .cover = .{ .color = colorOf(o.object("Clr ") orelse return null, k) orelse return null } };
    if (!std.mem.eql(u8, key, "GdFl")) return null;
    const f = fadeOf(o, k) orelse return null;
    if (f.many or num(o, "Scl ", 100) != 100 or o.object("Ofst") != null and (num(o.object("Ofst").?, "Hrzn", 0) != 0 or num(o.object("Ofst").?, "Vrtc", 0) != 0)) return null;
    // Across the image in the given direction, or from its middle outwards.
    const a = f.angle / 180 * std.math.pi;
    const d = [2]f32{ @cos(a), -@sin(a) };
    const far = (@abs(d[0]) * w + @abs(d[1]) * h) / 2;
    const mid = [2]f32{ w / 2, h / 2 };
    return .{ .fade = f, .cover = .{
        .kind = .gradient,
        .color = f.color,
        .end = f.end,
        .opacity = f.opacity,
        .end_opacity = f.end_opacity,
        .radial = f.radial,
        .from = if (f.radial) mid else .{ mid[0] - d[0] * far, mid[1] - d[1] * far },
        .to = .{ mid[0] + d[0] * far, mid[1] + d[1] * far },
    } };
}

/// The outlines in a vector mask, for an image of this size. Null when there are none, or when the area outside
/// of them is meant. Where they are cut out of everything, the image itself is the first one.
pub fn readPath(arena: Allocator, b: []const u8, w: f32, h: f32) Error!?[]const vector.Outline {
    var r: Bytes = .{ .b = b };
    if (try r.int(u32) != 3) return error.BadFile;
    // Inverted, or turned off.
    if (try r.int(u32) & 5 != 0) return null;
    var out: std.ArrayList(vector.Outline) = .empty;
    var nodes: std.ArrayList(vector.Node) = .empty;
    var left: usize = 0;
    var total: usize = 0;
    var full = false;
    while (r.b.len - r.i >= 26) {
        const next = r.i + 26;
        const kind = try r.int(u16);
        switch (kind) {
            0, 3 => {
                if (left > 0) return error.BadFile;
                left = try r.int(u16);
                const op = try r.int(i16);
                if (left == 0) {
                    r.i = next;
                    continue;
                }
                total += left;
                if (total > vector.max_nodes) return null;
                if (out.items.len == 0 and (op == 2 or full)) try out.append(arena, .{ .closed = true, .nodes = try arena.dupe(vector.Node, &.{ .{ 0, 0, 0, 0, 0, 0 }, .{ w, 0, 0, 0, 0, 0 }, .{ w, h, 0, 0, 0, 0 }, .{ 0, h, 0, 0, 0, 0 } }) });
                nodes = .empty;
                try out.append(arena, .{ .closed = kind == 0, .nodes = &.{}, .op = if (out.items.len == 0) .add else switch (op) {
                    0 => .exclude,
                    2 => .subtract,
                    3 => .intersect,
                    -1 => .same,
                    else => .add,
                } });
            },
            1, 2, 4, 5 => {
                if (left == 0) return error.BadFile;
                left -= 1;
                var v: [6]f32 = undefined;
                for (&v, 0..) |*x, i| x.* = @as(f32, @floatFromInt(try r.int(i32))) / (1 << 24) * (if (i % 2 == 0) h else w);
                try nodes.append(arena, .{ v[3], v[2], v[1] - v[3], v[0] - v[2], v[5] - v[3], v[4] - v[2] });
                out.items[out.items.len - 1].nodes = nodes.items;
            },
            8 => full = try r.int(u16) == 1,
            else => {},
        }
        r.i = next;
    }
    if (left > 0) return error.BadFile;
    return if (out.items.len > 0 and vector.valid(out.items)) out.items else null;
}

/// Adds the line around a shape. Returns false when not all of it can be shown.
pub fn readStroke(arena: Allocator, b: []const u8, s: *source.Shape, k: *Converter) Error!bool {
    const o = try descriptor.read(arena, b, null);
    if (!o.yes("fillEnabled", true)) {
        s.fill = null;
        s.fade = null;
    }
    if (!o.yes("strokeEnabled", false)) return true;
    const content = o.object("strokeStyleContent") orelse return false;
    const paint = colorOf(content.object("Clr ") orelse return false, k) orelse return false;
    const width = num(o, "strokeStyleLineWidth", 1);
    if (!(width > 0 and width <= 2000)) return width == 0;
    s.stroke = paint;
    s.stroke_width = width;
    const at = o.choice("strokeStyleLineAlignment");
    s.position = if (std.mem.eql(u8, at, "strokeStyleAlignInside")) .inside else if (std.mem.eql(u8, at, "strokeStyleAlignOutside")) .outside else .center;
    const cap = o.choice("strokeStyleLineCapType");
    s.cap = if (std.mem.eql(u8, cap, "strokeStyleRoundCap")) .round else if (std.mem.eql(u8, cap, "strokeStyleSquareCap")) .square else .butt;
    const join = o.choice("strokeStyleLineJoinType");
    s.join = if (std.mem.eql(u8, join, "strokeStyleRoundJoin")) .round else if (std.mem.eql(u8, join, "strokeStyleBevelJoin")) .bevel else .miter;
    // Dashes are multiples of the width.
    const dashes = o.list("strokeStyleLineDashSet");
    if (dashes.len >= 2) for (&s.dash, dashes[0..2]) |*d, v| {
        d.* = lim(switch (v) {
            .measure => |m| @as(f32, @floatCast(std.math.clamp(m.value, 0, 1e5))),
            .number => |m| @as(f32, @floatCast(std.math.clamp(m, 0, 1e5))),
            else => 0,
        } * width, 0, 32768);
    };
    return dashes.len <= 2 and part(o, "strokeStyleOpacity", 1) == 1;
}

// Text.

pub const Typed = struct { source: source.Source, font: bool };

/// Reads the text of a layer. The texts belong to the arena. Null when it cannot be edited here: when it is
/// warped, or runs from top to bottom.
pub fn readText(arena: Allocator, b: []const u8, to: *Converter) Error!?Typed {
    var r: Bytes = .{ .b = b };
    if (try r.int(u16) != 1) return error.BadFile;
    var m: [6]f64 = undefined;
    for (&m) |*v| {
        v.* = @bitCast(try r.int(u64));
        if (!(@abs(v.*) < 1e5)) return error.BadFile;
    }
    _ = try r.int(u16);
    var used: usize = 0;
    const o = try descriptor.read(arena, b[r.i..], &used);
    try r.skip(used + 2);
    if (descriptor.read(arena, b[r.i..], null)) |warp| {
        const style = warp.choice("warpStyle");
        if (style.len > 0 and !std.mem.eql(u8, style, "warpNone")) return null;
    } else |e| if (e == error.OutOfMemory) return e;
    if (std.mem.eql(u8, o.choice("Ornt"), "Vrtc")) return null;
    const raw = switch (o.get("EngineData") orelse return null) {
        .raw => |v| v,
        else => return null,
    };
    const e = try descriptor.words(arena, raw);
    const engine = e.object("EngineDict") orelse return null;
    const resources = e.object("ResourceDict") orelse return null;
    const editor = engine.object("Editor") orelse return null;
    const text = try std.mem.replaceOwned(u8, arena, editor.text("Text") orelse return null, "\r", "\n");
    // Breaks within a paragraph.
    for (text) |*c| if (c.* == 3) {
        c.* = '\n';
    };
    const shown = std.mem.trimEnd(u8, text, "\n");
    if (shown.len == 0) return null;

    var t: letters.Text = .{ .text = shown, .font = "", .size = 12 };
    const fonts = resources.list("FontSet");
    var known = true;
    const runs = engine.object("StyleRun") orelse return null;
    const all = runs.list("RunArray");
    const lengths = runs.list("RunLengthArray");
    if (all.len == 0 or all.len != lengths.len) return null;
    const count: u32 = @intCast(std.unicode.utf8CountCodepoints(shown) catch return null);
    var spans: std.ArrayList(letters.Span) = .empty;
    var at: u32 = 0;
    var chars = (std.unicode.Utf8View.init(shown) catch return null).iterator();
    for (all, lengths, 0..) |v, n, i| {
        const data = if (v == .object) (if (v.object.object("StyleSheet")) |s| s.object("StyleSheetData") orelse Object{} else Object{}) else return null;
        var size = std.math.clamp(num(data, "FontSize", 12), 1, 4000);
        const name = blk: {
            const k = data.number("Font") orelse 0;
            if (!(k >= 0 and k < @as(f64, @floatFromInt(fonts.len)))) break :blk "Unknown";
            const f = fonts[@intFromFloat(k)];
            const s = if (f == .object) f.object.text("Name") orelse "" else "";
            if (s.len == 0 or s.len > 255) break :blk "Unknown";
            if (font.find(s)) |have| break :blk have.name;
            known = false;
            break :blk s;
        };
        size = @round(size * 100) / 100;
        const values = (data.object("FillColor") orelse Object{}).list("Values");
        var c: Color = .{ 0, 0, 0 };
        // How solid it is comes first.
        if (values.len == 2 or values.len == 4 or values.len == 5) {
            var in: [4]f32 = @splat(0);
            for (in[0 .. values.len - 1], values[1..]) |*x, d| x.* = if (d == .number) unit(@floatCast(std.math.clamp(d.number, 0, 1))) else 0;
            c = bytes(to.one(switch (values.len) {
                2 => .gray,
                4 => .rgb,
                else => .cmyk,
            }, in));
        }
        // Lengths count the halves of UTF-16.
        const from = at;
        var halves: f64 = 0;
        const most = if (n == .number) n.number else 0;
        while (halves < most) {
            const p = chars.nextCodepoint() orelse break;
            halves += if (p > 0xffff) 2 else 1;
            at += 1;
        }
        if (i == 0) {
            t.font = name;
            t.size = size;
            t.color = c;
            t.spacing = lim(num(data, "Tracking", 0) / 1000 * size, -1000, 1000);
            if (!data.yes("AutoLeading", true)) t.line_height = lim(num(data, "Leading", size * 1.2) / size, 0.1, 10);
            t.kerning = data.yes("AutoKerning", true);
            t.ligatures = data.yes("Ligatures", true);
        } else if (at > from) {
            const s: letters.Span = .{
                .from = from,
                .to = @min(at, count),
                .font = if (std.mem.eql(u8, name, t.font)) null else name,
                .size = if (size == t.size) null else size,
                .color = if (std.meta.eql(c, t.color)) null else c,
            };
            if (s.font != null or s.size != null or s.color != null) try spans.append(arena, s);
        }
    }
    t.styles = spans.items;
    if (engine.object("ParagraphRun")) |p| {
        const list = p.list("RunArray");
        if (list.len > 0 and list[0] == .object) {
            const q = if (list[0].object.object("ParagraphSheet")) |s| s.object("Properties") orelse Object{} else Object{};
            t.alignment = switch (@as(i32, @intFromFloat(num(q, "Justification", 0)))) {
                0 => .left,
                1 => .right,
                2 => .center,
                else => .justify,
            };
            t.indent = lim(num(q, "FirstLineIndent", 0), -4000, 4000);
            t.before = lim(num(q, "SpaceBefore", 0), 0, 4000);
            t.after = lim(num(q, "SpaceAfter", 0), 0, 4000);
        }
    }
    // Text at a point stands on it. Here, lines hang from the origin.
    const ascent: f64 = if (font.find(t.font)) |f| f.ascent / f.units else 0.9;
    var shift = [2]f64{ 0, -ascent * t.size };
    if (engine.object("Rendered")) |v| if (v.object("Shapes")) |s| for (s.list("Children")) |child| {
        if (child != .object or (child.object.number("ShapeType") orelse 0) != 1) continue;
        const cookie = (child.object.object("Cookie") orelse continue).object("Photoshop") orelse continue;
        const box = cookie.list("BoxBounds");
        if (box.len != 4) continue;
        var v4: [4]f64 = undefined;
        for (&v4, box) |*x, y| x.* = if (y == .number) std.math.clamp(y.number, -1e5, 1e5) else 0;
        if (v4[2] - v4[0] < 1 or v4[2] - v4[0] > 16384) continue;
        t.width = @floatCast(v4[2] - v4[0]);
        shift = .{ v4[0], v4[1] };
    };
    // A plain change of size goes into the size of the letters.
    const k = std.math.hypot(m[0], m[1]);
    if (k > 1e-6 and @abs(m[0] - m[3]) < 1e-6 * k and @abs(m[1] + m[2]) < 1e-6 * k and t.size * k >= 1 and t.size * k <= 4000) {
        const s: f32 = @floatCast(k);
        t.size *= s;
        t.spacing *= s;
        t.width *= s;
        t.indent *= s;
        t.before *= s;
        t.after *= s;
        for (spans.items) |*v| if (v.size) |*z| {
            z.* = std.math.clamp(z.* * s, 1, 4000);
        };
        for (&shift) |*v| v.* *= k;
        for (m[0..4]) |*v| v.* /= k;
    }
    const out: source.Source = .{
        .matrix = .{ .a = m[0], .b = m[1], .c = m[2], .d = m[3], .e = m[4] + m[0] * shift[0] + m[2] * shift[1], .f = m[5] + m[1] * shift[0] + m[3] * shift[1] },
        .what = .{ .text = t },
    };
    return if (out.valid()) .{ .source = out, .font = known } else null;
}
