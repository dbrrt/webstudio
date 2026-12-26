//! The native file format.
const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const doc = @import("document.zig");
const exif = @import("exif.zig");
const source = @import("source.zig");
const style = @import("style.zig");
const Kept = @import("kept.zig").Kept;
const transform = @import("transform.zig");
const Document = doc.Document;
const Mode = @import("blend.zig").Mode;
const commands = @import("commands.zig");
const Settings = commands.Settings;
const deflate = @import("png.zig").deflate;

const magic = "WSTUDIO1";
const max_tile = 1 << 14;
const max_bytes = 3 << 30;

const PlaneInfo = struct { fill: u8, tiles: []const [3]i64 };
const NodeInfo = struct {
    id: u32,
    parent: u32,
    kind: doc.Kind,
    name: []const u8,
    visible: bool,
    locked: bool,
    opacity: f32,
    mode: Mode,
    x: i32,
    y: i32,
    pixels: PlaneInfo,
    mask: ?PlaneInfo,
    mask_enabled: bool,
    adjustment: ?Settings,
    // Added later, so older files do not have them.
    matrix: ?transform.Matrix = null,
    shape: ?source.Shape = null,
    text: ?source.Text = null,
    cover: ?source.Cover = null,
    texture: ?PlaneInfo = null,
    style: ?style.Style = null,
    clip: bool = false,
    through: bool = false,
    fill: f32 = 1,
    table: ?PlaneInfo = null,
    filters: []const Kept = &.{},
    filter_mask: ?PlaneInfo = null,
    lock_alpha: bool = false,
    lock_pixels: bool = false,
    lock_position: bool = false,
    label: doc.Label = .none,
    link: u32 = 0,
    delay: u32 = 0,
};
const SavedInfo = struct { name: []const u8, plane: PlaneInfo };
const Manifest = struct {
    width: i32,
    height: i32,
    active: u32,
    next_id: u32,
    selection: ?PlaneInfo,
    nodes: []const NodeInfo,
    // Added later, so older files do not have them.
    saved: []const SavedInfo = &.{},
    versions: []const doc.Version = &.{},
    guides: []const doc.Guide = &.{},
    slices: []const doc.Slice = &.{},
    info: []const u8 = &.{},
    deep: bool = false,
};

fn put(gpa: Allocator, out: *std.ArrayList(u8), v: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    try out.appendSlice(gpa, &b);
}

const Tiles = std.AutoArrayHashMapUnmanaged(u32, *tile.Tile);

fn describe(arena: Allocator, p: *const Plane, tiles: *Tiles) !PlaneInfo {
    const out = try arena.alloc([3]i64, p.tiles.count());
    var it = p.tiles.iterator();
    var i: usize = 0;
    while (it.next()) |e| : (i += 1) {
        out[i] = .{ e.key_ptr.x, e.key_ptr.y, e.value_ptr.*.gen };
        try tiles.put(arena, e.value_ptr.*.gen, e.value_ptr.*);
    }
    return .{ .fill = p.fill, .tiles = out };
}

/// `manifest` leaves the tiles out, for callers that store them separately.
pub const Encoding = enum(u32) { compressed, raw, manifest };

