//! Selections that follow what is in the image: colors, edges, subjects and hair.
const std = @import("std");
const Allocator = std.mem.Allocator;
const composite = @import("composite.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const select = @import("select.zig");
const tile = @import("tile.zig");

/// What is visible in an area, with premultiplied color, so that transparent pixels are all the same.
fn look(gpa: Allocator, d: *const Document, r: tile.Rect) ![][4]u8 {
    const px = try gpa.alloc([4]u8, @as(usize, @intCast(r.w)) * @as(usize, @intCast(r.h)));
    errdefer gpa.free(px);
    try composite.render(gpa, d, r, std.mem.sliceAsBytes(px));
    for (px) |*q| {
        if (q[3] == 255) continue;
        for (q[0..3]) |*v| v.* = @intCast((@as(u32, v.*) * q[3] + 127) / 255);
    }
    return px;
}

/// The largest difference in one channel.
fn apart(a: [4]u8, b: [4]u8) u8 {
    var m: u8 = 0;
    for (a, b) |x, y| m = @max(m, if (x > y) x - y else y - x);
    return m;
}

fn smooth(v: f32) f32 {
    const x = std.math.clamp(v, 0, 1);
    return x * x * (3 - 2 * x);
}

pub const Hue = struct {
    /// In degrees, as in the hue adjustment.
    hue: f32,
    /// How far hues can be from it on both sides together, and how far beyond that they are chosen in part.
    width: f32 = 40,
    softness: f32 = 15,
    combine: select.Combine = .replace,

    pub fn find(p: *const Hue, gpa: Allocator, d: *const Document) ![]u8 {
        if (!(p.hue >= 0 and p.hue <= 360 and p.width >= 1 and p.width <= 360 and p.softness >= 0 and p.softness <= 180)) return error.InvalidParams;
        const px = try look(gpa, d, d.canvas());
        defer gpa.free(px);
        const out = try gpa.alloc(u8, px.len);
        for (out, px) |*o, q| {
            const c: @Vector(3, f32) = .{ @floatFromInt(q[0]), @floatFromInt(q[1]), @floatFromInt(q[2]) };
            const top = @reduce(.Max, c);
            const range = top - @reduce(.Min, c);
            // Grays have no hue, and in very dark colors it is mostly noise.
            const vivid = smooth((range / @max(top, 40) - 0.08) / 0.12);
            if (vivid == 0) {
                o.* = 0;
                continue;
            }
            const turn = 60 * (if (top == c[0]) @mod((c[1] - c[2]) / range, 6) else if (top == c[1]) (c[2] - c[0]) / range + 2 else (c[0] - c[1]) / range + 4);
            const far = @abs(@mod(turn - p.hue + 540, 360) - 180) - p.width / 2;
            o.* = @intFromFloat(@round(255 * vivid * smooth(1 - far / @max(p.softness, 0.01))));
        }
        return out;
    }
};

pub const Lightness = struct {
    /// In percent.
    from: f32 = 70,
    to: f32 = 100,
    softness: f32 = 20,
    combine: select.Combine = .replace,

    pub fn find(p: *const Lightness, gpa: Allocator, d: *const Document) ![]u8 {
        if (!(p.from >= 0 and p.from <= p.to and p.to <= 100 and p.softness >= 0 and p.softness <= 100)) return error.InvalidParams;
        const px = try gpa.alloc([4]u8, @as(usize, @intCast(d.w)) * @as(usize, @intCast(d.h)));
        defer gpa.free(px);
        try composite.render(gpa, d, d.canvas(), std.mem.sliceAsBytes(px));
        const out = try gpa.alloc(u8, px.len);
        const soft = @max(p.softness, 0.01);
        for (out, px) |*o, q| {
            const l = (0.299 * @as(f32, @floatFromInt(q[0])) + 0.587 * @as(f32, @floatFromInt(q[1])) + 0.114 * @as(f32, @floatFromInt(q[2]))) / 2.55;
            const k = smooth(1 - (p.from - l) / soft) * smooth(1 - (l - p.to) / soft);
            o.* = @intFromFloat(@round(k * @as(f32, @floatFromInt(q[3]))));
        }
        return out;
    }
};

/// Finds the way between two points that keeps to edges, along the lines between pixels. The end moves to
/// the strongest edge at most `snap` pixels away. The result starts at `from` and is a little smoothed.
pub fn trace(gpa: Allocator, d: *const Document, from: [2]f32, to: [2]f32, snap: f32) doc.Error![][2]f32 {
    for (from ++ to) |v| if (!(@abs(v) < 1e6)) return error.InvalidParams;
    if (!(snap >= 0 and snap <= 50)) return error.InvalidParams;
    const reach = 24;
    const most = 700;
    const canvas = d.canvas();
    const low: [2]i32 = .{ @intFromFloat(@floor(@min(from[0], to[0]))), @intFromFloat(@floor(@min(from[1], to[1]))) };
    const high: [2]i32 = .{ @intFromFloat(@ceil(@max(from[0], to[0]))), @intFromFloat(@ceil(@max(from[1], to[1]))) };
    const r = canvas.intersect(.{ .x = low[0] - reach, .y = low[1] - reach, .w = high[0] - low[0] + 2 * reach, .h = high[1] - low[1] + 2 * reach });
    // Far away, following edges would take long and mean little.
    if (r.empty() or r.w > most or r.h > most) return gpa.dupe([2]f32, &.{ from, to });
    const px = try look(gpa, d, r);
    defer gpa.free(px);
    const w: usize = @intCast(r.w);
    const h: usize = @intCast(r.h);
    // Corners of pixels, one more than there are pixels each way.
    const cw = w + 1;
    const n = cw * (h + 1);
    const Edges = struct {
        px: []const [4]u8,
        w: usize,
        h: usize,

        /// The contrast across the step from corner (x, y) to the right, or down.
        fn at(e: @This(), x: usize, y: usize, down: bool) u8 {
            if (down) {
                if (x == 0 or x >= e.w or y >= e.h) return 0;
                return apart(e.px[y * e.w + x - 1], e.px[y * e.w + x]);
            }
            if (y == 0 or y >= e.h or x >= e.w) return 0;
            return apart(e.px[(y - 1) * e.w + x], e.px[y * e.w + x]);
        }
    };
    const edges: Edges = .{ .px = px, .w = w, .h = h };
    var most_contrast: u8 = 24;
    for (0..h) |y| for (0..w) |x| {
        most_contrast = @max(most_contrast, edges.at(x, y, true), edges.at(x, y, false));
    };
    const corner = struct {
        fn f(p: [2]f32, area: tile.Rect) [2]usize {
            return .{
                @intFromFloat(std.math.clamp(@round(p[0] - @as(f32, @floatFromInt(area.x))), 0, @as(f32, @floatFromInt(area.w)))),
                @intFromFloat(std.math.clamp(@round(p[1] - @as(f32, @floatFromInt(area.y))), 0, @as(f32, @floatFromInt(area.h)))),
            };
        }
    }.f;
    const start = corner(from, r);
    var goal = corner(to, r);
    if (snap > 0) {
        var best: f32 = 0;
        const s: usize = @intFromFloat(@ceil(snap));
        const middle = goal;
        for (middle[1] -| s..@min(h, middle[1] + s) + 1) |y| for (middle[0] -| s..@min(w, middle[0] + s) + 1) |x| {
            const dx = @as(f32, @floatFromInt(x)) - @as(f32, @floatFromInt(middle[0]));
            const dy = @as(f32, @floatFromInt(y)) - @as(f32, @floatFromInt(middle[1]));
            const far = @sqrt(dx * dx + dy * dy);
            if (far > snap) continue;
            var sum: f32 = 0;
            for ([_]?u8{ edges.at(x, y, true), edges.at(x, y, false), if (y > 0) edges.at(x, y - 1, true) else null, if (x > 0) edges.at(x - 1, y, false) else null }) |v| sum += @floatFromInt(v orelse 0);
            const score = sum * (1 - 0.5 * far / (snap + 1));
            if (score > best) {
                best = score;
                goal = .{ x, y };
            }
        };
    }

    // Dijkstra with one list for each cost, because steps cost little and only whole numbers.
    const dearest = 40;
    const cost = try gpa.alloc(u32, n);
    defer gpa.free(cost);
    @memset(cost, std.math.maxInt(u32));
    const back = try gpa.alloc(u32, n);
    defer gpa.free(back);
    var lists: [dearest + 1]std.ArrayList(u32) = @splat(.empty);
    defer for (&lists) |*l| l.deinit(gpa);
    const first: u32 = @intCast(start[1] * cw + start[0]);
    const last: u32 = @intCast(goal[1] * cw + goal[0]);
    cost[first] = 0;
    back[first] = first;
    try lists[0].append(gpa, first);
    var now: u32 = 0;
    var idle: usize = 0;
    search: while (idle <= dearest) : (now += 1) {
        const list = &lists[now % lists.len];
        idle = if (list.items.len == 0) idle + 1 else 0;
        while (list.pop()) |at| {
            if (cost[at] != now) continue;
            if (at == last) break :search;
            const x = at % cw;
            const y = at / cw;
            for ([_]struct { bool, i64, usize, usize, bool }{
                .{ x < w, 1, x, y, false },
                .{ x > 0, -1, x -| 1, y, false },
                .{ y < h, @intCast(cw), x, y, true },
                .{ y > 0, -@as(i64, @intCast(cw)), x, y -| 1, true },
            }) |step| {
                if (!step[0]) continue;
                const k = 1 - @as(f32, @floatFromInt(edges.at(step[2], step[3], step[4]))) / @as(f32, @floatFromInt(most_contrast));
                const next: u32 = @intCast(@as(i64, at) + step[1]);
                const c = now + 1 + @as(u32, @intFromFloat(@round(k * k * (dearest - 1))));
                if (c >= cost[next]) continue;
                cost[next] = c;
                back[next] = at;
                try lists[c % lists.len].append(gpa, next);
            }
        }
    }
    var steps: std.ArrayList([2]f32) = .empty;
    defer steps.deinit(gpa);
    var at = last;
    while (true) {
        try steps.append(gpa, .{ @floatFromInt(@as(i32, @intCast(at % cw)) + r.x), @floatFromInt(@as(i32, @intCast(at / cw)) + r.y) });
        if (at == first) break;
        at = back[at];
    }
    std.mem.reverse([2]f32, steps.items);
    // Steps go along pixels only, so the average of a few of them is closer to a slanted edge.
    const out = try gpa.alloc([2]f32, steps.items.len);
    for (out, 0..) |*o, i| {
        const k: usize = @min(2, i, steps.items.len - 1 - i);
        var sum: [2]f32 = .{ 0, 0 };
        for (steps.items[i - k .. i + k + 1]) |p| for (&sum, p) |*a, b| {
            a.* += b;
        };
        for (o, sum) |*v, a| v.* = a / @as(f32, @floatFromInt(2 * k + 1));
    }
    return out;
}

pub const Quick = struct {
    /// Where the middle of the brush went.
    points: []const [2]f32,
    size: f32 = 30,
    /// How far colors can be from those under the brush.
    tolerance: u8 = 24,
    combine: select.Combine = .add,

    /// Colors with four bits for each channel.
    const cells = 1 << 12;

    fn cell(c: [4]u8) usize {
        return @as(usize, c[0] >> 4) << 8 | @as(usize, c[1] >> 4) << 4 | c[2] >> 4;
    }

    pub fn find(p: *const Quick, gpa: Allocator, d: *const Document) ![]u8 {
        if (p.points.len == 0 or !(p.size >= 1 and p.size <= 2000)) return error.InvalidParams;
        for (p.points) |q| for (q) |v| if (!(@abs(v) < 1e6)) return error.InvalidParams;
        const px = try look(gpa, d, d.canvas());
        defer gpa.free(px);
        const w: usize = @intCast(d.w);
        const out = try gpa.alloc(u8, px.len);
        errdefer gpa.free(out);
        @memset(out, 0);
        var known: [cells]bool = @splat(false);
        var stack: std.ArrayList(u32) = .empty;
        defer stack.deinit(gpa);
        for (p.points, 0..) |q, i| {
            // Points between two that are far apart count as well.
            const before = if (i == 0) q else p.points[i - 1];
            const long = std.math.hypot(q[0] - before[0], q[1] - before[1]);
            const parts: usize = @intFromFloat(@max(1, @ceil(long / @max(1, p.size / 4))));
            for (1..parts + 1) |k| {
                const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(parts));
                try p.seed(gpa, d, px, .{ before[0] + (q[0] - before[0]) * t, before[1] + (q[1] - before[1]) * t }, &known, &stack);
            }
        }
        // Colors close to one that was seen.
        var near: [cells]bool = known;
        const span: i32 = p.tolerance / 32 + 1;
        for (0..cells) |i| {
            if (!known[i]) continue;
            var a = -span;
            while (a <= span) : (a += 1) {
                var b = -span;
                while (b <= span) : (b += 1) {
                    var c = -span;
                    while (c <= span) : (c += 1) {
                        const v = [3]i32{ @as(i32, @intCast(i >> 8)) + a, @as(i32, @intCast(i >> 4 & 15)) + b, @as(i32, @intCast(i & 15)) + c };
                        if (@min(v[0], v[1], v[2]) < 0 or @max(v[0], v[1], v[2]) > 15) continue;
                        near[@intCast(v[0] << 8 | v[1] << 4 | v[2])] = true;
                    }
                }
            }
        }
        for (stack.items) |at| out[at] = 255;
        while (stack.pop()) |at| {
            const x = at % w;
            const beside = [4]?usize{ if (x > 0) at - 1 else null, if (x + 1 < w) at + 1 else null, if (at >= w) at - w else null, if (at + w < px.len) at + w else null };
            for (beside) |b| {
                const next = b orelse continue;
                if (out[next] != 0 or !near[cell(px[next])] or apart(px[at], px[next]) > p.tolerance) continue;
                out[next] = 255;
                try stack.append(gpa, @intCast(next));
            }
        }
        return out;
    }

    /// Starts from the middle of the brush, and learns the colors under it that are like those there.
    fn seed(p: *const Quick, gpa: Allocator, d: *const Document, px: []const [4]u8, q: [2]f32, known: *[cells]bool, stack: *std.ArrayList(u32)) !void {
        if (!(q[0] >= 0 and q[1] >= 0 and q[0] < @as(f32, @floatFromInt(d.w)) and q[1] < @as(f32, @floatFromInt(d.h)))) return;
        const w: usize = @intCast(d.w);
        const at = @as(usize, @intFromFloat(q[1])) * w + @as(usize, @intFromFloat(q[0]));
        try stack.append(gpa, @intCast(at));
        known[cell(px[at])] = true;
        const half = p.size / 2;
        const r = d.canvas().intersect(.{ .x = @intFromFloat(@floor(q[0] - half)), .y = @intFromFloat(@floor(q[1] - half)), .w = @intFromFloat(@ceil(p.size) + 1), .h = @intFromFloat(@ceil(p.size) + 1) });
        for (0..@intCast(r.h)) |j| for (0..@intCast(r.w)) |i| {
            const y = @as(usize, @intCast(r.y)) + j;
            const x = @as(usize, @intCast(r.x)) + i;
            if (std.math.hypot(@as(f32, @floatFromInt(x)) + 0.5 - q[0], @as(f32, @floatFromInt(y)) + 0.5 - q[1]) > half) continue;
            const c = px[y * w + x];
            if (apart(c, px[at]) <= p.tolerance) known[cell(c)] = true;
        };
    }
};

