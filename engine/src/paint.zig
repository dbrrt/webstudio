//! Brush strokes, fills and other changes to stored pixels.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const blend = @import("blend.zig");
const filter = @import("filter.zig");
const heal = @import("heal.zig");
const random = @import("warp.zig").random;
const tips = @import("tips.zig");

/// `selection` is the one thing here that belongs to no layer.
pub const Target = enum { pixels, mask, filter_mask, selection };

/// What a stroke does. All but `paint` start from the layer's own pixels, and work on pixels only.
pub const Effect = enum { paint, clone, heal, dodge, burn, blur, sharpen, smudge, recolor, history, pattern, remove };

pub const Brush = struct {
    layer: u32,
    target: Target = .pixels,
    erase: bool = false,
    color: [3]u8 = .{ 0, 0, 0 },
    size: f32 = 20,
    hardness: f32 = 0.8,
    opacity: f32 = 1,
    pressure_size: bool = false,
    pressure_opacity: bool = false,
    effect: Effect = .paint,
    /// Where `clone` and `heal` take pixels from, relative to where they put them.
    offset: [2]i32 = .{ 0, 0 },
    /// Between dabs, as a part of the size.
    spacing: f32 = 0.08,
    /// How the tip is turned, counterclockwise in degrees, and its height as a part of its width.
    angle: f32 = 0,
    roundness: f32 = 1,
    /// How far dabs land beside the path, in sizes, and by how much they can be smaller.
    scatter: f32 = 0,
    vary: f32 = 0,
    seed: u32 = 0,
    /// How much each dab adds. Below 1 they build up, until the opacity is reached.
    flow: f32 = 1,
    /// Whether points in the same place add dabs.
    airbrush: bool = false,
    /// How much the brush lags behind, which makes it calmer.
    smooth: f32 = 0,
    /// The number of a tip in `tips`, or 0 for a round one.
    tip: u32 = 0,
    /// Hard pixels without soft edges.
    pencil: bool = false,
    /// Repeats the stroke on other sides of `center`, or `turns` times around it.
    mirror: enum { none, across, down, both, turn } = .none,
    turns: u32 = 6,
    center: [2]f32 = .{ 0, 0 },
    /// The state of the document that `history` brings back, by its number.
    past: u32 = 0,
    /// The number of a pattern in `tips`.
    pattern: u32 = 0,
    /// How far colors can be from `color` for `remove` to take them away.
    tolerance: u8 = 24,
    /// Takes `color` from where the stroke begins.
    pick: bool = false,

    fn in(v: f32, lo: f32, hi: f32) bool {
        return v >= lo and v <= hi; // false for NaN
    }

    pub fn valid(b: Brush) bool {
        if (b.effect != .paint and (b.erase or b.target != .pixels)) return false;
        for (b.offset) |v| if (@abs(@as(i64, v)) > 1 << 17) return false;
        if (!in(b.spacing, 0.01, 10) or !in(b.angle, -360, 360) or !in(b.roundness, 0.02, 1) or !in(b.scatter, 0, 10) or !in(b.vary, 0, 1)) return false;
        if (!in(b.flow, 0.01, 1) or !in(b.smooth, 0, 1) or b.turns < 2 or b.turns > max_copies) return false;
        for (b.center) |v| if (!in(v, -1e6, 1e6)) return false;
        if (b.effect == .pattern and tips.pattern(b.pattern) == null) return false;
        if (b.effect == .smudge and b.size > max_smudge) return false;
        if (b.tip != 0 and tips.find(b.tip) == null) return false;
        return b.size >= 1 and b.size <= 2000 and b.hardness >= 0 and b.hardness <= 1 and b.opacity >= 0 and b.opacity <= 1;
    }
};

/// Smudging keeps every pixel under the brush in memory.
pub const max_smudge = 500;
/// How often one stroke can repeat at once.
const max_copies = 16;

const Wide = @Vector(4, f32);

/// The plane an edit applies to, or the reason it cannot apply.
pub fn target(d: *Document, id: u32, which: Target) doc.Error!*Plane {
    if (which == .selection) {
        if (d.selection == null) d.selection = .{ .bpp = 1 };
        return &d.selection.?;
    }
    const n = try d.node(id);
    var at = id;
    while (at != 0) {
        const a = try d.node(at);
        if (!a.visible) return error.LayerHidden;
        if (a.locked) return error.LayerLocked;
        at = a.parent;
    }
    if (which == .mask) return if (n.mask) |*m| m else error.NoMask;
    if (which == .filter_mask) return if (n.filter_mask) |*m| m else error.NoMask;
    if (n.kind != .pixel) return error.NotPaintable;
    if (n.source != null) return error.Generated;
    if (n.lock_pixels) return error.PixelsLocked;
    return &n.pixels;
}