/// Writes a file one tile at a time. `d` must stay unchanged until the end.
pub const Writer = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    out: std.ArrayList(u8) = .empty,
    tiles: Tiles = .empty,
    at: usize = 0,
    raw: bool,

    pub fn init(gpa: Allocator, d: *const Document, encoding: Encoding) !Writer {
        var w: Writer = .{ .gpa = gpa, .arena = .init(gpa), .raw = encoding == .raw };
        errdefer w.deinit();
        const arena = w.arena.allocator();
        const infos = try arena.alloc(NodeInfo, d.nodes.items.len);
        for (infos, d.nodes.items) |*o, *n| o.* = .{
            .id = n.id,
            .parent = n.parent,
            .kind = n.kind,
            .name = n.name,
            .visible = n.visible,
            .locked = n.locked,
            .opacity = n.opacity,
            .mode = n.mode,
            .x = n.x,
            .y = n.y,
            // Fill layers are drawn again when the file opens.
            .pixels = if (n.source != null and n.source.?.what == .cover) .{ .fill = 0, .tiles = &.{} } else try describe(arena, &n.pixels, &w.tiles),
            .mask = if (n.mask) |*m| try describe(arena, m, &w.tiles) else null,
            .mask_enabled = n.mask_enabled,
            .adjustment = if (n.adjustment) |*a| commands.settingsOf(a) else null,
            .matrix = if (n.source) |s| s.matrix else null,
            .shape = if (n.source) |s| (if (s.what == .shape) s.what.shape else null) else null,
            .text = if (n.source) |s| (if (s.what == .text) s.what.text else null) else null,
            .cover = if (n.source) |s| (if (s.what == .cover) s.what.cover else null) else null,
            .style = n.style,
            .clip = n.clip,
            .through = n.through,
            .fill = n.fill,
            .table = if (n.table) |*p| try describe(arena, p, &w.tiles) else null,
            .texture = if (n.texture) |*p| try describe(arena, p, &w.tiles) else null,
            .filters = n.filters,
            .lock_alpha = n.lock_alpha,
            .lock_pixels = n.lock_pixels,
            .lock_position = n.lock_position,
            .label = n.label,
            .link = n.link,
            .delay = n.delay,
            .filter_mask = if (n.filter_mask) |*m| try describe(arena, m, &w.tiles) else null,
        };
        const saved = try arena.alloc(SavedInfo, d.saved.items.len);
        for (saved, d.saved.items) |*o, *s| o.* = .{ .name = s.name, .plane = try describe(arena, &s.plane, &w.tiles) };
        const json = try std.json.Stringify.valueAlloc(arena, Manifest{
            .width = d.w,
            .height = d.h,
            .active = d.active,
            .next_id = d.next_id,
            .selection = if (d.selection) |*s| try describe(arena, s, &w.tiles) else null,
            .nodes = infos,
            .saved = saved,
            .versions = d.versions.items,
            .guides = d.guides.items,
            .slices = d.slices.items,
            .info = d.info,
            .deep = d.deep,
        }, .{});
        try w.out.appendSlice(gpa, magic);
        try put(gpa, &w.out, @intCast(json.len));
        try put(gpa, &w.out, std.hash.Crc32.hash(json));
        try w.out.appendSlice(gpa, json);
        if (encoding == .manifest) w.at = w.tiles.count() else try put(gpa, &w.out, @intCast(w.tiles.count()));
        return w;
    }

    pub fn deinit(w: *Writer) void {
        w.out.deinit(w.gpa);
        w.arena.deinit();
    }

    /// Returns whether there is more to write.
    pub fn step(w: *Writer) !bool {
        if (w.at >= w.tiles.count()) return false;
        const gpa = w.gpa;
        const t = w.tiles.values()[w.at];
        const packed_ = if (w.raw) t.whole() else try deflate(gpa, t.whole());
        defer if (!w.raw) gpa.free(packed_);
        try put(gpa, &w.out, t.gen);
        try w.out.append(gpa, @intCast(t.whole().len / (tile.size * tile.size)));
        try w.out.append(gpa, if (w.raw) 0 else 1);
        try put(gpa, &w.out, @intCast(packed_.len));
        try put(gpa, &w.out, std.hash.Crc32.hash(packed_));
        try w.out.appendSlice(gpa, packed_);
        w.at += 1;
        return w.at < w.tiles.count();
    }
};

pub fn save(gpa: Allocator, d: *const Document, encoding: Encoding) ![]u8 {
    var w: Writer = try .init(gpa, d, encoding);
    defer w.deinit();
    while (try w.step()) {}
    return w.out.toOwnedSlice(gpa);
}

