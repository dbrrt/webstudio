//! Reader for 8-bit RGB PSD files, following Adobe's published file format specification.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const blocks = @import("psd_blocks.zig");
const doc = @import("document.zig");
const filter = @import("filter.zig");
const source = @import("source.zig");
const style = @import("style.zig");
const vector = @import("vector.zig");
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
    /// Whether this is a PSB file, the kind for large documents. There, many lengths take eight bytes.
    large: bool = false,

    fn take(r: *Reader, n: usize) ![]const u8 {
        if (n > r.b.len - r.i) return error.BadFile;
        defer r.i += n;
        return r.b[r.i..][0..n];
    }
    fn int(r: *Reader, comptime T: type) !T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .big);
    }
    /// A length in pixels, which has to make sense.
    fn length(r: *Reader) !f32 {
        const v: f64 = @bitCast(try r.int(u64));
        return if (v >= 0 and v < 1e5) @floatCast(v) else error.BadFile;
    }
    fn sub(r: *Reader, n: usize) !Reader {
        return .{ .b = try r.take(n), .large = r.large };
    }
    /// Bytes that say how long a packed row is.
    fn rowSize(r: *const Reader) usize {
        return if (r.large) 4 else 2;
    }
    /// A length that has another size in PSB files.
    fn size(r: *Reader) !usize {
        return if (r.large) std.math.cast(usize, try r.int(u64)) orelse error.BadFile else try r.int(u32);
    }
    fn left(r: *const Reader) usize {
        return r.b.len - r.i;
    }
};

pub const notes_guides = 1032;
const notes_angle = 1037;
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
        // Layers without pixels can have any size.
        if (b.y1 <= b.y0 or b.x1 <= b.x0) return .{};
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

const Channel = struct { id: i16, len: usize };
const Record = struct {
    bounds: Bounds,
    channels: []Channel,
    mode: Mode,
    opacity: u8,
    fill: u8 = 255,
    hidden: bool,
    clip: bool,
    through: bool,
    /// Blocks that say how the layer can be edited: text, adjustments, fills, outlines, lines and effects.
    text: ?[]const u8 = null,
    adjustment: ?struct { key: []const u8, body: []const u8 } = null,
    modern: ?[]const u8 = null,
    fill_key: []const u8 = "",
    fill_body: []const u8 = &.{},
    path: ?[]const u8 = null,
    line: ?[]const u8 = null,
    effects: ?[]const u8 = null,
    older: bool = false,
    name: []const u8,
    section: Section = .none,
    mask: ?Bounds = null,
    mask_fill: u8 = 0,
    mask_off: bool = false,
    /// How much the pixel mask and the outlines hide.
    density: u8 = 255,
    path_density: u8 = 255,
    /// How soft their edges are, in pixels.
    soft: f32 = 0,
    path_soft: f32 = 0,
    /// Which channel has the pixel mask, and whether that is only a picture of the outlines.
    mask_id: i16 = -2,
    mask_drawn: bool = false,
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
    .{ "SoLd", "Smart objects were opened as pixels." },
    .{ "PlLd", "Smart objects were opened as pixels." },
    .{ "PtFl", "Pattern fills were opened as pixels." },
});
const text_lost = "Some text was opened as pixels and cannot be edited as text.";
const adjustment_lost = "Some adjustment layers from this file were left out.";
const adjustment_close = "Some adjustment layers can look a little different than in the program that made the file.";
const fill_lost = "Some fill layers were opened as pixels.";

