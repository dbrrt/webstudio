//! Brush strokes, fills and other changes to stored pixels.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;

pub const Target = enum { pixels, mask };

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

    fn valid(b: Brush) bool {
        return b.size >= 1 and b.size <= 2000 and b.hardness >= 0 and b.hardness <= 1 and b.opacity >= 0 and b.opacity <= 1;
    }
};

/// The plane an edit applies to, or the reason it cannot apply.
pub fn target(d: *Document, id: u32, which: Target) doc.Error!*Plane {
    const n = try d.node(id);
    var at = id;
    while (at != 0) {
        const a = try d.node(at);
        if (!a.visible) return error.LayerHidden;
        if (a.locked) return error.LayerLocked;
        at = a.parent;
    }
    if (which == .mask) return if (n.mask) |*m| m else error.NoMask;
    if (n.kind != .pixel) return error.NotPaintable;
    return &n.pixels;
}

fn gray(c: [3]u8) u8 {
    return @intCast((@as(u32, c[0]) * 299 + @as(u32, c[1]) * 587 + @as(u32, c[2]) * 114 + 500) / 1000);
}

/// Applies color, or erases, over `base` in proportion to `k`.
fn mix(base: []const u8, out: []u8, color: [3]u8, erase: bool, k: f32) void {
    if (base.len == 1) {
        const b: f32 = @floatFromInt(base[0]);
        const c: f32 = if (erase) 0 else @floatFromInt(gray(color));
        out[0] = @intFromFloat(@round(b + (c - b) * k));
        return;
    }
    const a = @as(f32, @floatFromInt(base[3])) / 255;
    if (erase) {
        out[0..3].* = base[0..3].*;
        out[3] = @intFromFloat(@round(a * (1 - k) * 255));
        return;
    }
    const oa = k + a * (1 - k);
    if (oa <= 0) {
        out[0..4].* = base[0..4].*;
        return;
    }
    for (0..3) |i| {
        const c: f32 = @floatFromInt(color[i]);
        const b: f32 = @floatFromInt(base[i]);
        out[i] = @intFromFloat(@round((c * k + b * a * (1 - k)) / oa));
    }
    out[3] = @intFromFloat(@round(oa * 255));
}

pub const Stroke = struct {
    brush: Brush,
    base: Plane,
    /// How much of the brush has reached each document pixel. Overlapping dabs keep the maximum, so
    /// one stroke never exceeds its opacity.
    coverage: Plane = .{ .bpp = 1 },
    last: ?[3]f32 = null,
    /// Distance still to travel before the next dab.
    gap: f32 = 0,

    pub fn begin(gpa: Allocator, d: *Document, brush: Brush) !Stroke {
        if (!brush.valid()) return error.InvalidParams;
        const p = try target(d, brush.layer, brush.target);
        return .{ .brush = brush, .base = try p.clone(gpa) };
    }

    pub fn deinit(s: *Stroke, gpa: Allocator) void {
        s.base.deinit(gpa);
        s.coverage.deinit(gpa);
    }

    pub fn point(s: *Stroke, gpa: Allocator, d: *Document, x: f32, y: f32, pressure: f32) !void {
        if (!(@abs(x) < 1e6 and @abs(y) < 1e6)) return error.InvalidParams;
        const p = std.math.clamp(pressure, 0, 1);
        var dirty: ?Rect = null;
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
        } else {
            try s.dab(gpa, d, x, y, p, &dirty);
            s.gap = s.spacing(p);
        }
        s.last = .{ x, y, p };
        if (dirty) |r| try s.apply(gpa, d, r);
    }

    fn diameter(s: *const Stroke, pressure: f32) f32 {
        return @max(1, if (s.brush.pressure_size) s.brush.size * pressure else s.brush.size);
    }

    fn spacing(s: *const Stroke, pressure: f32) f32 {
        return @max(0.5, s.diameter(pressure) * 0.08);
    }

    fn dab(s: *Stroke, gpa: Allocator, d: *Document, x: f32, y: f32, pressure: f32, dirty: *?Rect) !void {
        const radius = s.diameter(pressure) / 2;
        const strength: f32 = if (s.brush.pressure_opacity) pressure else 1;
        const reach = radius + 1;
        const r = d.canvas().intersect(.{
            .x = @intFromFloat(@floor(x - reach)),
            .y = @intFromFloat(@floor(y - reach)),
            .w = @intFromFloat(@ceil(reach * 2) + 1),
            .h = @intFromFloat(@ceil(reach * 2) + 1),
        });
        if (r.empty()) return;
        const inner = radius * s.brush.hardness;
        const fade = @max(1, radius - inner);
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
                        const q = std.math.clamp((inner + fade - @sqrt(fx * fx + fy * fy)) / fade, 0, 1);
                        const v: u8 = @intFromFloat(@round(q * q * (3 - 2 * q) * strength * 255));
                        const o = &t.data[row + @as(usize, @intCast(px - tx * tile.size))];
                        o.* = @max(o.*, v);
                    }
                }
            }
        }
        dirty.* = if (dirty.*) |a| .{
            .x = @min(a.x, r.x),
            .y = @min(a.y, r.y),
            .w = @max(a.x + a.w, r.x + r.w) - @min(a.x, r.x),
            .h = @max(a.y + a.h, r.y + r.h) - @min(a.y, r.y),
        } else r;
    }

    /// Recomputes the target from the untouched base, tile by tile where the stroke has reached.
    fn apply(s: *Stroke, gpa: Allocator, d: *Document, r: Rect) !void {
        const p = try target(d, s.brush.layer, s.brush.target);
        const n = try d.node(s.brush.layer);
        var ty = @divFloor(r.y, tile.size);
        while (ty * tile.size < r.y + r.h) : (ty += 1) {
            var tx = @divFloor(r.x, tile.size);
            while (tx * tile.size < r.x + r.w) : (tx += 1) {
                if (!s.coverage.tiles.contains(.{ .x = tx, .y = ty })) continue;
                const c = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
                try cover(gpa, d, p, &s.base, .{ n.x, n.y }, c, &s.coverage, s.brush);
            }
        }
    }
};