/// Whether an edit has to leave transparency alone. Fails when that is all it would change.
fn solid(d: *const Document, b: Brush) doc.Error!bool {
    if (b.target != .pixels or !(try d.node(b.layer)).lock_alpha) return false;
    if (b.erase or b.effect == .remove) return error.AlphaLocked;
    return true;
}

/// Puts the transparency of `old` back, in the area `r` of the layer.
pub fn keepAlpha(gpa: Allocator, p: *Plane, old: *const Plane, r: Rect) !void {
    var a: [tile.size * 4]u16 = undefined;
    var b: [tile.size * 4]u16 = undefined;
    var y = r.y;
    while (y < r.y + r.h) : (y += 1) {
        var x = r.x;
        while (x < r.x + r.w) {
            const w = @min(r.x + r.w - x, tile.size);
            const line: Rect = .{ .x = x, .y = y, .w = w, .h = 1 };
            x += w;
            const n: usize = @intCast(w * 4);
            p.readWide(line, b[0..n]);
            old.readWide(line, a[0..n]);
            var any = false;
            for (0..@intCast(w)) |i| {
                const was = a[i * 4 ..][0..4].*;
                const q = b[i * 4 ..][0..4];
                if (was[3] == q[3]) continue;
                any = true;
                // What was removed has no color any more.
                if (q[3] == 0 or was[3] == 0) q.* = was else q[3] = was[3];
            }
            if (any) try p.writeWide(gpa, line, b[0..n]);
        }
    }
}

/// Where the plane that an edit applies to starts in the document.
fn origin(d: *const Document, b: Brush) doc.Error![2]i32 {
    if (b.target == .selection) return .{ 0, 0 };
    const n = try d.node(b.layer);
    return .{ n.x, n.y };
}

fn gray(c: [3]u8) u8 {
    return @intCast((@as(u32, c[0]) * 299 + @as(u32, c[1]) * 587 + @as(u32, c[2]) * 114 + 500) / 1000);
}

/// The color as numbers in 0..255, with the gray of it first for planes that have only one value.
fn shaded(c: [3]f32, bpp: usize) [3]f32 {
    return if (bpp == 1) @splat((c[0] * 299 + c[1] * 587 + c[2] * 114) / 1000) else c;
}

fn whole(c: [3]u8, bpp: usize) [3]f32 {
    if (bpp == 1) return @splat(@floatFromInt(gray(c)));
    return .{ @floatFromInt(c[0]), @floatFromInt(c[1]), @floatFromInt(c[2]) };
}

/// Applies color, or erases, over `q` in proportion to `k`.
fn mix(q: []u16, color: [3]f32, erase: bool, k: f32) void {
    if (q.len == 1) {
        const b = tile.value(q[0]);
        const c: f32 = if (erase) 0 else color[0];
        q[0] = tile.stored(b + (c - b) * k);
        return;
    }
    const a = tile.value(q[3]) / 255;
    if (erase) {
        q[3] = tile.stored(a * (1 - k) * 255);
        return;
    }
    const oa = k + a * (1 - k);
    if (oa <= 0) return;
    // On its own, a color stays exactly what it is.
    for (q[0..3], color) |*o, c| o.* = tile.stored(if (a <= 0 or k >= 1) c else (c * k + tile.value(o.*) * a * (1 - k)) / oa);
    q[3] = tile.stored(oa * 255);
}

/// The same layer in an earlier state.
const Past = struct {
    pixels: Plane,
    /// From the layer's coordinates now to those it had then.
    shift: [2]i32,
};

