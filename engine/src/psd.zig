//! Reader for 8-bit RGB PSD files, following Adobe's published file format specification.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const blocks = @import("psd_blocks.zig");
const color = @import("color.zig");
const tiff = @import("tiff.zig");
const Inflate = @import("inflate.zig").Inflate;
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
pub const notes_profile = 1039;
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

/// How the numbers of a file have to be read.
const Kind = struct {
    bits: u16,
    mode: u16,
    /// How many channels have colors.
    colors: usize,
    space: color.Space,
    /// 256 colors for files that number them: all of red, then green, then blue.
    table: []const u8 = "",

    const indexed = 2;

    fn read(bits: u16, mode: u16) !Kind {
        const k: Kind = .{
            .bits = bits,
            .mode = mode,
            .colors = switch (mode) {
                0, 1, indexed, 8 => 1,
                3, 9 => 3,
                4 => 4,
                else => return error.Unsupported,
            },
            .space = switch (mode) {
                // With two inks, the picture itself is gray.
                0, 1, 8 => .gray,
                4 => .cmyk,
                9 => .lab,
                else => .rgb,
            },
        };
        const good = switch (bits) {
            1 => mode == 0,
            8 => mode != 0,
            16 => mode != 0 and mode != indexed,
            32 => mode == 1 or mode == 3,
            else => false,
        };
        return if (good) k else error.Unsupported;
    }

    /// Turns the channels of a file, with transparency as the last one, into RGB. Takes `raw` over.
    fn finish(k: *const Kind, gpa: Allocator, comptime T: type, raw: []T, c: *color.Converter) ![]T {
        if (k.colors == 3 and k.mode != indexed) {
            c.pixels(T, raw);
            return raw;
        }
        const step = k.colors + 1;
        const out = try gpa.alloc(T, raw.len / step * 4);
        for (0..raw.len / step) |i| {
            const from = raw[i * step ..][0..step];
            const to = out[i * 4 ..][0..4];
            to[3] = from[k.colors];
            if (k.mode == indexed) {
                for (to[0..3], 0..) |*o, j| o.* = k.table[j * 256 + @as(usize, from[0])];
                c.pixels(T, to);
            } else if (k.colors == 1 and c.profile == null) @memset(to[0..3], from[0]) else {
                var in: [4]f32 = @splat(0);
                // Full ink is stored as zero.
                for (in[0..k.colors], from[0..k.colors]) |*o, v| o.* = if (k.space == .cmyk) 1 - color.unit(T, v) else color.unit(T, v);
                to[0..3].* = color.number(T, c.at(in));
            }
        }
        gpa.free(raw);
        return out;
    }
};

fn write(comptime T: type, p: *tile.Plane, gpa: Allocator, r: tile.Rect, px: []const T) !void {
    return if (T == u8) p.write(gpa, r, px) else p.writeWide(gpa, r, px);
}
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
const fill_empty = "Some fill layers are empty, because this editor does not know their kind of fill.";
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

