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
const gif = @import("gif.zig");
const png = @import("png.zig");
const psd_write = @import("psd_write.zig");
const svg_write = @import("svg_write.zig");
const tiff = @import("tiff.zig");
const transform = @import("transform.zig");

pub const Kind = enum(u32) { png, rgba, save, psd, svg, tiff, gif };

const strip = 64;
/// Files that come in pieces have at least this much in each but the last.
const piece_bytes = 4 << 20;

pub const Options = struct {
    scale: f64 = 1,
    /// Put behind transparent areas.
    fill: ?[3]u8 = null,
    /// Only this layer, with what is inside it.
    layer: ?u32 = null,
    area: ?struct { x: i32, y: i32, width: i32, height: i32 } = null,
    /// Cuts off transparent edges.
    trim: bool = false,
    /// For GIF: layers with a time are frames, from the lowest to the highest, and the other visible ones are
    /// in each of them. When no layer has a time, every visible one is a frame.
    frames: bool = false,
    /// The time of frames that have none, in milliseconds.
    delay: u32 = 100,
    loop: bool = true,
    /// For GIF: mixes the colors of the palette, for softer transitions.
    dither: bool = true,
    /// For PNG, TIFF and PSD: 16 keeps everything that a document with 16 bits has.
    bits: u8 = 8,
    /// For native files: hands the file out in pieces, which take less memory than all of it.
    pieces: bool = false,
};

const Frame = struct { id: u32, delay: u32 };

