//! Reader for 8-bit RGB PSD files, following Adobe's published file format specification.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const Mode = @import("blend.zig").Mode;

/// What could not be kept, as fixed messages without duplicates.
pub const Warnings = struct {
    items: [16][]const u8 = undefined,
    len: usize = 0,

    pub fn add(w: *Warnings, s: []const u8) void {
        for (w.items[0..w.len]) |x| if (std.mem.eql(u8, x, s)) return;
        if (w.len < w.items.len) {
            w.items[w.len] = s;
            w.len += 1;
        }
    }
};

const Reader = struct {
    b: []const u8,
    i: usize = 0,

    fn take(r: *Reader, n: usize) ![]const u8 {
        if (n > r.b.len - r.i) return error.BadFile;
        defer r.i += n;
        return r.b[r.i..][0..n];
    }
    fn int(r: *Reader, comptime T: type) !T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .big);
    }
    fn sub(r: *Reader, n: usize) !Reader {
        return .{ .b = try r.take(n) };
    }
    fn left(r: *const Reader) usize {
        return r.b.len - r.i;
    }
};

pub const notes_guides = 1032;
/// Guides are placed in parts of a pixel.
pub const guide_unit = 32;

const Section = enum { none, folder, end };
const Bounds = struct {
    y0: i32 = 0,
    x0: i32 = 0,
    y1: i32 = 0,
    x1: i32 = 0,

    fn read(r: *Reader) !Bounds {
        const b: Bounds = .{ .y0 = try r.int(i32), .x0 = try r.int(i32), .y1 = try r.int(i32), .x1 = try r.int(i32) };
        for ([4]i32{ b.y0, b.x0, b.y1, b.x1 }) |v| if (@abs(@as(i64, v)) > 1 << 20) return error.BadFile;
        if (b.y1 < b.y0 or b.x1 < b.x0) return error.BadFile;
        if (!b.empty()) try doc.checkSize(b.x1 - b.x0, b.y1 - b.y0);
        return b;
    }
    fn empty(b: Bounds) bool {
        return b.x1 == b.x0 or b.y1 == b.y0;
    }
    fn rect(b: Bounds) tile.Rect {
        return .{ .x = b.x0, .y = b.y0, .w = b.x1 - b.x0, .h = b.y1 - b.y0 };
    }
    fn count(b: Bounds) usize {
        return @as(usize, @intCast(b.x1 - b.x0)) * @as(usize, @intCast(b.y1 - b.y0));
    }
};

const Channel = struct { id: i16, len: u32 };
const Record = struct {
    bounds: Bounds,
    channels: []Channel,
    mode: Mode,
    opacity: u8,
    fill: u8 = 255,
    hidden: bool,
    clip: bool,
    through: bool,
    /// Whether this was an adjustment, which is not kept.
    adjusts: bool = false,
    name: []const u8,
    section: Section = .none,
    mask: ?Bounds = null,
    mask_fill: u8 = 0,
    mask_off: bool = false,
};

const modes = std.StaticStringMap(Mode).initComptime(.{
    .{ "norm", .normal },      .{ "mul ", .multiply },     .{ "scrn", .screen },       .{ "over", .overlay },
    .{ "dark", .darken },      .{ "lite", .lighten },      .{ "div ", .color_dodge },  .{ "idiv", .color_burn },
    .{ "hLit", .hard_light },  .{ "sLit", .soft_light },   .{ "diff", .difference },   .{ "smud", .exclusion },
    .{ "hue ", .hue },         .{ "sat ", .saturation },   .{ "colr", .color },        .{ "lum ", .luminosity },
    .{ "fsub", .subtract },    .{ "fdiv", .divide },       .{ "dkCl", .darker_color }, .{ "lgCl", .lighter_color },
    .{ "vLit", .vivid_light }, .{ "lLit", .linear_light }, .{ "pLit", .pin_light },    .{ "hMix", .hard_mix },
    .{ "lddg", .add },         .{ "lbrn", .linear_burn },
});

pub fn modeKey(m: Mode) []const u8 {
    for (modes.values(), modes.keys()) |v, k| if (v == m) return k;
    unreachable;
}