const Color = @Vector(4, f32);

fn color(c: [4]u8) Color {
    return .{ @floatFromInt(c[0]), @floatFromInt(c[1]), @floatFromInt(c[2]), @floatFromInt(c[3]) };
}

fn dot(a: Color, b: Color) f32 {
    return @reduce(.Add, a * b);
}

/// Finds one thing in front of a background, by what differs from the colors along the edge of the image.
/// Nothing is downloaded and no model is involved, so this fails on busy backgrounds, and says so.
pub fn subject(gpa: Allocator, d: *const Document) doc.Error![]u8 {
    const px = try look(gpa, d, d.canvas());
    defer gpa.free(px);
    const W: usize = @intCast(d.w);
    const H: usize = @intCast(d.h);
    // The search runs on averages of blocks, which are also less noisy.
    const side = (@max(W, H) + 255) / 256 + 1;
    const w = (W + side - 1) / side;
    const h = (H + side - 1) / side;
    if (w < 8 or h < 8) return error.NoSubject;
    const small = try gpa.alloc(Color, w * h);
    defer gpa.free(small);
    for (0..h) |y| for (0..w) |x| {
        var sum: Color = @splat(0);
        const right = @min(W, (x + 1) * side);
        const bottom = @min(H, (y + 1) * side);
        for (y * side..bottom) |j| for (x * side..right) |i| {
            sum += color(px[j * W + i]);
        };
        small[y * w + x] = sum / @as(Color, @splat(@floatFromInt((bottom - y * side) * (right - x * side))));
    };

    var frame: std.ArrayList(Color) = .empty;
    defer frame.deinit(gpa);
    for (0..h) |y| for (0..w) |x| {
        if (x < 2 or y < 2 or x + 2 >= w or y + 2 >= h) try frame.append(gpa, small[y * w + x]);
    };
    // The background can have a few colors. Those that are rare on the edge may belong to the subject.
    const groups = 6;
    var means: [groups]Color = undefined;
    for (&means, 0..) |*m, i| m.* = frame.items[(2 * i + 1) * frame.items.len / (2 * groups)];
    var counts: [groups]f32 = undefined;
    var spread: [groups]f32 = undefined;
    for (0..10) |_| {
        var sums: [groups]Color = @splat(@as(Color, @splat(0)));
        counts = @splat(0);
        spread = @splat(0);
        for (frame.items) |c| {
            const i, const far = nearest(&means, c);
            sums[i] += c;
            counts[i] += 1;
            spread[i] += far;
        }
        for (&means, sums, counts) |*m, s, n| if (n > 0) {
            m.* = s / @as(Color, @splat(n));
        };
    }
    const all: f32 = @floatFromInt(frame.items.len);
    var usual: f32 = 0;
    for (&means, counts, spread) |*m, n, s| {
        usual += s / all;
        if (n < all * 0.06) m.* = @splat(1e6);
    }
    usual = @sqrt(usual);

    // The distance that splits best into two parts (Otsu, 1979).
    const far = try gpa.alloc(f32, w * h);
    defer gpa.free(far);
    var bins: [256]f32 = @splat(0);
    for (far, small) |*o, c| {
        o.* = @min(255, @sqrt(nearest(&means, c)[1]));
        bins[@intFromFloat(o.*)] += 1;
    }
    var total: f32 = 0;
    for (bins, 0..) |n, i| total += n * @as(f32, @floatFromInt(i));
    const n: f32 = @floatFromInt(w * h);
    var under: f32 = 0;
    var sum: f32 = 0;
    var best: f32 = 0;
    var limit: f32 = 0;
    var gap: f32 = 0;
    for (bins, 0..) |v, i| {
        under += v;
        sum += v * @as(f32, @floatFromInt(i));
        if (under == 0 or under == n) continue;
        const step = (total - sum) / (n - under) - sum / under;
        const score = under * (n - under) * step * step;
        // Between two groups that are far apart, every limit scores the same. The middle is safest.
        if (score > best) {
            best = score;
            limit = sum / under + step / 2;
            gap = step;
        }
    }
    if (gap < 18 or gap < 2.5 * usual) return error.NoSubject;

    const mask = try gpa.alloc(u8, w * h);
    defer gpa.free(mask);
    for (mask, far) |*m, v| m.* = if (v > limit) 1 else 0;
    var stack: std.ArrayList(u32) = .empty;
    defer stack.deinit(gpa);
    // The largest piece is the subject. Too many others mean that there is none.
    var largest: usize = 0;
    var pieces: usize = 0;
    var where: usize = 0;
    for (0..mask.len) |i| {
        if (mask[i] != 1) continue;
        const size = try flood(gpa, mask, w, i, 1, 2, &stack);
        pieces += size;
        if (size > largest) {
            largest = size;
            where = i;
        }
    }
    const part = @as(f32, @floatFromInt(largest)) / n;
    if (part < 0.005 or part > 0.9 or largest * 10 < pieces * 6) return error.NoSubject;
    _ = try flood(gpa, mask, w, where, 2, 3, &stack);
    var touching: f32 = 0;
    for (0..h) |y| for (0..w) |x| {
        if ((x < 2 or y < 2 or x + 2 >= w or y + 2 >= h) and mask[y * w + x] == 3) touching += 1;
    };
    if (touching > all * 0.45) return error.NoSubject;
    for (mask) |*m| m.* = if (m.* == 3) 1 else 0;
    // What the background does not reach from the edge of the image is a hole, and belongs to the subject.
    for (0..h) |y| for (0..w) |x| {
        if ((x == 0 or y == 0 or x + 1 == w or y + 1 == h) and mask[y * w + x] == 0) _ = try flood(gpa, mask, w, y * w + x, 0, 4, &stack);
    };
    for (mask) |*m| m.* = if (m.* == 4) 0 else 1;

    // Blocks along the outline are decided pixel by pixel.
    const out = try gpa.alloc(u8, W * H);
    errdefer gpa.free(out);
    for (0..h) |y| for (0..w) |x| {
        var inside: usize = 0;
        var seen: usize = 0;
        for (y -| 1..@min(h, y + 2)) |j| for (x -| 1..@min(w, x + 2)) |i| {
            inside += mask[j * w + i];
            seen += 1;
        };
        for (y * side..@min(H, (y + 1) * side)) |j| for (x * side..@min(W, (x + 1) * side)) |i| {
            out[j * W + i] = if (inside == 0) 0 else if (inside == seen or @sqrt(nearest(&means, color(px[j * W + i]))[1]) > limit) 255 else 0;
        };
    };
    try select.soften(gpa, out, W, H, 1);
    return out;
}