/// The rows of one channel, or of several behind each other.
const Rows = struct {
    compression: u16,
    data: *Reader,
    /// How long each packed row is.
    sizes: Reader = undefined,
    z: ?*Inflate = null,
    row: []u8,
    spare: []u8,
    bits: u16,

    fn init(s: *Rows, gpa: Allocator, data: *Reader, bits: u16, wide: usize, count: usize) !void {
        const c = try data.int(u16);
        if (c > 3) return error.Unsupported;
        const n = (wide * bits + 7) / 8;
        s.* = .{ .compression = c, .data = data, .bits = bits, .row = try gpa.alloc(u8, n), .spare = &.{} };
        errdefer s.deinit(gpa);
        if (c == 3 and bits == 32) s.spare = try gpa.alloc(u8, n);
        if (c == 1) s.sizes = try data.sub(count * data.rowSize());
        if (c < 2) return;
        s.z = try .create(gpa, try data.take(data.left()));
    }

    fn deinit(s: *Rows, gpa: Allocator) void {
        gpa.free(s.row);
        gpa.free(s.spare);
        if (s.z) |z| z.destroy();
    }

    /// Decodes a row into every `step`-th value of `out`. `colored` is false for transparency and masks.
    fn next(s: *Rows, comptime T: type, colored: bool, out: []T, step: usize) !void {
        const row = s.row;
        switch (s.compression) {
            0 => @memcpy(row, try s.data.take(row.len)),
            1 => try unpack(try s.data.sub(if (s.sizes.large) try s.sizes.int(u32) else try s.sizes.int(u16)), row),
            else => try s.z.?.read(row),
        }
        if (s.compression == 3) switch (s.bits) {
            8 => for (1..row.len) |i| {
                row[i] +%= row[i - 1];
            },
            16 => {
                var v: u16 = 0;
                for (0..row.len / 2) |i| {
                    v +%= std.mem.readInt(u16, row[i * 2 ..][0..2], .big);
                    std.mem.writeInt(u16, row[i * 2 ..][0..2], v, .big);
                }
            },
            32 => tiff.gather(row, s.spare, 1, .big),
            else => return error.BadFile,
        };
        const n = (out.len + step - 1) / step;
        switch (s.bits) {
            1 => for (0..n) |x| {
                out[x * step] = if (row[x / 8] >> @intCast(7 - x % 8) & 1 == 1) 0 else std.math.maxInt(T);
            },
            8 => for (0..n) |x| {
                out[x * step] = row[x];
            },
            16 => if (T == u16) for (0..n) |x| {
                out[x * step] = std.mem.readInt(u16, row[x * 2 ..][0..2], .big);
            },
            else => if (T == u16) for (0..n) |x| {
                out[x * step] = tiff.tone(@bitCast(std.mem.readInt(u32, row[x * 4 ..][0..4], .big)), colored);
            },
        }
    }

    fn unpack(from: Reader, out: []u8) !void {
        var row = from;
        var o: usize = 0;
        while (o < out.len and row.left() > 0) {
            const c: i8 = @bitCast((try row.take(1))[0]);
            if (c == -128) continue;
            const n = @as(usize, @abs(@as(i16, c))) + 1;
            if (n > out.len - o) return error.BadFile;
            if (c >= 0) @memcpy(out[o..][0..n], try row.take(n)) else @memset(out[o..][0..n], (try row.take(1))[0]);
            o += n;
        }
        if (o != out.len) return error.BadFile;
    }
};

fn channel(gpa: Allocator, comptime T: type, k: *const Kind, r: *Reader, b: Bounds, colored: bool, out: []T, step: usize) !void {
    const wide: usize = @intCast(b.x1 - b.x0);
    const high: usize = @intCast(b.y1 - b.y0);
    var rows: Rows = undefined;
    try rows.init(gpa, r, k.bits, wide, high);
    defer rows.deinit(gpa);
    for (0..high) |y| try rows.next(T, colored, out[y * wide * step ..][0 .. (wide - 1) * step + 1], step);
}

