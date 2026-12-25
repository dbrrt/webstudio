//! Filters that bend an image: where each new pixel comes from.
const std = @import("std");
const tile = @import("tile.zig");
const Rect = tile.Rect;

const tau = std.math.tau;
const quarter: f32 = tau / 4.0;
const V2 = @Vector(2, f32);

fn sine(turns: f32) f32 {
    return @sin(turns * tau);
}

/// Returns the point to read for the point (x, y), or null where nothing changes. `frame` is the area that the
/// effect fills. Whole numbers lie between pixels.
pub fn from(comptime kind: anytype, v: anytype, frame: Rect, x: f32, y: f32) ?V2 {
    const half: V2 = .{ @as(f32, @floatFromInt(frame.w)) / 2, @as(f32, @floatFromInt(frame.h)) / 2 };
    const middle: V2 = .{ @as(f32, @floatFromInt(frame.x)) + half[0], @as(f32, @floatFromInt(frame.y)) + half[1] };
    const p: V2 = .{ x, y };
    const d = p - middle;
    // 1 at the edge of the ellipse that fills the frame.
    const u = d / half;
    const far = @sqrt(u[0] * u[0] + u[1] * u[1]);
    switch (kind) {
        .twirl => {
            const r = far * 100 / v.radius;
            if (r >= 1 or v.angle == 0) return null;
            const a = std.math.degreesToRadians(v.angle) * (1 - r) * (1 - r);
            // Positive angles turn clockwise, so pixels come from the other side.
            return middle + V2{ d[0] * @cos(a) + d[1] * @sin(a), d[1] * @cos(a) - d[0] * @sin(a) };
        },
        .pinch => {
            if (far >= 1 or far == 0 or v.amount == 0) return null;
            return middle + d * @as(V2, @splat(std.math.pow(f32, @sin(far * quarter), -v.amount / 100 * 0.75)));
        },
        .spherize => {
            if (far >= 1 or far == 0 or v.amount == 0) return null;
            const s = @abs(v.amount) / 100;
            const ball = if (v.amount > 0) std.math.asin(far) / (quarter) / far else @sin(far * quarter) / far;
            return middle + d * @as(V2, @splat(1 + (ball - 1) * s));
        },
        .wave => {
            if (v.height == 0) return null;
            const a = std.math.degreesToRadians(v.angle);
            const along: V2 = .{ @cos(a), -@sin(a) };
            const across: V2 = .{ along[1], -along[0] };
            const at = d[0] * along[0] + d[1] * along[1];
            return p + across * @as(V2, @splat(v.height * sine(at / v.length + v.phase / 360)));
        },
        .ripple => {
            const r = @sqrt(d[0] * d[0] + d[1] * d[1]);
            if (v.height == 0 or r == 0 or far >= 1) return null;
            // Fades toward the edge, and near the middle, where circles are too small for it.
            const push = v.height * (1 - far) * sine(r / v.length) * @min(1, r / v.length);
            return p + d * @as(V2, @splat(push / r));
        },
        .polar => {
            const w = half * @as(V2, @splat(2));
            const start = middle - half;
            if (v.way == .wrap) {
                // The left edge points up, and the rest follows clockwise.
                const turn = std.math.atan2(u[0], -u[1]) / tau;
                return start + V2{ (turn - @floor(turn)) * w[0], @min(1, far) * w[1] };
            }
            const q = (p - start) / w;
            return middle + half * V2{ @sin(q[0] * tau), -@cos(q[0] * tau) } * @as(V2, @splat(q[1]));
        },
        .lens => {
            if (v.bend == 0) return null;
            const k = v.bend / 100;
            const r = far * far / 2; // 1 in the corners
            // Corners never come from outside.
            return middle + d * @as(V2, @splat(if (k > 0) (1 + k * r) / (1 + k) else 1 + k * r * 0.5));
        },
        else => comptime unreachable,
    }
}