/// The closest of the colors, and the square of its distance.
fn nearest(means: []const Color, c: Color) struct { usize, f32 } {
    var at: usize = 0;
    var far = std.math.inf(f32);
    for (means, 0..) |m, i| {
        const v = dot(c - m, c - m);
        if (v < far) {
            far = v;
            at = i;
        }
    }
    return .{ at, far };
}

/// Turns the connected cells that are `from` into `to`, and counts them.
fn flood(gpa: Allocator, mask: []u8, w: usize, start: usize, from: u8, to: u8, stack: *std.ArrayList(u32)) !usize {
    mask[start] = to;
    try stack.append(gpa, @intCast(start));
    var n: usize = 0;
    while (stack.pop()) |at| {
        n += 1;
        const x = at % w;
        for ([4]?usize{ if (x > 0) at - 1 else null, if (x + 1 < w) at + 1 else null, if (at >= w) at - w else null, if (at + w < mask.len) at + w else null }) |b| {
            const next = b orelse continue;
            if (mask[next] != from) continue;
            mask[next] = to;
            try stack.append(gpa, @intCast(next));
        }
    }
    return n;
}

/// Finds out again how much of each pixel within `radius` of the edge is selected, by where its color lies
/// between the colors that surely are selected nearby and those that surely are not.
pub fn refine(gpa: Allocator, d: *const Document, buf: []u8, radius: f32) doc.Error!void {
    if (!(radius >= 1 and radius <= 100)) return error.InvalidParams;
    const inner = try gpa.dupe(u8, buf);
    defer gpa.free(inner);
    const outer = try gpa.dupe(u8, buf);
    defer gpa.free(outer);
    try select.offset(gpa, d, inner, -radius);
    try select.offset(gpa, d, outer, radius);
    const px = try look(gpa, d, d.canvas());
    defer gpa.free(px);
    const w: usize = @intCast(d.w);
    const h: usize = @intCast(d.h);
    const half: usize = @intFromFloat(@ceil(radius * 2));
    // For each column, the colors in the rows around the current one, and how many there are.
    const Sum = @Vector(5, u32);
    const Pair = [2]Sum;
    const columns = try gpa.alloc(Pair, w);
    defer gpa.free(columns);
    @memset(columns, @splat(@splat(0)));
    const kind = struct {
        /// 0 is surely selected, and 1 surely not.
        fn f(i: usize, a: []const u8, b: []const u8) ?usize {
            return if (a[i] == 255) 0 else if (b[i] == 0) 1 else null;
        }
        fn sum(c: [4]u8) Sum {
            return .{ c[0], c[1], c[2], c[3], 1 };
        }
    };
    for (0..h + half) |lead| {
        if (lead < h) for (columns, lead * w..) |*c, i| if (kind.f(i, inner, outer)) |k| {
            c[k] += kind.sum(px[i]);
        };
        if (lead > 2 * half) for (columns, (lead - 2 * half - 1) * w..) |*c, i| if (kind.f(i, inner, outer)) |k| {
            c[k] -= kind.sum(px[i]);
        };
        if (lead < half) continue;
        const y = lead - half;
        var sums: Pair = @splat(@splat(0));
        for (0..w + half) |ahead| {
            if (ahead < w) for (&sums, columns[ahead]) |*s, c| {
                s.* += c;
            };
            if (ahead > 2 * half) for (&sums, columns[ahead - 2 * half - 1]) |*s, c| {
                s.* -= c;
            };
            if (ahead < half) continue;
            const i = y * w + ahead - half;
            if (kind.f(i, inner, outer) != null or sums[0][4] == 0 or sums[1][4] == 0) continue;
            var means: [2]Color = undefined;
            for (&means, sums) |*m, s| {
                const count: Color = @splat(@floatFromInt(s[4]));
                m.* = Color{ @floatFromInt(s[0]), @floatFromInt(s[1]), @floatFromInt(s[2]), @floatFromInt(s[3]) } / count;
            }
            const line = means[0] - means[1];
            const long = dot(line, line);
            // Where both sides look the same, colors say nothing.
            if (long < 400) continue;
            const k = dot(color(px[i]) - means[1], line) / long;
            buf[i] = @intFromFloat(@round(255 * std.math.clamp((k - 0.03) / 0.94, 0, 1)));
        }
    }
}