/// The start of a file, before its layers.
const Start = struct {
    kind: Kind,
    channels: u16,
    d: Document,
    colors: color.Converter,
    /// The light that all layers share.
    angle: f32 = 120,

    fn read(gpa: Allocator, arena: Allocator, r: *Reader, w: *Warnings) !Start {
        if (!std.mem.eql(u8, try r.take(4), "8BPS")) return error.BadFile;
        const version = try r.int(u16);
        if (version != 1 and version != 2) return error.Unsupported;
        r.large = version == 2;
        _ = try r.take(6);
        const channels = try r.int(u16);
        const h = try r.int(u32);
        const wide = try r.int(u32);
        try doc.checkSize(wide, h);
        const bits = try r.int(u16);
        var k: Kind = try .read(bits, try r.int(u16));
        const table = try r.take(try r.int(u32));
        if (k.mode == Kind.indexed) k.table = if (table.len >= 768) table[0..768] else return error.BadFile;
        var notes = try r.sub(try r.int(u32));
        var s: Start = .{ .kind = k, .channels = channels, .d = .{ .w = @intCast(wide), .h = @intCast(h), .deep = bits > 8 }, .colors = undefined };
        errdefer s.d.deinit(gpa);
        var profile: ?[]const u8 = null;
        // The picture is whole without them, so damage here only loses what it hits.
        readNotes(gpa, &s.d, &notes, &s.angle, &profile) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory;
        var ignored = false;
        s.colors = try .init(arena, k.space, profile, bits == 32, &ignored);
        if (ignored) w.add(color.ignored);
        if (k.space == .cmyk) w.add("This file has the colors of printing inks. They were changed to RGB, and very strong ones can look a little different. So can layers that mix with others.");
        if (k.space == .lab) w.add("This file has Lab colors. They were changed to RGB, so layers that mix with others can look a little different.");
        if (k.mode == 8) w.add("The special inks of this file were left out.");
        if (bits == 32) w.add("This file has 32 bits for each channel. It was opened with 16, and everything brighter than white became white.");
        return s;
    }

    /// Reads the flattened image, for a file without layers.
    fn merged(s: *Start, gpa: Allocator, r: *Reader) doc.Error!void {
        return if (s.d.deep) s.mergedAs(gpa, u16, r) else s.mergedAs(gpa, u8, r);
    }

    fn mergedAs(s: *Start, gpa: Allocator, comptime T: type, r: *Reader) doc.Error!void {
        const n = s.kind.colors;
        if (s.channels < n or s.channels > 56) return error.BadFile;
        const w: usize = @intCast(s.d.w);
        const h: usize = @intCast(s.d.h);
        const step = n + 1;
        var px = try gpa.alloc(T, w * h * step);
        defer gpa.free(px);
        @memset(px, std.math.maxInt(T));
        var rows: Rows = undefined;
        try rows.init(gpa, r, s.kind.bits, w, h * s.channels);
        defer rows.deinit(gpa);
        // Channels past the colors are saved selections as often as transparency, so they are ignored.
        for (0..n) |c| for (0..h) |y| try rows.next(T, true, px[y * w * step + c ..][0 .. (w - 1) * step + 1], step);
        px = try s.kind.finish(gpa, T, px, &s.colors);
        const node = try s.d.add(gpa, .pixel, "Background");
        try write(T, &node.pixels, gpa, s.d.canvas(), px);
    }
};

pub fn load(gpa: Allocator, bytes: []const u8, w: *Warnings) doc.Error!Document {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r: Reader = .{ .b = bytes };
    var s: Start = try .read(gpa, arena, &r, w);
    const d = &s.d;
    errdefer d.deinit(gpa);
    var layers = try r.sub(try r.size());
    if (layers.left() >= 4) {
        var info = try layers.sub(try layers.size());
        if (info.left() < 2) {
            // Files with more than 8 bits have their layers in a block behind the settings of masks.
            const name = if (s.kind.bits == 32) "Lr32" else "Lr16";
            if (layers.left() >= 4) _ = try layers.take(try layers.int(u32));
            while (layers.left() >= 12) {
                _ = try layers.take(4);
                const key = try layers.take(4);
                const n = if (long.has(key)) try layers.size() else try layers.int(u32);
                const body = try layers.sub(n);
                _ = try layers.take(@min(layers.left(), (4 - n % 4) % 4));
                if (std.mem.eql(u8, key, name)) info = body;
            }
        }
        if (info.left() >= 2) try if (s.kind.bits > 8) readLayers(gpa, arena, u16, &s, &info, w) else readLayers(gpa, arena, u8, &s, &info, w);
    }
    if (d.nodes.items.len == 0) try s.merged(gpa, &r);
    d.active = d.nodes.items[d.nodes.items.len - 1].id;
    try d.validate();
    try style.refresh(gpa, d);
    return s.d;
}

/// The flattened image that every file has, as the program that wrote it saw the layers.
pub fn flattened(gpa: Allocator, bytes: []const u8) doc.Error!Document {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    var r: Reader = .{ .b = bytes };
    var w: Warnings = .{};
    var s: Start = try .read(gpa, arena_state.allocator(), &r, &w);
    errdefer s.d.deinit(gpa);
    _ = try r.take(try r.size());
    try s.merged(gpa, &r);
    return s.d;
}