const lost = std.StaticStringMap([]const u8).initComptime(.{
    .{ "TySh", "Text was opened as pixels and cannot be edited as text." },
    .{ "lfx2", "Layer effects were left out." },
    .{ "lrFX", "Layer effects were left out." },
    .{ "SoLd", "Smart objects were opened as pixels." },
    .{ "PlLd", "Smart objects were opened as pixels." },
    .{ "vmsk", "Vector masks were left out." },
    .{ "vsms", "Vector masks were left out." },
    .{ "SoCo", "Fill layers were left out or opened as pixels." },
    .{ "GdFl", "Fill layers were left out or opened as pixels." },
    .{ "PtFl", "Fill layers were left out or opened as pixels." },
    .{ "levl", "Adjustment layers from this file were left out." },
    .{ "curv", "Adjustment layers from this file were left out." },
    .{ "hue2", "Adjustment layers from this file were left out." },
    .{ "brit", "Adjustment layers from this file were left out." },
    .{ "blnc", "Adjustment layers from this file were left out." },
    .{ "expA", "Adjustment layers from this file were left out." },
    .{ "vibA", "Adjustment layers from this file were left out." },
    .{ "blwh", "Adjustment layers from this file were left out." },
    .{ "phfl", "Adjustment layers from this file were left out." },
    .{ "mixr", "Adjustment layers from this file were left out." },
    .{ "selc", "Adjustment layers from this file were left out." },
    .{ "grdm", "Adjustment layers from this file were left out." },
    .{ "nvrt", "Adjustment layers from this file were left out." },
    .{ "post", "Adjustment layers from this file were left out." },
    .{ "thrs", "Adjustment layers from this file were left out." },
    .{ "clrL", "Adjustment layers from this file were left out." },
});

fn utf16(arena: Allocator, r: *Reader) ![]const u8 {
    const n = try r.int(u32);
    if (n > r.left() / 2) return error.BadFile;
    const units = try arena.alloc(u16, n);
    for (units) |*u| u.* = std.mem.nativeToLittle(u16, try r.int(u16));
    const end = std.mem.indexOfScalar(u16, units, 0) orelse units.len;
    return std.unicode.utf16LeToUtf8Alloc(arena, units[0..end]) catch |e|
        if (e == error.OutOfMemory) error.OutOfMemory else "Layer";
}

fn record(arena: Allocator, r: *Reader, w: *Warnings) !Record {
    const bounds = try Bounds.read(r);
    const n = try r.int(u16);
    if (n > 56) return error.BadFile;
    const channels = try arena.alloc(Channel, n);
    for (channels) |*c| c.* = .{ .id = try r.int(i16), .len = try r.int(u32) };
    if (!std.mem.eql(u8, try r.take(4), "8BIM")) return error.BadFile;
    const key = try r.take(4);
    var out: Record = .{
        .bounds = bounds,
        .channels = channels,
        .mode = modes.get(key) orelse .normal,
        .opacity = (try r.take(1))[0],
        .hidden = undefined,
        .clip = undefined,
        .through = std.mem.eql(u8, key, "pass"),
        .name = "Layer",
    };
    if (!out.through and modes.get(key) == null) w.add("Some blend modes were replaced with Normal.");
    out.clip = (try r.take(1))[0] != 0;
    out.hidden = (try r.take(1))[0] & 2 != 0;
    _ = try r.take(1);
    var extra = try r.sub(try r.int(u32));
    var mask = try extra.sub(try extra.int(u32));
    if (mask.left() >= 18) {
        out.mask = try Bounds.read(&mask);
        out.mask_fill = (try mask.take(1))[0];
        out.mask_off = (try mask.take(1))[0] & 2 != 0;
    }
    _ = try extra.take(try extra.int(u32));
    const len = (try extra.take(1))[0];
    const name = try extra.take(len);
    _ = try extra.take(@min(extra.left(), (4 - (@as(usize, len) + 1) % 4) % 4));
    if (len > 0 and std.unicode.utf8ValidateSlice(name)) out.name = name;
    while (extra.left() >= 12) {
        _ = try extra.take(4);
        const k = try extra.take(4);
        const size = try extra.int(u32);
        var body = try extra.sub(size);
        if (size % 2 == 1 and extra.left() > 0) _ = try extra.take(1);
        if (std.mem.eql(u8, k, "luni")) {
            const s = try utf16(arena, &body);
            if (s.len > 0 and s.len <= 255) out.name = s;
        } else if (std.mem.eql(u8, k, "lsct")) {
            out.section = switch (try body.int(u32)) {
                1, 2 => .folder,
                3 => .end,
                else => .none,
            };
        } else if (std.mem.eql(u8, k, "iOpa")) {
            out.fill = (try body.take(1))[0];
        } else if (lost.get(k)) |message| {
            w.add(message);
            if (std.mem.startsWith(u8, message, "Adjustment")) out.adjusts = true;
        }
    }
    return out;
}