/// `r` is in document coordinates and at most one tile in size.
fn cover(gpa: Allocator, d: *const Document, p: *Plane, base: *const Plane, offset: [2]i32, r: Rect, coverage: ?*const Plane, b: Brush) !void {
    const n: usize = @intCast(r.w * r.h);
    const bpp: usize = p.bpp;
    var px: [tile.size * tile.size * 4]u8 = undefined;
    var cov: [tile.size * tile.size]u8 = undefined;
    var sel: [tile.size * tile.size]u8 = undefined;
    const local: Rect = .{ .x = r.x - offset[0], .y = r.y - offset[1], .w = r.w, .h = r.h };
    base.read(local, px[0 .. n * bpp]);
    if (coverage) |c| c.read(r, cov[0..n]) else @memset(cov[0..n], 255);
    if (d.selection) |*s| s.read(r, sel[0..n]) else @memset(sel[0..n], 255);
    var any = false;
    for (0..n) |i| {
        const k = @as(f32, @floatFromInt(@as(u32, cov[i]) * sel[i])) / (255 * 255) * b.opacity;
        if (k <= 0) continue;
        any = true;
        const q = px[i * bpp ..][0..bpp];
        var out: [4]u8 = undefined;
        mix(q, out[0..bpp], b.color, b.erase, k);
        @memcpy(q, out[0..bpp]);
    }
    if (any) try p.write(gpa, local, px[0 .. n * bpp]);
}

/// Fills the selection, or the part of it given by `shape`, which covers the whole document.
pub fn fill(gpa: Allocator, d: *Document, b: Brush, shape: ?[]const u8) !void {
    if (!b.valid()) return error.InvalidParams;
    const p = try target(d, b.layer, b.target);
    const n = try d.node(b.layer);
    var cov: ?Plane = null;
    defer if (cov) |*c| c.deinit(gpa);
    if (shape) |s| {
        cov = .{ .bpp = 1 };
        try cov.?.write(gpa, d.canvas(), s);
    }
    var base = try p.clone(gpa);
    defer base.deinit(gpa);
    var y: i32 = 0;
    while (y < d.h) : (y += tile.size) {
        var x: i32 = 0;
        while (x < d.w) : (x += tile.size) {
            const r = d.canvas().intersect(.{ .x = x, .y = y, .w = tile.size, .h = tile.size });
            try cover(gpa, d, p, &base, .{ n.x, n.y }, r, if (cov) |*c| c else null, b);
        }
    }
}