/// What a PSD file keeps next to the picture. Of this, the guides, the direction of the light and
/// the color profile are read.
fn readNotes(gpa: Allocator, d: *Document, r: *Reader, angle: *f32, profile: *?[]const u8) !void {
    while (r.left() > 0) {
        _ = try r.take(4);
        const id = try r.int(u16);
        const name: usize = (try r.take(1))[0];
        _ = try r.take(name + (name + 1) % 2);
        const size = try r.int(u32);
        var data = try r.sub(size);
        if (size % 2 == 1) _ = try r.take(@min(1, r.left()));
        if (id == notes_angle and size >= 4) angle.* = @floatFromInt(@rem(try data.int(i32), 360));
        if (id == notes_profile) profile.* = data.b;
        if (id != notes_guides) continue;
        _ = try data.take(12);
        for (0..@min(try data.int(u32), doc.max_guides)) |_| {
            const at = try data.int(i32);
            const g: doc.Guide = .{ .axis = if ((try data.take(1))[0] == 0) .x else .y, .at = @divFloor(at +| guide_unit / 2, guide_unit) };
            if (g.valid()) try d.guides.append(gpa, g);
        }
    }
}

fn readLayers(gpa: Allocator, arena: Allocator, comptime T: type, s: *Start, r: *Reader, w: *Warnings) doc.Error!void {
    const d = &s.d;
    const k = &s.kind;
    const most = std.math.maxInt(T);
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
        // Every color of the file, and transparency.
        const step = k.colors + 1;
        var px: ?[]T = if (rec.bounds.empty() or n.kind != .pixel) null else try gpa.alloc(T, rec.bounds.count() * step);
        defer if (px) |p| gpa.free(p);
        if (px) |p| @memset(p, most);
        for (rec.channels) |c| {
            var data = try r.sub(c.len);
            if (c.id >= -1 and c.id < k.colors) {
                const at: usize = if (c.id == -1) k.colors else @intCast(c.id);
                if (px) |p| try channel(gpa, T, k, &data, rec.bounds, c.id >= 0, p[at..], step);
            } else if (c.id == rec.mask_id and !(c.id == -2 and rec.mask_drawn and rec.path != null)) {
                const b = rec.mask orelse return error.BadFile;
                if (n.mask != null) return error.BadFile;
                n.mask = .{ .bpp = 1, .fill = rec.mask_fill, .deep = d.deep };
                n.mask_enabled = !rec.mask_off;
                if (!b.empty()) {
                    const m = try gpa.alloc(T, b.count());
                    defer gpa.free(m);
                    try channel(gpa, T, k, &data, b, false, m, 1);
                    try write(T, &n.mask.?, gpa, b.rect(), m);
                }
            }
        }
        if (n.mask) |*m| {
            if (rec.soft > 0) try soften(gpa, d, m, rec.soft);
            if (rec.density < 255) try weaken(gpa, m, rec.density);
        }
        if (px) |p| {
            const all = try k.finish(gpa, T, p, &s.colors);
            px = all;
            try write(T, &n.pixels, gpa, rec.bounds.rect(), all);
            n.pixels.trim(gpa);
        }
        try describe(gpa, arena, s, n, &rec, w);
    }
    if (depth != 0) return error.BadFile;
}