/// Decodes rows into every `step`-th byte of `out`.
fn rows(data: *Reader, compression: u16, wide: usize, high: usize, sizes: ?*Reader, out: []u8, step: usize) !void {
    for (0..high) |y| {
        var o: usize = 0;
        if (compression == 0) {
            for (try data.take(wide), 0..) |v, x| out[(y * wide + x) * step] = v;
            continue;
        }
        var row = try data.sub(try sizes.?.int(u16));
        while (o < wide and row.left() > 0) {
            const c: i8 = @bitCast((try row.take(1))[0]);
            if (c == -128) continue;
            if (c >= 0) {
                const n = @as(usize, @intCast(c)) + 1;
                if (n > wide - o) return error.BadFile;
                for (try row.take(n), 0..) |v, x| out[(y * wide + o + x) * step] = v;
                o += n;
            } else {
                const n = @as(usize, @intCast(-@as(i16, c))) + 1;
                if (n > wide - o) return error.BadFile;
                const v = (try row.take(1))[0];
                for (0..n) |x| out[(y * wide + o + x) * step] = v;
                o += n;
            }
        }
        if (o != wide) return error.BadFile;
    }
}

fn channel(r: *Reader, b: Bounds, out: []u8, step: usize) !void {
    const c = try r.int(u16);
    if (c > 1) return error.Unsupported;
    const wide: usize = @intCast(b.x1 - b.x0);
    const high: usize = @intCast(b.y1 - b.y0);
    var sizes: ?Reader = if (c == 1) try r.sub(high * 2) else null;
    try rows(r, c, wide, high, if (sizes) |*s| s else null, out, step);
}

pub fn load(gpa: Allocator, bytes: []const u8, w: *Warnings) doc.Error!Document {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r: Reader = .{ .b = bytes };
    if (!std.mem.eql(u8, try r.take(4), "8BPS")) return error.BadFile;
    if (try r.int(u16) != 1) return error.Unsupported;
    _ = try r.take(6);
    const channels = try r.int(u16);
    const h = try r.int(u32);
    const wide = try r.int(u32);
    try doc.checkSize(wide, h);
    if (try r.int(u16) != 8 or try r.int(u16) != 3) return error.Unsupported;
    _ = try r.take(try r.int(u32));
    var notes = try r.sub(try r.int(u32));
    var d: Document = .{ .w = @intCast(wide), .h = @intCast(h) };
    errdefer d.deinit(gpa);
    // The picture is whole without them, so damage here only loses what it hits.
    readNotes(gpa, &d, &notes) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory;
    var layers = try r.sub(try r.int(u32));
    if (layers.left() >= 4) {
        var info = try layers.sub(try layers.int(u32));
        if (info.left() >= 2) try readLayers(gpa, arena, &d, &info, w);
    }
    if (d.nodes.items.len == 0) try merged(gpa, &d, &r, channels);
    d.active = d.nodes.items[d.nodes.items.len - 1].id;
    try d.validate();
    return d;
}

/// What a PSD file keeps next to the picture. Of this, the guides are read.
fn readNotes(gpa: Allocator, d: *Document, r: *Reader) !void {
    while (r.left() > 0) {
        _ = try r.take(4);
        const id = try r.int(u16);
        const name: usize = (try r.take(1))[0];
        _ = try r.take(name + (name + 1) % 2);
        const size = try r.int(u32);
        var data = try r.sub(size);
        if (size % 2 == 1) _ = try r.take(@min(1, r.left()));
        if (id != notes_guides) continue;
        _ = try data.take(12);
        for (0..@min(try data.int(u32), doc.max_guides)) |_| {
            const at = try data.int(i32);
            const g: doc.Guide = .{ .axis = if ((try data.take(1))[0] == 0) .x else .y, .at = @divFloor(at +| guide_unit / 2, guide_unit) };
            if (g.valid()) try d.guides.append(gpa, g);
        }
    }
}