const Reader = struct {
    b: []const u8,
    i: usize = 0,

    fn take(r: *Reader, n: usize) ![]const u8 {
        if (n > r.b.len - r.i) return error.BadFile;
        defer r.i += n;
        return r.b[r.i..][0..n];
    }
    fn int(r: *Reader) !u32 {
        return std.mem.readInt(u32, (try r.take(4))[0..4], .little);
    }
};

const Loaded = std.AutoHashMapUnmanaged(u32, *tile.Tile);

fn restore(gpa: Allocator, info: PlaneInfo, bpp: u8, tiles: *const Loaded) !Plane {
    var p: Plane = .{ .bpp = bpp, .fill = info.fill };
    errdefer p.deinit(gpa);
    for (info.tiles) |t| {
        if (@abs(t[0]) > max_tile or @abs(t[1]) > max_tile) return error.BadFile;
        const src = tiles.get(std.math.cast(u32, t[2]) orelse return error.BadFile) orelse return error.BadFile;
        if (src.data.len != tile.size * tile.size * @as(usize, bpp)) return error.BadFile;
        if (src.low.len > 0) p.deep = true;
        const slot = try p.tiles.getOrPut(gpa, .{ .x = @intCast(t[0]), .y = @intCast(t[1]) });
        if (slot.found_existing) return error.BadFile;
        slot.value_ptr.* = src;
        src.refs += 1;
    }
    return p;
}