/// Makes a layer editable where its blocks can be understood. Damage in them costs only that.
fn describe(gpa: Allocator, arena: Allocator, start: *Start, n: *doc.Node, rec: *const Record, w: *Warnings) doc.Error!void {
    const d = &start.d;
    const colors = &start.colors;
    const wide: f32 = @floatFromInt(d.w);
    const high: f32 = @floatFromInt(d.h);
    const outlines = if (rec.path) |b| try orNull(blocks.readPath(arena, b, wide, high)) else null;
    var used = false;
    if (n.kind == .pixel) {
        if (rec.text) |b| {
            if (try orNull(blocks.readText(arena, b, colors))) |t| {
                // The pixels from the file stay until the text changes.
                n.source = try t.source.clone(gpa);
                if (!t.font) w.add("Some fonts in this file are not here. Text keeps its look until you change it. Add the font first, or choose another one.");
            } else w.add(text_lost);
        } else if (rec.fill_body.len > 0) {
            if (try orNull(blocks.readFill(arena, rec.fill_key, rec.fill_body, wide, high, colors))) |f| {
                var made: source.Source = .{ .what = .{ .cover = f.cover.? } };
                if (outlines) |o| {
                    var s: source.Shape = .{ .kind = .path, .outlines = o, .fill = f.cover.?.color };
                    if (f.fade) |v| s.fade = .{ .end = v.end, .opacity = v.opacity, .end_opacity = v.end_opacity, .angle = v.angle, .radial = v.radial };
                    if (rec.line) |b| if (blocks.readStroke(arena, b, &s, colors)) |all| {
                        if (!all) w.add("Lines around some shapes were simplified.");
                    } else |e| if (e == error.OutOfMemory) return error.OutOfMemory;
                    made.what = .{ .shape = s };
                    used = true;
                }
                if (made.valid()) {
                    n.source = try made.clone(gpa);
                    if (made.what == .shape) {
                        const px = try source.renderAs(gpa, made, d.deep);
                        n.pixels.deinit(gpa);
                        n.pixels = px;
                    }
                } else used = false;
            } else w.add(if (rec.bounds.empty()) fill_empty else fill_lost);
        }
    }
    if (outlines) |o| if (!used) try maskWith(gpa, d, n, o, rec);
    if (rec.effects) |b| {
        const e: blocks.Effects = blocks.readStyle(arena, b, start.angle, colors) catch |e| (if (e == error.OutOfMemory) return error.OutOfMemory else .{ .lost = true });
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
        fn f(v: u16, k: u32) u16 {
            return @intCast(65535 - ((65535 - @as(u32, v)) * k + 127) / 255);
        }
    }.f;
    m.fill = tile.narrow(less(tile.widen(m.fill), density));
    var it = m.tiles.keyIterator();
    while (it.next()) |key| {
        const part = try m.writable(gpa, key.*);
        if (m.deep) try part.deepen(gpa);
        for (0..part.data.len) |i| part.set(i, less(part.wide(i), density));
    }
}

/// Blurs a mask, over the area of the document.
fn soften(gpa: Allocator, d: *const Document, m: *tile.Plane, by: f32) !void {
    const w: usize = @intCast(d.w);
    const h: usize = @intCast(d.h);
    const row = try gpa.alloc(u16, w);
    defer gpa.free(row);
    const px = try gpa.alloc(filter.Px, w * h);
    defer gpa.free(px);
    for (0..h) |y| {
        m.readWide(.{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 }, row);
        for (px[y * w ..][0..w], row) |*p, v| p.* = @splat(v);
    }
    try filter.blur(gpa, px, w, h, @min(by, 1000), true);
    for (0..h) |y| {
        for (px[y * w ..][0..w], row) |p, *v| v.* = p[3];
        try m.writeWide(gpa, .{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 }, row);
    }
}

/// Hides what is outside of the outlines, in addition to the mask that is there.
fn maskWith(gpa: Allocator, d: *const Document, n: *doc.Node, o: []const vector.Outline, rec: *const Record) doc.Error!void {
    var area = try source.renderAs(gpa, .{ .what = .{ .shape = .{ .kind = .path, .outlines = o, .fill = .{ 255, 255, 255 } } } }, d.deep);
    defer area.deinit(gpa);
    const w: usize = @intCast(d.w);
    const row = try gpa.alloc(u16, w * 5);
    defer gpa.free(row);
    var m: tile.Plane = .{ .bpp = 1, .deep = d.deep };
    errdefer m.deinit(gpa);
    const out = row[w * 4 ..];
    for (0..@intCast(d.h)) |y| {
        const line: tile.Rect = .{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 };
        area.readWide(line, row[0 .. w * 4]);
        for (out, 0..) |*v, x| v.* = row[x * 4 + 3];
        try m.writeWide(gpa, line, out);
    }
    if (rec.path_soft > 0) try soften(gpa, d, &m, rec.path_soft);
    if (rec.path_density < 255) try weaken(gpa, &m, rec.path_density);
    if (n.mask) |*had| {
        if (n.mask_enabled) for (0..@intCast(d.h)) |y| {
            const line: tile.Rect = .{ .x = 0, .y = @intCast(y), .w = d.w, .h = 1 };
            m.readWide(line, out);
            had.readWide(line, row[0..w]);
            for (out, row[0..w]) |*v, k| v.* = @intCast((@as(u32, v.*) * k + 32767) / 65535);
            try m.writeWide(gpa, line, out);
        };
        had.deinit(gpa);
    }
    n.mask = m;
    n.mask_enabled = true;
}