/// Blocks whose length has another size in PSB files.
const long = std.StaticStringMap(void).initComptime(.{
    .{"LMsk"}, .{"Lr16"}, .{"Lr32"}, .{"Layr"}, .{"Mt16"}, .{"Mt32"}, .{"Mtrn"},
    .{"Alph"}, .{"FMsk"}, .{"lnk2"}, .{"FEid"}, .{"FXid"}, .{"PxSD"},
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
    for (channels) |*c| c.* = .{ .id = try r.int(i16), .len = try r.size() };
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
        const flags = (try mask.take(1))[0];
        out.mask_off = flags & 2 != 0;
        out.mask_drawn = flags & 8 != 0;
        const both = for (channels) |c| {
            if (c.id == -3) break true;
        } else false;
        if (both and mask.left() >= 18) {
            // The pixel mask by itself, next to the one that has the outlines too.
            out.mask_off = (try mask.take(1))[0] & 2 != 0;
            out.mask_fill = (try mask.take(1))[0];
            out.mask = try Bounds.read(&mask);
            out.mask_id = -3;
        }
        if (flags & 16 != 0 and mask.left() > 0) {
            const has = (try mask.take(1))[0];
            if (has & 1 != 0) out.density = (try mask.take(1))[0];
            if (has & 2 != 0) out.soft = try mask.length();
            if (has & 4 != 0) out.path_density = (try mask.take(1))[0];
            if (has & 8 != 0) out.path_soft = try mask.length();
        }
    }
    _ = try extra.take(try extra.int(u32));
    const len = (try extra.take(1))[0];
    const name = try extra.take(len);
    _ = try extra.take(@min(extra.left(), (4 - (@as(usize, len) + 1) % 4) % 4));
    if (len > 0 and std.unicode.utf8ValidateSlice(name)) out.name = name;
    while (extra.left() >= 12) {
        _ = try extra.take(4);
        const k = try extra.take(4);
        const size = if (long.has(k)) try extra.size() else try extra.int(u32);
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
            // The record says normal for groups that show what is below them. Their real mode is here.
            if (out.section == .folder and body.left() >= 8) {
                _ = try body.take(4);
                const own = try body.take(4);
                out.through = std.mem.eql(u8, own, "pass");
                out.mode = modes.get(own) orelse .normal;
            }
        } else if (std.mem.eql(u8, k, "iOpa")) {
            out.fill = (try body.take(1))[0];
        } else if (blocks.adjustments.has(k)) {
            out.adjustment = .{ .key = k, .body = body.b };
        } else if (std.mem.eql(u8, k, "CgEd")) {
            out.modern = body.b;
        } else if (std.mem.eql(u8, k, "TySh")) {
            out.text = body.b;
        } else if (std.mem.eql(u8, k, "SoCo") or std.mem.eql(u8, k, "GdFl")) {
            out.fill_key = k;
            out.fill_body = body.b;
        } else if (std.mem.eql(u8, k, "vscg") and size > 4) {
            // Newer files say here how a shape is filled.
            out.fill_key = body.b[0..4];
            out.fill_body = body.b[4..];
        } else if (std.mem.eql(u8, k, "vmsk") or std.mem.eql(u8, k, "vsms")) {
            out.path = body.b;
        } else if (std.mem.eql(u8, k, "vstk")) {
            out.line = body.b;
        } else if (std.mem.eql(u8, k, "lfx2") or std.mem.eql(u8, k, "lmfx")) {
            // The newer block has all effects when a kind is there more than once.
            if (out.effects == null or k[1] == 'm') out.effects = body.b;
        } else if (std.mem.eql(u8, k, "lrFX")) {
            out.older = true;
        } else if (lost.get(k)) |message| w.add(message);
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
        var row = try data.sub(if (sizes.?.large) try sizes.?.int(u32) else try sizes.?.int(u16));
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
    var sizes: ?Reader = if (c == 1) try r.sub(high * r.rowSize()) else null;
    try rows(r, c, wide, high, if (sizes) |*s| s else null, out, step);
}

pub fn load(gpa: Allocator, bytes: []const u8, w: *Warnings) doc.Error!Document {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r: Reader = .{ .b = bytes };
    if (!std.mem.eql(u8, try r.take(4), "8BPS")) return error.BadFile;
    const version = try r.int(u16);
    if (version != 1 and version != 2) return error.Unsupported;
    r.large = version == 2;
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
    var angle: f32 = 120;
    readNotes(gpa, &d, &notes, &angle) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory;
    var layers = try r.sub(try r.size());
    if (layers.left() >= 4) {
        var info = try layers.sub(try layers.size());
        if (info.left() >= 2) try readLayers(gpa, arena, &d, &info, w, angle);
    }
    if (d.nodes.items.len == 0) try merged(gpa, &d, &r, channels);
    d.active = d.nodes.items[d.nodes.items.len - 1].id;
    try d.validate();
    try style.refresh(gpa, &d);
    return d;
}

/// The flattened image that every file has, as the program that wrote it saw the layers.
pub fn flattened(gpa: Allocator, bytes: []const u8) doc.Error!Document {
    var r: Reader = .{ .b = bytes };
    _ = try r.take(4);
    r.large = try r.int(u16) == 2;
    _ = try r.take(6);
    const channels = try r.int(u16);
    const h = try r.int(u32);
    const wide = try r.int(u32);
    try doc.checkSize(wide, h);
    if (try r.int(u16) != 8 or try r.int(u16) != 3) return error.Unsupported;
    for (0..2) |_| _ = try r.take(try r.int(u32));
    _ = try r.take(try r.size());
    var d: Document = .{ .w = @intCast(wide), .h = @intCast(h) };
    errdefer d.deinit(gpa);
    try merged(gpa, &d, &r, channels);
    return d;
}