pub const Stroke = struct {
    brush: Brush,
    base: Plane,
    past: ?Past = null,
    /// What each copy of a smudging brush carries along, with premultiplied color.
    carried: [max_copies]?[]Wide = @splat(null),
    /// How much of the brush has reached each document pixel. Overlapping dabs keep the maximum, so
    /// one stroke never exceeds its opacity.
    coverage: Plane = .{ .bpp = 1 },
    last: ?[3]f32 = null,
    /// Where the pointer is, while the brush lags behind.
    ahead: ?[3]f32 = null,
    /// Counts dabs, for what is random about them.
    dabs: i32 = 0,
    /// Distance still to travel before the next dab.
    gap: f32 = 0,

    /// `past` is the document in the state that the brush asks for.
    pub fn begin(gpa: Allocator, d: *Document, brush: Brush, past: ?*Document) !Stroke {
        if (!brush.valid()) return error.InvalidParams;
        const p = try target(d, brush.layer, brush.target);
        _ = try solid(d, brush);
        var s: Stroke = .{ .brush = brush, .base = try p.clone(gpa) };
        errdefer s.deinit(gpa);
        if (brush.effect == .history) {
            const o = past orelse return error.NotThen;
            const then = o.node(brush.layer) catch return error.NotThen;
            if (then.kind != .pixel or o.w != d.w or o.h != d.h) return error.NotThen;
            const n = try d.node(brush.layer);
            s.past = .{ .pixels = try then.pixels.clone(gpa), .shift = .{ n.x - then.x, n.y - then.y } };
        }
        return s;
    }

    pub fn deinit(s: *Stroke, gpa: Allocator) void {
        s.base.deinit(gpa);
        s.coverage.deinit(gpa);
        if (s.past) |*p| p.pixels.deinit(gpa);
        for (s.carried) |c| if (c) |v| gpa.free(v);
    }

    pub fn point(s: *Stroke, gpa: Allocator, d: *Document, x: f32, y: f32, pressure: f32) !void {
        if (!(@abs(x) < 1e6 and @abs(y) < 1e6)) return error.InvalidParams;
        const p = std.math.clamp(pressure, 0, 1);
        const l = s.last orelse {
            if (s.brush.pick) try s.pick(d, x, y);
            return s.travel(gpa, d, x, y, p);
        };
        s.ahead = .{ x, y, p };
        const k = 1 - 0.9 * s.brush.smooth;
        if (k == 1) return s.travel(gpa, d, x, y, p);
        try s.travel(gpa, d, l[0] + (x - l[0]) * k, l[1] + (y - l[1]) * k, l[2] + (p - l[2]) * k);
    }

    fn pick(s: *Stroke, d: *Document, x: f32, y: f32) !void {
        const n = try d.node(s.brush.layer);
        var c: [4]u8 = undefined;
        if (s.base.bpp != 4) return;
        s.base.read(.{ .x = @as(i32, @intFromFloat(@floor(x))) - n.x, .y = @as(i32, @intFromFloat(@floor(y))) - n.y, .w = 1, .h = 1 }, &c);
        // Where nothing is, there is no color to go by.
        if (c[3] == 0) s.brush.opacity = 0;
        s.brush.color = c[0..3].*;
    }

    fn travel(s: *Stroke, gpa: Allocator, d: *Document, x: f32, y: f32, p: f32) !void {
        var dirty: [max_copies]?Rect = @splat(null);
        if (s.last) |l| {
            const dx = x - l[0];
            const dy = y - l[1];
            const dist = @sqrt(dx * dx + dy * dy);
            var at = s.gap;
            while (at <= dist and dist > 0) {
                const t = at / dist;
                const q = l[2] + (p - l[2]) * t;
                try s.dab(gpa, d, l[0] + dx * t, l[1] + dy * t, q, &dirty);
                at += s.spacing(q);
            }
            s.gap = at - dist;
            if (dist == 0 and s.brush.airbrush) try s.dab(gpa, d, x, y, p, &dirty);
        } else {
            try s.dab(gpa, d, x, y, p, &dirty);
            s.gap = s.spacing(p);
        }
        s.last = .{ x, y, p };
        for (dirty) |r| try s.apply(gpa, d, r orelse continue);
    }

    pub fn label(s: *const Stroke) []const u8 {
        return switch (s.brush.effect) {
            .paint => if (s.brush.erase) "Erase" else "Paint",
            .clone => "Copy pixels",
            .heal => "Heal",
            .dodge => "Lighten",
            .burn => "Darken",
            .blur => "Blur",
            .sharpen => "Sharpen",
            .smudge => "Smudge",
            .recolor => "Replace color",
            .history => "Bring back",
            .pattern => "Paint pattern",
            .remove => "Erase color",
        };
    }

    /// What can only be done when the whole stroke is known.
    pub fn finish(s: *Stroke, gpa: Allocator, d: *Document) !void {
        if (s.brush.smooth > 0) if (s.ahead) |a| try s.travel(gpa, d, a[0], a[1], a[2]);
        if (s.brush.effect == .heal) try heal.apply(gpa, d, s);
    }

    fn diameter(s: *const Stroke, pressure: f32) f32 {
        return @max(1, if (s.brush.pressure_size) s.brush.size * pressure else s.brush.size);
    }

    fn spacing(s: *const Stroke, pressure: f32) f32 {
        return @max(0.5, s.diameter(pressure) * s.brush.spacing);
    }

    fn dab(s: *Stroke, gpa: Allocator, d: *Document, x0: f32, y0: f32, pressure: f32, dirty: *[max_copies]?Rect) !void {
        const b = &s.brush;
        const full = s.diameter(pressure);
        const size = @max(1, full * (1 - b.vary * random(s.dabs, 0, b.seed)));
        const stray = b.scatter * full * 2;
        var x = x0 + stray * (random(s.dabs, 1, b.seed) - 0.5);
        var y = y0 + stray * (random(s.dabs, 2, b.seed) - 0.5);
        s.dabs += 1;
        if (b.mirror == .none) return s.stamp(gpa, d, x, y, .{ 1, 1 }, 0, size, pressure, dirty, 0);
        // Steps that a float holds exactly on both sides, so that these are equal.
        // A pencil snaps to pixels before that, because what lies in between would go the same way on both.
        x = if (b.pencil) snapped(x, size) else @round(x * 64) / 64;
        y = if (b.pencil) snapped(y, size) else @round(y * 64) / 64;
        const c: [2]f32 = .{ @round(b.center[0] * 2) / 2, @round(b.center[1] * 2) / 2 };
        if (b.mirror == .turn) {
            for (0..b.turns) |i| {
                const a = std.math.tau * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(b.turns));
                try s.stamp(gpa, d, c[0] + (x - c[0]) * @cos(a) - (y - c[1]) * @sin(a), c[1] + (x - c[0]) * @sin(a) + (y - c[1]) * @cos(a), .{ 1, 1 }, a, size, pressure, dirty, i);
            }
            return;
        }
        for ([4][2]f32{ .{ 1, 1 }, .{ -1, 1 }, .{ 1, -1 }, .{ -1, -1 } }, 0..) |f, i| {
            if (f[0] < 0 and b.mirror == .down or f[1] < 0 and b.mirror == .across) continue;
            try s.stamp(gpa, d, if (f[0] < 0) 2 * c[0] - x else x, if (f[1] < 0) 2 * c[1] - y else y, f, 0, size, pressure, dirty, i);
        }
    }

    /// Where the middle of a tip has to be so that its edges lie between pixels.
    fn snapped(v: f32, size: f32) f32 {
        return if (@mod(@round(size), 2) == 1) @floor(v) + 0.5 else @round(v);
    }

    /// One mark of the tip, flipped where `flip` is -1 and then turned clockwise by `turn`.
    fn stamp(s: *Stroke, gpa: Allocator, d: *Document, x0: f32, y0: f32, flip: [2]f32, turn: f32, size: f32, pressure: f32, dirty: *[max_copies]?Rect, which: usize) !void {
        const b = &s.brush;
        const tip = if (b.tip == 0) null else tips.find(b.tip) orelse return error.InvalidParams;
        const strength: f32 = (if (b.pressure_opacity) pressure else 1) * b.flow;
        var x = x0;
        var y = y0;
        var radius = size / 2;
        if (b.pencil) {
            radius = @round(size) / 2;
            x = snapped(x, size);
            y = snapped(y, size);
        }
        // Pixels of the tip for each pixel here.
        var step: [2]f32 = .{ 1, 1 };
        if (tip) |q| {
            const side: f32 = @floatFromInt(@max(q.w, q.h));
            step = .{ side / (radius * 2), side / (radius * 2) / b.roundness };
            if (step[0] == 1 and step[1] == 1 and b.angle == 0 and turn == 0) {
                // At its own size, a tip is copied pixel by pixel.
                const w: f32 = @floatFromInt(q.w);
                const h: f32 = @floatFromInt(q.h);
                x = @round(x - w / 2) + w / 2;
                y = @round(y - h / 2) + h / 2;
            }
        }
        const reach = (if (tip != null) radius * std.math.sqrt2 else radius) + 1;
        const r = d.canvas().intersect(.{
            .x = @intFromFloat(@floor(x - reach)),
            .y = @intFromFloat(@floor(y - reach)),
            .w = @intFromFloat(@ceil(reach * 2) + 1),
            .h = @intFromFloat(@ceil(reach * 2) + 1),
        });
        if (r.empty()) return;
        const inner = radius * b.hardness;
        const angle = std.math.degreesToRadians(b.angle);
        const plain = tip == null and b.roundness == 1;
        const around = .{ .cos = @cos(angle), .sin = @sin(angle), .back_cos = @cos(turn), .back_sin = @sin(turn) };
        var ty = @divFloor(r.y, tile.size);
        while (ty * tile.size < r.y + r.h) : (ty += 1) {
            var tx = @divFloor(r.x, tile.size);
            while (tx * tile.size < r.x + r.w) : (tx += 1) {
                const t = try s.coverage.writable(gpa, .{ .x = tx, .y = ty });
                const c = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
                var py = c.y;
                while (py < c.y + c.h) : (py += 1) {
                    const fy = @as(f32, @floatFromInt(py)) + 0.5 - y;
                    const row: usize = @intCast((py - ty * tile.size) * tile.size);
                    var px = c.x;
                    while (px < c.x + c.w) : (px += 1) {
                        const fx = @as(f32, @floatFromInt(px)) + 0.5 - x;
                        var u = fx;
                        var v = fy;
                        if (!plain) {
                            if (turn != 0) {
                                u = fx * around.back_cos + fy * around.back_sin;
                                v = fy * around.back_cos - fx * around.back_sin;
                            }
                            const p = u * flip[0];
                            const q = v * flip[1];
                            u = p * around.cos - q * around.sin;
                            v = p * around.sin + q * around.cos;
                        }
                        const k = if (tip) |q| blk: {
                            const a = q.sample(u * step[0], v * step[1], step) / 255;
                            break :blk if (b.pencil) @round(a) else a;
                        } else shape(u, v, radius, inner, b.roundness, b.pencil);
                        if (k <= 0) continue;
                        const o = &t.data[row + @as(usize, @intCast(px - tx * tile.size))];
                        if (b.flow < 1) {
                            // At least one step, so that a weak flow gets there too.
                            const had: f32 = @floatFromInt(o.*);
                            const most: f32 = if (b.pressure_opacity) @max(had, pressure * 255) else 255;
                            o.* = @intFromFloat(@min(most, @ceil(had + (255 - had) * k * strength)));
                        } else o.* = @max(o.*, @as(u8, @intFromFloat(@round(k * strength * 255))));
                    }
                }
            }
        }
        if (b.effect == .smudge) return s.smear(gpa, d, x, y, r, which);
        dirty[which] = if (dirty[which]) |a| filter.unite(a, r) else r;
    }

    /// Mixes what the brush carries into the pixels under one mark, and picks up some of them.
    fn smear(s: *Stroke, gpa: Allocator, d: *Document, x: f32, y: f32, r: Rect, which: usize) !void {
        const p = try target(d, s.brush.layer, .pixels);
        const n = try d.node(s.brush.layer);
        const half: i32 = @intFromFloat(@ceil(s.brush.size / 2 * std.math.sqrt2) + 3);
        const w: usize = @intCast(2 * half);
        const left = @as(i32, @intFromFloat(@floor(x))) - half;
        const top = @as(i32, @intFromFloat(@floor(y))) - half;
        const first = s.carried[which] == null;
        if (first) s.carried[which] = try gpa.alloc(Wide, w * w);
        const px = try gpa.alloc(u16, w * 4);
        defer gpa.free(px);
        const buf = try gpa.alloc(u8, w * 2);
        defer gpa.free(buf);
        const cov = buf[0..w];
        const sel = buf[w..];
        for (0..w) |j| {
            const line: Rect = .{ .x = left, .y = top + @as(i32, @intCast(j)), .w = @intCast(w), .h = 1 };
            const local: Rect = .{ .x = line.x - n.x, .y = line.y - n.y, .w = line.w, .h = 1 };
            p.readWide(local, px);
            s.coverage.read(line, cov);
            if (d.selection) |*q| q.read(line, sel) else @memset(sel, 255);
            var any = false;
            for (s.carried[which].?[j * w ..][0..w], 0..) |*f, i| {
                const q = px[i * 4 ..][0..4];
                const a = tile.value(q[3]);
                const c: Wide = .{ tile.value(q[0]) * a / 255, tile.value(q[1]) * a / 255, tile.value(q[2]) * a / 255, a };
                if (first) {
                    f.* = c;
                    continue;
                }
                // Written this way, equal colors stay exactly equal.
                f.* = c + (f.* - c) * @as(Wide, @splat(s.brush.opacity));
                const k = @as(f32, @floatFromInt(@as(u32, cov[i]) * sel[i])) / (255 * 255);
                if (k <= 0 or @reduce(.And, f.* == c)) continue;
                const o = c + (f.* - c) * @as(Wide, @splat(k));
                any = true;
                if (o[3] > 0) inline for (0..3) |m| {
                    q[m] = tile.stored(o[m] / o[3] * 255);
                };
                q[3] = tile.stored(o[3]);
            }
            if (!any) continue;
            try p.writeWide(gpa, local, px);
            if (n.lock_alpha) try keepAlpha(gpa, p, &s.base, local);
        }
        // The next mark starts from nothing.
        const none = buf[0..@intCast(r.w)];
        @memset(none, 0);
        for (0..@intCast(r.h)) |j| try s.coverage.write(gpa, .{ .x = r.x, .y = r.y + @as(i32, @intCast(j)), .w = r.w, .h = 1 }, none);
    }

    /// How much an oval tip paints at a point from its middle.
    fn shape(u: f32, v: f32, radius: f32, inner: f32, roundness: f32, pencil: bool) f32 {
        const w = v / roundness;
        const far = @sqrt(u * u + w * w);
        if (pencil) return if (far <= radius) 1 else 0;
        // How fast that grows, so that edges are one pixel soft all around.
        const slope = if (roundness == 1 or far < 1e-3) 1 else @sqrt(u * u + w * w / (roundness * roundness)) / far;
        const fade = @max(slope, radius - inner);
        const q = std.math.clamp((inner + fade - far) / fade, 0, 1);
        return q * q * (3 - 2 * q);
    }

    /// Recomputes the target from the untouched base, tile by tile where the stroke has reached.
    fn apply(s: *Stroke, gpa: Allocator, d: *Document, r: Rect) !void {
        const p = try target(d, s.brush.layer, s.brush.target);
        const at = try origin(d, s.brush);
        var ty = @divFloor(r.y, tile.size);
        while (ty * tile.size < r.y + r.h) : (ty += 1) {
            var tx = @divFloor(r.x, tile.size);
            while (tx * tile.size < r.x + r.w) : (tx += 1) {
                if (!s.coverage.tiles.contains(.{ .x = tx, .y = ty })) continue;
                const c = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
                try cover(gpa, d, p, &s.base, at, c, &s.coverage, s.brush, null, if (s.past) |*v| v else null);
                if (try solid(d, s.brush)) try keepAlpha(gpa, p, &s.base, .{ .x = c.x - at[0], .y = c.y - at[1], .w = c.w, .h = c.h });
            }
        }
    }
};