fn readLayers(gpa: Allocator, arena: Allocator, d: *Document, r: *Reader, w: *Warnings) doc.Error!void {
    const count = @abs(try r.int(i16));
    if (count > doc.max_nodes) return error.TooLarge;
    const records = try arena.alloc(Record, count);
    for (records) |*o| o.* = try record(arena, r, w);

    // Records run bottom to top: a group's end marker comes first and its folder record last.
    var stack: [doc.max_depth]u32 = undefined;
    var depth: usize = 0;
    // Whether the layer that others can be clipped to was not kept, at each depth.
    var loose: [doc.max_depth + 1]bool = @splat(false);
    for (records) |rec| {
        if (rec.section == .end) {
            if (depth < stack.len) loose[depth + 1] = false;
            if (depth == stack.len) return error.Unsupported;
            d.active = 0;
            const g = try d.add(gpa, .group, "Group");
            g.parent = if (depth == 0) 0 else stack[depth - 1];
            stack[depth] = g.id;
            depth += 1;
            for (rec.channels) |c| _ = try r.take(c.len);
            continue;
        }
        var n: *doc.Node = undefined;
        if (rec.section == .folder) {
            if (depth == 0) return error.BadFile;
            depth -= 1;
            n = try d.node(stack[depth]);
        } else {
            d.active = 0;
            n = try d.add(gpa, .pixel, "Layer");
            n.parent = if (depth == 0) 0 else stack[depth - 1];
        }
        n.setName(gpa, rec.name) catch |e| if (e == error.OutOfMemory) return e;
        n.visible = !rec.hidden;
        n.opacity = @as(f32, @floatFromInt(rec.opacity)) / 255;
        // Without effects, groups need only one opacity.
        const fill = @as(f32, @floatFromInt(rec.fill)) / 255;
        if (n.kind == .pixel) n.fill = fill else n.opacity *= fill;
        n.mode = rec.mode;
        n.through = rec.through and n.kind == .group;
        // What was clipped to an adjustment would disappear with it.
        const base = &loose[depth];
        if (!rec.clip) base.* = rec.adjusts;
        n.clip = rec.clip and !base.*;
        const px: ?[]u8 = if (rec.bounds.empty() or n.kind != .pixel) null else try gpa.alloc(u8, rec.bounds.count() * 4);
        defer if (px) |p| gpa.free(p);
        if (px) |p| @memset(p, 255);
        for (rec.channels) |c| {
            var data = try r.sub(c.len);
            if (c.id >= -1 and c.id <= 2) {
                const at: usize = if (c.id == -1) 3 else @intCast(c.id);
                if (px) |p| try channel(&data, rec.bounds, p[at..], 4);
            } else if (c.id == -2) {
                const b = rec.mask orelse return error.BadFile;
                if (n.mask != null) return error.BadFile;
                n.mask = .{ .bpp = 1, .fill = rec.mask_fill };
                n.mask_enabled = !rec.mask_off;
                if (!b.empty()) {
                    const m = try gpa.alloc(u8, b.count());
                    defer gpa.free(m);
                    try channel(&data, b, m, 1);
                    try n.mask.?.write(gpa, b.rect(), m);
                }
            } else if (c.id == -3) w.add("Combined vector and pixel masks were simplified.");
        }
        if (px) |p| {
            try n.pixels.write(gpa, rec.bounds.rect(), p);
            n.pixels.trim(gpa);
        }
    }
    if (depth != 0) return error.BadFile;
}

/// The flattened image, used when a file has no layers.
fn merged(gpa: Allocator, d: *Document, r: *Reader, channels: u16) doc.Error!void {
    if (channels < 3 or channels > 56) return error.BadFile;
    const c = try r.int(u16);
    if (c > 1) return error.Unsupported;
    const w: usize = @intCast(d.w);
    const h: usize = @intCast(d.h);
    const px = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(px);
    @memset(px, 255);
    var sizes: ?Reader = if (c == 1) try r.sub(h * 2 * channels) else null;
    // Channels past the third are saved selections as often as transparency, so they are ignored.
    for (0..3) |i| try rows(r, c, w, h, if (sizes) |*s| s else null, px[i..], 4);
    const n = try d.add(gpa, .pixel, "Background");
    try n.pixels.write(gpa, d.canvas(), px);
}