/// What a PSD file keeps next to the picture. Of this, the guides and the direction of the light are read.
fn readNotes(gpa: Allocator, d: *Document, r: *Reader, angle: *f32) !void {
    while (r.left() > 0) {
        _ = try r.take(4);
        const id = try r.int(u16);
        const name: usize = (try r.take(1))[0];
        _ = try r.take(name + (name + 1) % 2);
        const size = try r.int(u32);
        var data = try r.sub(size);
        if (size % 2 == 1) _ = try r.take(@min(1, r.left()));
        if (id == notes_angle and size >= 4) angle.* = @floatFromInt(@rem(try data.int(i32), 360));
        if (id != notes_guides) continue;
        _ = try data.take(12);
        for (0..@min(try data.int(u32), doc.max_guides)) |_| {
            const at = try data.int(i32);
            const g: doc.Guide = .{ .axis = if ((try data.take(1))[0] == 0) .x else .y, .at = @divFloor(at +| guide_unit / 2, guide_unit) };
            if (g.valid()) try d.guides.append(gpa, g);
        }
    }
}

fn readLayers(gpa: Allocator, arena: Allocator, d: *Document, r: *Reader, w: *Warnings, angle: f32) doc.Error!void {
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
            const made = if (rec.adjustment) |a| blocks.readAdjustment(gpa, arena, a.key, a.body, rec.modern) catch |e| (if (e == error.OutOfMemory) return error.OutOfMemory else null) else null;
            if (rec.adjustment != null and made == null) w.add(adjustment_lost);
            n = d.add(gpa, if (made != null) .adjustment else .pixel, "Layer") catch |e| {
                if (made) |m| if (m.table) |p| {
                    var own = p;
                    own.deinit(gpa);
                };
                return e;
            };
            if (made) |m| {
                n.adjustment = m.adjustment;
                n.table = m.table;
                if (m.close) w.add(adjustment_close);
            }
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
        // Nothing can be clipped to an adjustment here.
        const base = &loose[depth];
        if (!rec.clip) base.* = rec.adjustment != null;
        n.clip = rec.clip and !base.*;
        const px: ?[]u8 = if (rec.bounds.empty() or n.kind != .pixel) null else try gpa.alloc(u8, rec.bounds.count() * 4);
        defer if (px) |p| gpa.free(p);
        if (px) |p| @memset(p, 255);
        for (rec.channels) |c| {
            var data = try r.sub(c.len);
            if (c.id >= -1 and c.id <= 2) {
                const at: usize = if (c.id == -1) 3 else @intCast(c.id);
                if (px) |p| try channel(&data, rec.bounds, p[at..], 4);
            } else if (c.id == rec.mask_id and !(c.id == -2 and rec.mask_drawn and rec.path != null)) {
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
            }
        }
        if (n.mask) |*m| {
            if (rec.soft > 0) try soften(gpa, d, m, rec.soft);
            if (rec.density < 255) try weaken(gpa, m, rec.density);
        }
        if (px) |p| {
            try n.pixels.write(gpa, rec.bounds.rect(), p);
            n.pixels.trim(gpa);
        }
        try describe(gpa, arena, d, n, &rec, w, angle);
    }
    if (depth != 0) return error.BadFile;
}

/// Makes a layer editable where its blocks can be understood. Damage in them costs only that.
fn describe(gpa: Allocator, arena: Allocator, d: *Document, n: *doc.Node, rec: *const Record, w: *Warnings, angle: f32) doc.Error!void {
    const wide: f32 = @floatFromInt(d.w);
    const high: f32 = @floatFromInt(d.h);
    const outlines = if (rec.path) |b| try orNull(blocks.readPath(arena, b, wide, high)) else null;
    var used = false;
    if (n.kind == .pixel) {
        if (rec.text) |b| {
            if (try orNull(blocks.readText(arena, b))) |t| {
                // The pixels from the file stay until the text changes.
                n.source = try t.source.clone(gpa);
                if (!t.font) w.add("Some fonts in this file are not here. Text keeps its look until you change it. Add the font first, or choose another one.");
            } else w.add(text_lost);
        } else if (rec.fill_body.len > 0) {
            if (try orNull(blocks.readFill(arena, rec.fill_key, rec.fill_body, wide, high))) |f| {
                var made: source.Source = .{ .what = .{ .cover = f.cover.? } };
                if (outlines) |o| {
                    var s: source.Shape = .{ .kind = .path, .outlines = o, .fill = f.cover.?.color };
                    if (f.fade) |v| s.fade = .{ .end = v.end, .opacity = v.opacity, .end_opacity = v.end_opacity, .angle = v.angle, .radial = v.radial };
                    if (rec.line) |b| if (blocks.readStroke(arena, b, &s)) |all| {
                        if (!all) w.add("Lines around some shapes were simplified.");
                    } else |e| if (e == error.OutOfMemory) return error.OutOfMemory;
                    made.what = .{ .shape = s };
                    used = true;
                }
                if (made.valid()) {
                    n.source = try made.clone(gpa);
                    if (made.what == .shape) {
                        const px = try source.render(gpa, made);
                        n.pixels.deinit(gpa);
                        n.pixels = px;
                    }
                } else used = false;
            } else w.add(fill_lost);
        }
    }
    if (outlines) |o| if (!used) try maskWith(gpa, d, n, o, rec);
    if (rec.effects) |b| {
        const e: blocks.Effects = blocks.readStyle(arena, b, angle) catch |e| (if (e == error.OutOfMemory) return error.OutOfMemory else .{ .lost = true });
        if (e.lost) w.add("Some layer effects were left out.");
        if (e.changed) w.add("Some layer effects were simplified.");
        if (e.style) |s| if (n.kind != .adjustment) {
            n.style = s;
            // Groups with effects are pictures of their own.
            n.through = false;
        };
    } else if (rec.older) w.add("Some layer effects were left out.");
}