/// Fills `r`, a part of one tile in the layer's own coordinates, with one solid color, or clears it.
fn flood(gpa: Allocator, p: *Plane, r: Rect, b: Brush) !void {
    const c = b.color;
    const value: [4]u8 = if (p.bpp == 1) @splat(if (b.erase) 0 else gray(c)) else .{ c[0], c[1], c[2], 255 };
    const key: tile.Key = .{ .x = @divFloor(r.x, tile.size), .y = @divFloor(r.y, tile.size) };
    if (b.erase and p.bpp == 4 and !p.tiles.contains(key)) return;
    const t = try p.writable(gpa, key);
    // The color fits into 8 bits, and so do the lower ones.
    const parts = [2][]u8{ t.data, t.low };
    for (parts[0..if (t.low.len > 0) 2 else 1]) |bytes| for (0..@intCast(r.h)) |y| {
        const row = bytes[((@as(usize, @intCast(r.y - key.y * tile.size)) + y) * tile.size + @as(usize, @intCast(r.x - key.x * tile.size))) * p.bpp ..][0 .. @as(usize, @intCast(r.w)) * p.bpp];
        if (p.bpp == 1) @memset(row, value[0]) else if (b.erase) {
            // Erasing keeps the color, as the eraser does.
            for (std.mem.bytesAsSlice([4]u8, row)) |*q| q[3] = 0;
        } else @memset(std.mem.bytesAsSlice([4]u8, row), value);
    };
}

