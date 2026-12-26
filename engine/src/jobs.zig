//! Exports and saves, cut into steps of a few milliseconds so that the interface can run in between.
//! A job works on a snapshot, which shares its tiles with the document until either changes.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const composite = @import("composite.zig");
const format = @import("format.zig");
const png = @import("png.zig");
const psd_write = @import("psd_write.zig");
const svg_write = @import("svg_write.zig");
const transform = @import("transform.zig");

pub const Kind = enum(u32) { png, rgba, save, psd, svg };

const strip = 64;

pub const Job = struct {
    gpa: Allocator,
    doc: Document,
    kind: Kind,
    /// Size of the result in pixels.
    w: i32,
    h: i32,
    fill: ?[3]u8,
    stage: enum { compose, scale, encode } = .compose,
    /// The next piece of the current stage.
    x: i32 = 0,
    y: i32 = 0,
    px: []u8 = &.{},
    /// The flattened document, when it still has to be scaled.
    full: ?tile.Plane = null,
    sampler: ?transform.Sampler = null,
    solid: bool = true,
    encoder: ?*png.Encoder = null,
    writer: ?format.Writer = null,
    layers: ?psd_write.Writer = null,
    drawing: ?svg_write.Writer = null,

    pub fn create(gpa: Allocator, d: *const Document, kind: Kind, scale: f64, fill: ?[3]u8) doc.Error!*Job {
        if (!(scale >= 0.01 and scale <= 4) or ((kind == .psd or kind == .svg) and scale != 1)) return error.InvalidParams;
        const w: i32 = @intFromFloat(@max(1, @round(@as(f64, @floatFromInt(d.w)) * scale)));
        const h: i32 = @intFromFloat(@max(1, @round(@as(f64, @floatFromInt(d.h)) * scale)));
        try doc.checkSize(w, h);
        const j = try gpa.create(Job);
        errdefer gpa.destroy(j);
        j.* = .{ .gpa = gpa, .doc = try d.clone(gpa), .kind = kind, .w = w, .h = h, .fill = fill };
        errdefer j.doc.deinit(gpa);
        if (kind == .save) {
            j.writer = try .init(gpa, &j.doc, .compressed);
            return j;
        }
        if (kind == .svg) {
            j.drawing = try .init(gpa, &j.doc);
            return j;
        }
        j.px = try gpa.alloc(u8, @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4);
        if (w != d.w or h != d.h) j.full = .{ .bpp = 4 };
        return j;
    }

    pub fn destroy(j: *Job) void {
        const gpa = j.gpa;
        if (j.writer) |*w| w.deinit();
        if (j.drawing) |*w| w.deinit();
        if (j.encoder) |e| e.destroy();
        if (j.layers) |*w| w.deinit();
        if (j.full) |*p| p.deinit(gpa);
        gpa.free(j.px);
        j.doc.deinit(gpa);
        gpa.destroy(j);
    }

    pub fn progress(j: *const Job) f64 {
        if (j.writer) |w| return share(w.at, w.tiles.count());
        if (j.drawing) |*w| return w.progress();
        const total: usize = @intCast(if (j.stage == .compose) j.doc.h else j.h);
        const part = if (j.layers) |*w| w.progress() else share(@intCast(j.y), total);
        const stages: f64 = if (j.full != null) 3 else 2;
        return (part + @as(f64, switch (j.stage) {
            .compose => 0,
            .scale => 1,
            .encode => stages - 1,
        })) / stages;
    }

    fn share(at: usize, of: usize) f64 {
        return if (of == 0) 1 else @min(1, @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(of)));
    }

    /// Returns the finished file or pixels, which the caller owns, or null when there is more to do.
    pub fn step(j: *Job) doc.Error!?[]u8 {
        const gpa = j.gpa;
        if (j.writer) |*w| return if (try w.step()) null else try w.out.toOwnedSlice(gpa);
        if (j.drawing) |*w| return if (try w.step()) null else try w.out.toOwnedSlice(gpa);
        switch (j.stage) {
            .compose => {
                const r = j.piece(j.doc.w, j.doc.h);
                var buf: [tile.size * strip * 4]u8 = undefined;
                const part = buf[0..@intCast(r.w * r.h * 4)];
                try composite.render(gpa, &j.doc, r, part);
                if (j.full) |*p| try p.write(gpa, r, part) else j.place(r, part);
                if (j.next(j.doc.w, j.doc.h)) return null;
                j.stage = .encode;
                if (j.full) |*p| {
                    j.sampler = try .init(p, .{
                        .a = @as(f64, @floatFromInt(j.w)) / @as(f64, @floatFromInt(j.doc.w)),
                        .d = @as(f64, @floatFromInt(j.h)) / @as(f64, @floatFromInt(j.doc.h)),
                    });
                    j.stage = .scale;
                }
            },
            .scale => {
                const r = j.piece(j.w, j.h);
                var buf: [tile.size * strip * 4]u8 = undefined;
                const part = buf[0..@intCast(r.w * r.h * 4)];
                if (j.sampler) |*s| s.read(r, part) else @memset(part, 0);
                j.place(r, part);
                if (j.next(j.w, j.h)) return null;
                j.stage = .encode;
            },
            .encode => {
                if (j.kind == .rgba) return j.takePixels();
                if (j.kind == .psd) {
                    if (j.layers == null) j.layers = try .init(gpa, &j.doc, j.px);
                    const w = &j.layers.?;
                    return if (try w.step()) null else try w.out.toOwnedSlice(gpa);
                }
                if (j.encoder == null) j.encoder = try .create(gpa, @intCast(j.w), @intCast(j.h), j.solid);
                const e = j.encoder.?;
                const n = @min(16, j.h - j.y);
                const row = @as(usize, @intCast(j.w)) * 4;
                try e.write(j.px[@as(usize, @intCast(j.y)) * row ..][0 .. @as(usize, @intCast(n)) * row]);
                j.y += n;
                if (j.y >= j.h) return try e.finish();
            },
        }
        return null;
    }

    fn takePixels(j: *Job) []u8 {
        defer j.px = &.{};
        return j.px;
    }

    fn piece(j: *const Job, w: i32, h: i32) Rect {
        // Shrinking reads many pixels for each one it writes.
        const high = if (j.stage == .scale and j.sampler != null and j.sampler.?.n > 2) 8 else @as(i32, strip);
        return (Rect{ .x = 0, .y = 0, .w = w, .h = h }).intersect(.{ .x = j.x, .y = j.y, .w = tile.size, .h = high });
    }

    /// Moves to the next piece. Returns false, back at the start, after the last one.
    fn next(j: *Job, w: i32, h: i32) bool {
        const high = j.piece(w, h).h;
        j.x += tile.size;
        if (j.x < w) return true;
        j.x = 0;
        j.y += high;
        if (j.y < h) return true;
        j.y = 0;
        return false;
    }

    fn place(j: *Job, r: Rect, part: []u8) void {
        if (j.fill) |c| {
            var i: usize = 0;
            while (i < part.len) : (i += 4) {
                const a: u32 = part[i + 3];
                for (0..3) |k| part[i + k] = @intCast((part[i + k] * a + c[k] * (255 - a) + 127) / 255);
                part[i + 3] = 255;
            }
        }
        if (j.solid) {
            var i: usize = 3;
            while (i < part.len) : (i += 4) if (part[i] != 255) {
                j.solid = false;
                break;
            };
        }
        const n: usize = @intCast(r.w * 4);
        for (0..@intCast(r.h)) |y|
            @memcpy(j.px[(@as(usize, @intCast(r.y)) + y) * @as(usize, @intCast(j.w)) * 4 + @as(usize, @intCast(r.x)) * 4 ..][0..n], part[y * n ..][0..n]);
    }
};