pub const Job = struct {
    gpa: Allocator,
    doc: Document,
    kind: Kind,
    /// Size of the result in pixels.
    w: i32,
    h: i32,
    fill: ?[3]u8,
    /// The scale, when transparent edges are cut off.
    trim: ?f64 = null,
    stage: enum { compose, scale, encode } = .compose,
    /// The next piece of the current stage.
    x: i32 = 0,
    y: i32 = 0,
    /// The pixels of the result, in one of these.
    px: []u8 = &.{},
    fine: []u16 = &.{},
    deep: bool = false,
    /// The flattened document, when it still has to be scaled.
    full: ?tile.Plane = null,
    sampler: ?transform.Sampler = null,
    solid: bool = true,
    encoder: ?*png.Encoder = null,
    writer: ?format.Writer = null,
    layers: ?psd_write.Writer = null,
    drawing: ?svg_write.Writer = null,
    tiff: ?tiff.Writer = null,
    gif: ?gif.Writer = null,
    frames: []Frame = &.{},
    frame: usize = 0,
    /// Whether the rows of the current frame are being written.
    begun: bool = false,
    /// Whether the last result was only a piece of the file.
    piece_only: bool = false,
    options: Options,

    pub fn create(gpa: Allocator, d: *const Document, kind: Kind, scale: f64, fill: ?[3]u8) doc.Error!*Job {
        return start(gpa, d, kind, .{ .scale = scale, .fill = fill });
    }

    pub fn start(gpa: Allocator, d: *const Document, kind: Kind, o: Options) doc.Error!*Job {
        const scale = o.scale;
        const layered = kind == .psd or kind == .svg or kind == .save;
        if (!(scale >= 0.01 and scale <= 4) or (layered and (scale != 1 or o.trim)) or (o.frames and (kind != .gif or o.trim)) or o.delay > doc.max_delay or (o.bits != 8 and o.bits != 16)) return error.InvalidParams;
        const j = try gpa.create(Job);
        errdefer gpa.destroy(j);
        j.* = .{ .gpa = gpa, .doc = try d.clone(gpa), .kind = kind, .w = 0, .h = 0, .fill = o.fill, .options = o, .deep = o.bits == 16 and d.deep and (kind == .png or kind == .tiff or kind == .psd) };
        errdefer j.doc.deinit(gpa);
        if (o.layer) |id| try isolate(gpa, &j.doc, id);
        if (o.area) |a| {
            try doc.checkSize(a.width, a.height);
            if (@abs(@as(i64, a.x)) > doc.max_side or @abs(@as(i64, a.y)) > doc.max_side) return error.InvalidParams;
            for (j.doc.nodes.items) |*n| {
                n.x -= a.x;
                n.y -= a.y;
            }
            j.doc.w = a.width;
            j.doc.h = a.height;
            // They belong to the whole image.
            j.doc.guides.clearRetainingCapacity();
        }
        errdefer gpa.free(j.frames);
        if (o.frames) {
            j.frames = try framesOf(gpa, &j.doc, o.delay);
            j.show();
        }
        const w = scaled(j.doc.w, scale);
        const h = scaled(j.doc.h, scale);
        try doc.checkSize(w, h);
        j.w = w;
        j.h = h;
        if (o.trim) j.trim = scale;
        if (kind == .save) {
            j.writer = try .init(gpa, &j.doc, .compressed);
            return j;
        }
        if (kind == .svg) {
            j.drawing = try .init(gpa, &j.doc);
            return j;
        }
        if (w != j.doc.w or h != j.doc.h or o.trim) j.full = .{ .bpp = 4, .deep = j.doc.deep };
        if (!o.trim) try j.room();
        return j;
    }

    /// Turns pixels into a file.
    pub fn of(gpa: Allocator, px: []const u8, w: i32, h: i32, kind: Kind) doc.Error!*Job {
        try doc.checkSize(w, h);
        if (px.len != @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4 or (kind != .png and kind != .tiff and kind != .gif)) return error.InvalidParams;
        const j = try gpa.create(Job);
        errdefer gpa.destroy(j);
        j.* = .{ .gpa = gpa, .doc = .{ .w = w, .h = h }, .kind = kind, .w = w, .h = h, .fill = null, .options = .{}, .stage = .encode, .px = try gpa.dupe(u8, px) };
        j.solid = for (0..px.len / 4) |i| {
            if (px[i * 4 + 3] != 255) break false;
        } else true;
        return j;
    }

    /// Makes room for the pixels of the result.
    fn room(j: *Job) !void {
        const n = @as(usize, @intCast(j.w)) * @as(usize, @intCast(j.h)) * 4;
        if (j.deep) j.fine = try j.gpa.alloc(u16, n) else j.px = try j.gpa.alloc(u8, n);
    }

    fn pixels(j: *Job, comptime T: type) []T {
        return if (T == u8) j.px else j.fine;
    }

    fn scaled(side: i32, scale: f64) i32 {
        return @intFromFloat(@max(1, @round(@as(f64, @floatFromInt(side)) * scale)));
    }

    fn framesOf(gpa: Allocator, d: *Document, delay: u32) doc.Error![]Frame {
        var list: std.ArrayList(Frame) = .empty;
        errdefer list.deinit(gpa);
        const timed = for (d.nodes.items) |n| {
            if (n.parent == 0 and n.delay > 0) break true;
        } else false;
        for (d.nodes.items, 0..) |n, i| {
            if (n.parent != 0) continue;
            if (if (timed) n.delay == 0 else !n.visible or n.kind == .adjustment or d.base(i) != null) continue;
            try list.append(gpa, .{ .id = n.id, .delay = if (timed) n.delay else delay });
        }
        if (list.items.len == 0) return error.NothingShown;
        return list.toOwnedSlice(gpa);
    }

    /// Makes the current frame visible and the others not. What is clipped to a frame follows it.
    fn show(j: *Job) void {
        for (j.frames, 0..) |f, i| (j.doc.node(f.id) catch unreachable).visible = i == j.frame;
    }

    /// Hides everything but one layer, what is clipped to it, and what is inside of these.
    fn isolate(gpa: Allocator, d: *Document, id: u32) doc.Error!void {
        const own = try d.index(id);
        const nodes = d.nodes.items;
        const kept = try gpa.alloc(bool, nodes.len);
        defer gpa.free(kept);
        for (kept, 0..) |*k, i| k.* = i == own or d.base(i) == own;
        for (nodes, 0..) |*n, i| {
            var shown = kept[i];
            var at = n.parent;
            while (!shown and at != 0) {
                const p = try d.index(at);
                shown = kept[p];
                at = nodes[p].parent;
            }
            if (!shown) n.visible = false;
        }
        nodes[own].visible = true;
        // What it is clipped to is not there.
        nodes[own].clip = false;
        var at = nodes[own].parent;
        while (at != 0) {
            const n = try d.node(at);
            n.visible = true;
            at = n.parent;
        }
    }

    pub fn destroy(j: *Job) void {
        const gpa = j.gpa;
        if (j.writer) |*w| w.deinit();
        if (j.drawing) |*w| w.deinit();
        if (j.encoder) |e| e.destroy();
        if (j.layers) |*w| w.deinit();
        if (j.tiff) |*w| w.deinit();
        if (j.gif) |*w| w.deinit();
        gpa.free(j.frames);
        if (j.full) |*p| p.deinit(gpa);
        gpa.free(j.px);
        gpa.free(j.fine);
        j.doc.deinit(gpa);
        gpa.destroy(j);
    }

    pub fn progress(j: *const Job) f64 {
        if (j.writer) |w| return share(w.at, w.tiles.count());
        if (j.drawing) |*w| return w.progress();
        const total: usize = @intCast(if (j.stage == .compose) j.doc.h else j.h);
        const part = if (j.layers) |*w| w.progress() else if (j.tiff) |*w| w.progress() else share(@intCast(j.y), total);
        const stages: f64 = if (j.full != null) 3 else 2;
        const count: f64 = @floatFromInt(@max(1, j.frames.len));
        return (@as(f64, @floatFromInt(j.frame)) + (part + @as(f64, switch (j.stage) {
            .compose => 0,
            .scale => 1,
            .encode => stages - 1,
        })) / stages) / count;
    }

    fn share(at: usize, all: usize) f64 {
        return if (all == 0) 1 else @min(1, @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(all)));
    }

    /// Returns the finished file or pixels, which the caller owns, or null when there is more to do.
    pub fn step(j: *Job) doc.Error!?[]u8 {
        const gpa = j.gpa;
        if (j.writer) |*w| {
            j.piece_only = try w.step();
            if (j.piece_only and !(j.options.pieces and w.out.items.len >= piece_bytes)) return null;
            return try w.out.toOwnedSlice(gpa);
        }
        if (j.drawing) |*w| return if (try w.step()) null else try w.out.toOwnedSlice(gpa);
        return if (j.deep) j.advance(u16) else j.advance(u8);
    }

    fn advance(j: *Job, comptime T: type) doc.Error!?[]u8 {
        const gpa = j.gpa;
        switch (j.stage) {
            .compose => {
                const r = j.piece(j.doc.w, j.doc.h);
                var buf: [tile.size * strip * 4]T = undefined;
                const part = buf[0..@intCast(r.w * r.h * 4)];
                try composite.renderAs(gpa, &j.doc, r, T, part);
                if (j.full) |*p| try (if (T == u8) p.write(gpa, r, part) else p.writeWide(gpa, r, part)) else j.place(T, r, part);
                if (j.next(j.doc.w, j.doc.h)) return null;
                j.stage = .encode;
                if (j.full) |*p| {
                    var from: Rect = .{ .x = 0, .y = 0, .w = j.doc.w, .h = j.doc.h };
                    if (j.trim) |scale| {
                        from = transform.content(p) orelse return error.NothingShown;
                        j.w = scaled(from.w, scale);
                        j.h = scaled(from.h, scale);
                        try j.room();
                    }
                    const a = @as(f64, @floatFromInt(j.w)) / @as(f64, @floatFromInt(from.w));
                    const b = @as(f64, @floatFromInt(j.h)) / @as(f64, @floatFromInt(from.h));
                    j.sampler = try .init(p, .{ .a = a, .d = b, .e = -a * @as(f64, @floatFromInt(from.x)), .f = -b * @as(f64, @floatFromInt(from.y)) });
                    j.stage = .scale;
                }
            },
            .scale => {
                const r = j.piece(j.w, j.h);
                var buf: [tile.size * strip * 4]T = undefined;
                const part = buf[0..@intCast(r.w * r.h * 4)];
                if (j.sampler) |*s| s.read(T, r, part) else @memset(part, 0);
                j.place(T, r, part);
                if (j.next(j.w, j.h)) return null;
                j.stage = .encode;
            },
            .encode => {
                if (j.kind == .rgba) return j.takePixels();
                if (j.kind == .psd) {
                    if (j.layers == null) j.layers = try .init(gpa, &j.doc, j.px, j.fine);
                    const w = &j.layers.?;
                    return if (try w.step()) null else try w.out.toOwnedSlice(gpa);
                }
                if (j.kind == .tiff) {
                    if (j.tiff == null) j.tiff = try .init(gpa, @intCast(j.w), @intCast(j.h), j.solid, @bitSizeOf(T));
                    const w = &j.tiff.?;
                    return if (try w.step(T, j.pixels(T))) null else try w.out.toOwnedSlice(gpa);
                }
                if (j.kind == .gif) {
                    if (j.gif == null) j.gif = try .init(gpa, @intCast(j.w), @intCast(j.h), j.frames.len, j.options.loop, j.options.dither);
                    const w = &j.gif.?;
                    if (!j.begun) {
                        try w.begin(j.px, if (j.frames.len > 0) j.frames[j.frame].delay else 0);
                        j.begun = true;
                        return null;
                    }
                    const more = try w.rows(j.px, 16);
                    j.y = @intCast(w.y);
                    if (more) return null;
                    j.frame += 1;
                    if (j.frame >= j.frames.len) return try w.finish();
                    j.begun = false;
                    j.y = 0;
                    j.stage = .compose;
                    j.sampler = null;
                    j.show();
                    return null;
                }
                if (j.encoder == null) j.encoder = try .create(gpa, @intCast(j.w), @intCast(j.h), j.solid, @bitSizeOf(T));
                const e = j.encoder.?;
                const n = @min(16, j.h - j.y);
                const row = @as(usize, @intCast(j.w)) * 4;
                try e.write(T, j.pixels(T)[@as(usize, @intCast(j.y)) * row ..][0 .. @as(usize, @intCast(n)) * row]);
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

    fn place(j: *Job, comptime T: type, r: Rect, part: []T) void {
        const most = std.math.maxInt(T);
        if (j.fill) |c| {
            var i: usize = 0;
            while (i < part.len) : (i += 4) {
                const a: u64 = part[i + 3];
                for (0..3) |k| part[i + k] = @intCast((part[i + k] * a + @as(u64, c[k]) * (most / 255) * (most - a) + most / 2) / most);
                part[i + 3] = most;
            }
        }
        if (j.solid) {
            var i: usize = 3;
            while (i < part.len) : (i += 4) if (part[i] != most) {
                j.solid = false;
                break;
            };
        }
        const n: usize = @intCast(r.w * 4);
        for (0..@intCast(r.h)) |y|
            @memcpy(j.pixels(T)[(@as(usize, @intCast(r.y)) + y) * @as(usize, @intCast(j.w)) * 4 + @as(usize, @intCast(r.x)) * 4 ..][0..n], part[y * n ..][0..n]);
    }
};