/// `r` is in document coordinates and at most one tile in size.
fn cover(gpa: Allocator, d: *const Document, p: *Plane, base: *const Plane, offset: [2]i32, r: Rect, coverage: ?*const Plane, b: Brush, shade: ?*const Gradient, past: ?*const Past) !void {
    const n: usize = @intCast(r.w * r.h);
    const bpp: usize = p.bpp;
    const px = try gpa.alloc(u16, n * bpp);
    defer gpa.free(px);
    var cov: [tile.size * tile.size]u8 = undefined;
    var sel: [tile.size * tile.size]u8 = undefined;
    const local: Rect = .{ .x = r.x - offset[0], .y = r.y - offset[1], .w = r.w, .h = r.h };
    base.readWide(local, px);
    if (coverage) |c| c.read(r, cov[0..n]) else @memset(cov[0..n], 255);
    // A selection limits every change but those to itself.
    if (d.selection != null and b.target != .selection) d.selection.?.read(r, sel[0..n]) else @memset(sel[0..n], 255);
    if (std.mem.allEqual(u8, cov[0..n], 0) or std.mem.allEqual(u8, sel[0..n], 0)) return;
    if (b.effect != .paint and b.effect != .pattern) {
        const new = try gpa.alloc(u16, n * 4);
        defer gpa.free(new);
        try retouched(gpa, base, local, px, new, b, past);
        for (0..n) |i| {
            const k = @as(f32, @floatFromInt(@as(u32, cov[i]) * sel[i])) / 255 * b.opacity;
            if (k <= 0) continue;
            const q = px[i * 4 ..][0..4];
            q.* = filter.mixWide(filter.loadWide(q.*), filter.loadWide(new[i * 4 ..][0..4].*), @intFromFloat(@round(k)));
        }
        return p.writeWide(gpa, local, px);
    }
    const pattern = if (b.effect == .pattern) tips.pattern(b.pattern) orelse return error.InvalidParams else null;
    const color = whole(b.color, bpp);
    var any = false;
    for (0..n) |i| {
        if (pattern) |t| {
            const w: i32 = @intCast(i);
            const c = t.repeated(r.x + @mod(w, r.w), r.y + @divFloor(w, r.w));
            const k = @as(f32, @floatFromInt(@as(u32, cov[i]) * sel[i])) / (255 * 255) * b.opacity * @as(f32, @floatFromInt(c[3])) / 255;
            if (k <= 0) continue;
            any = true;
            mix(px[i * 4 ..][0..4], whole(c[0..3].*, 4), false, k);
            continue;
        }
        if (shade) |g| {
            const w: i32 = @intCast(i);
            const c = g.at(r.x + @mod(w, r.w), r.y + @divFloor(w, r.w));
            const k = @as(f32, @floatFromInt(sel[i])) / 255 * b.opacity * c.opacity;
            if (k <= 0) continue;
            any = true;
            mix(px[i * bpp ..][0..bpp], shaded(c.color, bpp), false, k);
            continue;
        }
        const k = @as(f32, @floatFromInt(@as(u32, cov[i]) * sel[i])) / (255 * 255) * b.opacity;
        if (k <= 0) continue;
        any = true;
        mix(px[i * bpp ..][0..bpp], color, b.erase, k);
    }
    if (any) try p.writeWide(gpa, local, px);
}