fn orNull(r: anytype) error{OutOfMemory}!@typeInfo(@TypeOf(r)).error_union.payload {
    return r catch |e| if (e == error.OutOfMemory) error.OutOfMemory else null;
}

/// Makes a mask hide less.
fn weaken(gpa: Allocator, m: *tile.Plane, density: u8) !void {
    const less = struct {
        fn f(v: u8, k: u32) u8 {
            return @intCast(255 - ((255 - @as(u32, v)) * k + 127) / 255);
        }
    }.f;
    m.fill = less(m.fill, density);
    var it = m.tiles.keyIterator();
    while (it.next()) |k| for ((try m.writable(gpa, k.*)).data) |*v| {
        v.* = less(v.*, density);
    };
}

/// Blurs a mask, over the area of the document.
fn soften(gpa: Allocator, d: *const Document, m: *tile.Plane, by: f32) !void {
    const w: usize = @intCast(d.w);
    const h: usize = @intCast(d.h);
    const row = try gpa.alloc(u8, w);
    defer gpa.free(row);
    const px = try gpa.alloc(filter.Px, w * h);
    defer gpa.free(px);
    for (0..h) |y| {
        m.read(.{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 }, row);
        for (px[y * w ..][0..w], row) |*p, v| p.* = @splat(@as(u16, v) * 257);
    }
    try filter.blur(gpa, px, w, h, @min(by, 1000), true);
    for (0..h) |y| {
        for (px[y * w ..][0..w], row) |p, *v| v.* = @intCast((@as(u32, p[3]) + 128) / 257);
        try m.write(gpa, .{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 }, row);
    }
}

/// Hides what is outside of the outlines, in addition to the mask that is there.
fn maskWith(gpa: Allocator, d: *const Document, n: *doc.Node, o: []const vector.Outline, rec: *const Record) doc.Error!void {
    var area = try source.render(gpa, .{ .what = .{ .shape = .{ .kind = .path, .outlines = o, .fill = .{ 255, 255, 255 } } } });
    defer area.deinit(gpa);
    const w: usize = @intCast(d.w);
    const row = try gpa.alloc(u8, w * 5);
    defer gpa.free(row);
    var m: tile.Plane = .{ .bpp = 1 };
    errdefer m.deinit(gpa);
    const out = row[w * 4 ..];
    for (0..@intCast(d.h)) |y| {
        const line: tile.Rect = .{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 };
        area.read(line, row[0 .. w * 4]);
        for (out, 0..) |*v, x| v.* = row[x * 4 + 3];
        try m.write(gpa, line, out);
    }
    if (rec.path_soft > 0) try soften(gpa, d, &m, rec.path_soft);
    if (rec.path_density < 255) try weaken(gpa, &m, rec.path_density);
    if (n.mask) |*had| {
        if (n.mask_enabled) for (0..@intCast(d.h)) |y| {
            const line: tile.Rect = .{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 };
            m.read(line, out);
            had.read(line, row[0..w]);
            for (out, row[0..w]) |*v, k| v.* = @intCast((@as(u32, v.*) * k + 127) / 255);
            try m.write(gpa, line, out);
        };
        had.deinit(gpa);
    }
    n.mask = m;
    n.mask_enabled = true;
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
    var sizes: ?Reader = if (c == 1) try r.sub(h * r.rowSize() * channels) else null;
    // Channels past the third are saved selections as often as transparency, so they are ignored.
    for (0..3) |i| try rows(r, c, w, h, if (sizes) |*s| s else null, px[i..], 4);
    const n = try d.add(gpa, .pixel, "Background");
    try n.pixels.write(gpa, d.canvas(), px);
}