pub fn load(gpa: Allocator, bytes: []const u8) doc.Error!Document {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r: Reader = .{ .b = bytes };
    if (!std.mem.eql(u8, try r.take(8), magic)) return error.BadFile;
    const json_len = try r.int();
    const crc = try r.int();
    const json = try r.take(json_len);
    if (std.hash.Crc32.hash(json) != crc) return error.BadFile;
    const m = std.json.parseFromSliceLeaky(Manifest, arena, json, .{}) catch |e|
        return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    doc.checkSize(m.width, m.height) catch return error.BadFile;

    // Tiles are first held by a scratch plane, so that they are released on every path.
    var holder: Plane = .{ .bpp = 4 };
    defer holder.deinit(gpa);
    var tiles: Loaded = .empty;
    const count = try r.int();
    var total: usize = 0;
    for (0..count) |i| {
        const id = try r.int();
        const head = try r.take(2);
        const n = try r.int();
        const sum = try r.int();
        const body = try r.take(n);
        // The bytes of a pixel: with 16 bits, all upper ones of the tile come before the lower ones.
        const deep = head[0] == 2 or head[0] == 8;
        if (!deep and head[0] != 1 and head[0] != 4) return error.BadFile;
        if (std.hash.Crc32.hash(body) != sum) return error.BadFile;
        const size = tile.size * tile.size * @as(usize, head[0]);
        total += size;
        if (total > max_bytes) return error.TooLarge;
        holder.bpp = if (deep) head[0] / 2 else head[0];
        const t = try holder.writable(gpa, .{ .x = @intCast(i & 0xffff), .y = @intCast(i >> 16) });
        if (deep) try t.deepen(gpa);
        switch (head[1]) {
            0 => {
                if (n != size) return error.BadFile;
                @memcpy(t.whole(), body);
            },
            1 => {
                var in: std.Io.Reader = .fixed(body);
                const window = try arena.alloc(u8, flate.max_window_len);
                defer arena.free(window);
                var z: flate.Decompress = .init(&in, .zlib, window);
                z.reader.readSliceAll(t.whole()) catch return error.BadFile;
            },
            else => return error.BadFile,
        }
        const slot = try tiles.getOrPut(arena, id);
        if (slot.found_existing) return error.BadFile;
        slot.value_ptr.* = t;
    }

    var d: Document = .{ .w = m.width, .h = m.height, .active = m.active, .next_id = m.next_id, .deep = m.deep };
    errdefer d.deinit(gpa);
    if (m.nodes.len > doc.max_nodes) return error.BadFile;
    try d.nodes.ensureTotalCapacity(gpa, m.nodes.len);
    for (m.nodes) |n| {
        if (n.name.len > 255) return error.BadFile;
        d.nodes.appendAssumeCapacity(.{ .id = n.id, .parent = n.parent, .kind = n.kind, .name = try gpa.dupe(u8, n.name) });
        const o = &d.nodes.items[d.nodes.items.len - 1];
        o.visible = n.visible;
        o.locked = n.locked;
        o.opacity = n.opacity;
        o.mode = n.mode;
        o.x = n.x;
        o.y = n.y;
        o.mask_enabled = n.mask_enabled;
        o.pixels = try restore(gpa, n.pixels, 4, &tiles);
        if (n.mask) |i| o.mask = try restore(gpa, i, 1, &tiles);
        if (n.filter_mask) |i| o.filter_mask = try restore(gpa, i, 1, &tiles);
        o.filters = try gpa.dupe(Kept, n.filters);
        if (n.table) |i| o.table = try restore(gpa, i, 4, &tiles);
        if (n.adjustment) |a| o.adjustment = commands.parseSettings(a) catch return error.BadFile;
        o.style = n.style;
        if (n.texture) |i| o.texture = try restore(gpa, i, 4, &tiles);
        o.clip = n.clip;
        if (n.through and n.kind != .group) return error.BadFile;
        o.through = n.through;
        o.fill = n.fill;
        o.lock_alpha = n.lock_alpha;
        o.lock_pixels = n.lock_pixels;
        o.lock_position = n.lock_position;
        o.label = n.label;
        o.link = n.link;
        if (n.delay > doc.max_delay) return error.BadFile;
        o.delay = n.delay;
        if (@as(u8, @intFromBool(n.shape != null)) + @intFromBool(n.text != null) + @intFromBool(n.cover != null) > 1) return error.BadFile;
        const matrix = n.matrix orelse transform.Matrix{};
        if (n.cover) |s| o.source = .{ .matrix = matrix, .what = .{ .cover = s } };
        if (n.shape) |s| o.source = try (source.Source{ .matrix = matrix, .what = .{ .shape = s } }).clone(gpa);
        if (n.text) |s| o.source = try (source.Source{ .matrix = matrix, .what = .{ .text = s } }).clone(gpa);
    }
    if (m.selection) |i| d.selection = try restore(gpa, i, 1, &tiles);
    if (m.guides.len > doc.max_guides) return error.BadFile;
    try d.guides.appendSlice(gpa, m.guides);
    if (m.slices.len > doc.max_slices) return error.BadFile;
    try d.setSlices(gpa, m.slices);
    if (m.info.len > 0 and !exif.valid(m.info)) return error.BadFile;
    d.info = try gpa.dupe(u8, m.info);
    for (m.versions) |v| {
        if (d.version(v.name) != null) return error.BadFile;
        d.keepVersion(gpa, v) catch |e| return if (e == error.OutOfMemory) e else error.BadFile;
    }
    for (m.saved) |s| {
        if (d.find(s.name) != null) return error.BadFile;
        var p = try restore(gpa, s.plane, 1, &tiles);
        defer p.deinit(gpa);
        d.save(gpa, s.name, &p) catch |e| return if (e == error.OutOfMemory) e else error.BadFile;
    }
    // Only layers and masks can have 16 bits.
    for (d.saved.items) |*s| if (s.plane.deep) return error.BadFile;
    if (d.selection) |*s| if (s.deep) return error.BadFile;
    for (d.nodes.items) |*n| for ([2]?*Plane{ if (n.table) |*p| p else null, if (n.texture) |*p| p else null }) |p| {
        if (p) |q| if (q.deep) return error.BadFile;
    };
    try d.settle(gpa);
    try d.validate();
    try style.refresh(gpa, &d);
    return d;
}