/// A fill or gradient at work, in steps of a few milliseconds.
pub const Fill = struct {
    brush: Brush,
    shade: ?Gradient,
    /// The layer as it was.
    base: Plane,
    /// Limits the fill further than the selection does.
    shape: ?Plane = null,
    /// The next part, in the layer's own coordinates.
    x: i32,
    y: i32,

    const rows = 64;

    /// Fills the selection, or the part of it given by `shape`, which covers the whole document.
    pub fn init(gpa: Allocator, d: *Document, b: Brush, shape: ?[]const u8, shade: ?Gradient) !Fill {
        if (!b.valid() or b.effect == .smudge or b.effect == .history) return error.InvalidParams;
        if (shade) |*g| if (!g.valid()) return error.InvalidParams;
        const p = try target(d, b.layer, b.target);
        _ = try solid(d, b);
        const at = try origin(d, b);
        var f: Fill = .{ .brush = b, .shade = shade, .base = try p.clone(gpa), .x = -at[0], .y = -at[1] };
        errdefer f.deinit(gpa);
        if (shape) |s| {
            f.shape = .{ .bpp = 1 };
            try f.shape.?.write(gpa, d.canvas(), s);
        }
        return f;
    }

    pub fn deinit(f: *Fill, gpa: Allocator) void {
        f.base.deinit(gpa);
        if (f.shape) |*s| s.deinit(gpa);
    }

    pub fn progress(f: *const Fill, d: *Document) f64 {
        const at = origin(d, f.brush) catch return 1;
        return @as(f64, @floatFromInt(f.y + at[1])) / @as(f64, @floatFromInt(d.h));
    }

    /// Returns whether everything is filled.
    pub fn step(f: *Fill, gpa: Allocator, d: *Document) !bool {
        const b = f.brush;
        const p = try target(d, b.layer, b.target);
        const at = try origin(d, b);
        const canvas: Rect = .{ .x = -at[0], .y = -at[1], .w = d.w, .h = d.h };
        // Parts follow the layer's tiles, so that each step touches only one of them.
        const r = canvas.intersect(.{ .x = @divFloor(f.x, tile.size) * tile.size, .y = @divFloor(f.y, rows) * rows, .w = tile.size, .h = rows });
        if (f.shape == null and f.shade == null and (d.selection == null or b.target == .selection) and b.opacity == 1 and b.effect == .paint) try flood(gpa, p, r, b) else {
            const on: Rect = .{ .x = r.x + at[0], .y = r.y + at[1], .w = r.w, .h = r.h };
            try cover(gpa, d, p, &f.base, at, on, if (f.shape) |*s| s else null, b, if (f.shade) |*g| g else null, null);
        }
        if (try solid(d, b)) try keepAlpha(gpa, p, &f.base, r);
        f.x = r.x + r.w;
        if (f.x < canvas.x + canvas.w) return false;
        f.x = canvas.x;
        f.y = r.y + r.h;
        return f.y >= canvas.y + canvas.h;
    }
};