/// How much light a corner loses, or gains when `amount` in percent is negative.
pub fn vignette(amount: f32, frame: Rect, x: f32, y: f32) f32 {
    const u = (x - @as(f32, @floatFromInt(frame.x))) / @as(f32, @floatFromInt(frame.w)) * 2 - 1;
    const w = (y - @as(f32, @floatFromInt(frame.y))) / @as(f32, @floatFromInt(frame.h)) * 2 - 1;
    const r = (u * u + w * w) / 2;
    return 1 - amount / 100 * r * @min(1, r * 1.5);
}

fn hash(x: i32, y: i32, seed: u32) u64 {
    return std.hash.int((@as(u64, seed) << 32) ^ (@as(u64, @as(u32, @bitCast(x))) *% 0x9e3779b97f4a7c15) ^ (@as(u64, @as(u32, @bitCast(y))) *% 0xc2b2ae3d27d4eb4f));
}

/// An even random value in 0..1 for a position.
pub fn random(x: i32, y: i32, seed: u32) f32 {
    return @as(f32, @floatFromInt(hash(x, y, seed) >> 48)) / 65536;
}

/// Smooth noise around 0, with about one bump per unit.
fn smooth(x: f32, y: f32, seed: u32) f32 {
    const ix: i32 = @intFromFloat(@floor(x));
    const iy: i32 = @intFromFloat(@floor(y));
    const f: V2 = .{ x - @floor(x), y - @floor(y) };
    var g: [4]f32 = undefined;
    for (&g, 0..) |*o, i| {
        const cx: i32 = @intCast(i & 1);
        const cy: i32 = @intCast(i >> 1);
        const a = random(ix + cx, iy + cy, seed) * tau;
        o.* = @cos(a) * (f[0] - @as(f32, @floatFromInt(cx))) + @sin(a) * (f[1] - @as(f32, @floatFromInt(cy)));
    }
    const k = f * f * f * (f * (f * @as(V2, @splat(6)) - @as(V2, @splat(15))) + @as(V2, @splat(10)));
    const top = g[0] + (g[1] - g[0]) * k[0];
    const low = g[2] + (g[3] - g[2]) * k[0];
    return top + (low - top) * k[1];
}

/// Clouds or ridges in 0..1. `detail` layers of noise each add half as much at half the size.
pub fn clouds(x: f32, y: f32, detail: i32, ridges: bool, seed: u32) f32 {
    var sum: f32 = 0;
    var part: f32 = 1;
    var size: f32 = 1;
    for (0..@intCast(detail)) |i| {
        const n = smooth(x * size, y * size, seed +% @as(u32, @intCast(i)) *% 7919);
        sum += part * if (ridges) 1 - 4 * @abs(n) else n * 1.6;
        part /= 2;
        size *= 2;
    }
    return std.math.clamp(0.5 + sum / 2, 0, 1);
}

/// How much of a pixel a round dot covers, so that dots cover the share `ink` of the area. `x` and `y` count
/// dots, and `size` is the distance between them in pixels.
pub fn dot(x: f32, y: f32, size: f32, ink: f32) f32 {
    // Above one half, round holes between the dots are easier to keep exact.
    const holes = ink > 0.5;
    const shift: f32 = if (holes) 0 else 0.5;
    const u = x + shift - @floor(x + shift) - 0.5;
    const w = y + shift - @floor(y + shift) - 0.5;
    const radius = @sqrt(@max(0, if (holes) 1 - ink else ink) * 2 / tau);
    if (radius * size < 0.3) return ink; // too small to draw
    const inside = std.math.clamp((radius - @sqrt(u * u + w * w)) * size + 0.5, 0, 1);
    return if (holes) 1 - inside else inside;
}

/// The order in which the pixels of an 8 × 8 square light up, in 0..1.
pub fn order(x: i32, y: i32) f32 {
    var v: u32 = 0;
    const a: u32 = @intCast(@mod(x, 8));
    const b: u32 = @intCast(@mod(y, 8));
    for (0..3) |i| {
        const bit: u5 = @intCast(i);
        const p = a >> bit & 1;
        const q = b >> bit & 1;
        v = v << 2 | ((p ^ q) << 1 | q);
    }
    return (@as(f32, @floatFromInt(v)) + 0.5) / 64;
}