pub fn fill(gpa: Allocator, d: *Document, b: Brush, shape: ?[]const u8) !void {
    var f: Fill = try .init(gpa, d, b, shape, null);
    defer f.deinit(gpa);
    while (!try f.step(gpa, d)) {}
}

/// A change from the brush's color to another one, across the selection.
pub const Gradient = struct {
    brush: Brush,
    kind: enum { linear, radial } = .linear,
    /// In document coordinates. A radial gradient starts in the middle.
    from: [2]f32,
    to: [2]f32,
    end: [3]u8,
    end_opacity: f32 = 1,

    fn valid(g: *const Gradient) bool {
        for (g.from ++ g.to) |v| if (!(@abs(v) < 1e6)) return false;
        const far = @abs(g.to[0] - g.from[0]) + @abs(g.to[1] - g.from[1]);
        return g.brush.effect == .paint and !g.brush.erase and far >= 0.01 and g.end_opacity >= 0 and g.end_opacity <= 1;
    }

    fn at(g: *const Gradient, x: i32, y: i32) struct { color: [3]f32, opacity: f32 } {
        const t = g.part(.{ @as(f32, @floatFromInt(x)) + 0.5, @as(f32, @floatFromInt(y)) + 0.5 });
        return .{ .color = g.mix(t), .opacity = 1 + (g.end_opacity - 1) * t };
    }

    /// How far along a point is, from 0 to 1.
    pub fn part(g: *const Gradient, q: [2]f32) f32 {
        const dx = g.to[0] - g.from[0];
        const dy = g.to[1] - g.from[1];
        const px = q[0] - g.from[0];
        const py = q[1] - g.from[1];
        const len = dx * dx + dy * dy;
        return std.math.clamp(switch (g.kind) {
            .linear => (px * dx + py * dy) / len,
            .radial => @sqrt((px * px + py * py) / len),
        }, 0, 1);
    }

    /// The color there, in 0..255.
    pub fn mix(g: *const Gradient, t: f32) [3]f32 {
        var c: [3]f32 = undefined;
        for (&c, g.brush.color, g.end) |*o, a, b| {
            const v: f32 = @floatFromInt(a);
            o.* = v + (@as(f32, @floatFromInt(b)) - v) * t;
        }
        return c;
    }
};

/// The full effect of a retouching brush on the area `r` of `base`, which `px` already holds.
fn retouched(gpa: Allocator, base: *const Plane, r: Rect, px: []const u16, out: []u16, b: Brush, past: ?*const Past) !void {
    switch (b.effect) {
        .paint, .pattern, .smudge => unreachable,
        .history => {
            const v = past orelse return error.NotThen;
            v.pixels.readWide(.{ .x = r.x + v.shift[0], .y = r.y + v.shift[1], .w = r.w, .h = r.h }, out);
        },
        .recolor => for (0..px.len / 4) |i| {
            const c = blend.blend(.color, unit(px[i * 4 ..][0..3].*), unit(.{ tile.widen(b.color[0]), tile.widen(b.color[1]), tile.widen(b.color[2]) }));
            for (0..3) |k| out[i * 4 + k] = tile.stored(c[k] * 255);
            out[i * 4 + 3] = px[i * 4 + 3];
        },
        .remove => for (0..px.len / 4) |i| {
            const q = px[i * 4 ..][0..4];
            var far: f32 = 0;
            for (0..3) |k| far = @max(far, @abs(tile.value(q[k]) - @as(f32, @floatFromInt(b.color[k]))));
            // A little beyond the tolerance, colors go in part, so that soft edges stay soft.
            const near: f32 = @floatFromInt(b.tolerance);
            const left = std.math.clamp((far - near) / (near / 2 + 1), 0, 1);
            out[i * 4 ..][0..3].* = q[0..3].*;
            out[i * 4 + 3] = tile.stored(tile.value(q[3]) * left);
        },
        .clone, .heal => base.readWide(.{ .x = r.x + b.offset[0], .y = r.y + b.offset[1], .w = r.w, .h = r.h }, out),
        .dodge, .burn => for (out, px, 0..) |*o, v, i| {
            // A curve that moves middle tones most and leaves black and white alone.
            const u = tile.value(v) / 255;
            o.* = if (i % 4 == 3) v else tile.stored(255 * if (b.effect == .dodge) @sqrt(u) else u * u);
        },
        .blur, .sharpen => {
            const sigma = 2;
            const pad = filter.Box.of(sigma).reach();
            const w: usize = @intCast(r.w + 2 * pad);
            const h: usize = @intCast(r.h + 2 * pad);
            const bytes = try gpa.alloc(u16, w * h * 4);
            defer gpa.free(bytes);
            base.readWide(.{ .x = r.x - pad, .y = r.y - pad, .w = @intCast(w), .h = @intCast(h) }, bytes);
            const wide = try gpa.alloc(filter.Px, w * h);
            defer gpa.free(wide);
            for (wide, 0..) |*o, i| o.* = filter.loadWide(bytes[i * 4 ..][0..4].*);
            try filter.blur(gpa, wide, w, h, sigma, true);
            for (0..@intCast(r.h)) |y| for (0..@intCast(r.w)) |x| {
                const soft = filter.unloadWide(wide[(y + @as(usize, @intCast(pad))) * w + x + @as(usize, @intCast(pad))]);
                const i = (y * @as(usize, @intCast(r.w)) + x) * 4;
                if (b.effect == .blur) {
                    out[i..][0..4].* = soft;
                    continue;
                }
                for (0..3) |k| out[i + k] = @intCast(std.math.clamp(2 * @as(i32, px[i + k]) - soft[k], 0, 65535));
                out[i + 3] = px[i + 3];
            };
        },
    }
}

fn unit(c: [3]u16) blend.Rgb {
    var o: blend.Rgb = undefined;
    for (&o, c) |*v, x| v.* = tile.value(x) / 255;
    return o;
}
