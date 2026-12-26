//! Reads and writes TIFF files (TIFF 6.0 with its first two supplements).
//! Reading covers gray, palette, RGB and CMYK pictures in strips or tiles, without compression or with
//! LZW, Deflate or PackBits. Only the first picture in a file is read.
const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const doc = @import("document.zig");
const deflate = @import("png.zig").deflate;

const Tag = enum(u16) {
    width = 256,
    height = 257,
    bits = 258,
    compression = 259,
    photometric = 262,
    strip_offsets = 273,
    orientation = 274,
    samples = 277,
    rows_per_strip = 278,
    strip_sizes = 279,
    x_resolution = 282,
    y_resolution = 283,
    planar = 284,
    resolution_unit = 296,
    predictor = 317,
    color_map = 320,
    tile_width = 322,
    tile_height = 323,
    tile_offsets = 324,
    tile_sizes = 325,
    extra_samples = 338,
    sample_format = 339,
    _,
};

/// The bytes of a file, read with its own byte order.
const File = struct {
    b: []const u8,
    order: std.builtin.Endian,

    fn int(f: File, comptime T: type, at: usize) !T {
        const n = @sizeOf(T);
        if (at > f.b.len or f.b.len - at < n) return error.BadFile;
        return std.mem.readInt(T, f.b[at..][0..n], f.order);
    }

    fn part(f: File, at: usize, n: usize) ![]const u8 {
        if (at > f.b.len or f.b.len - at < n) return error.BadFile;
        return f.b[at..][0..n];
    }
};

const Entry = struct {
    f: File,
    kind: u16,
    count: u32,
    /// Where the values are.
    at: usize,

    fn get(e: Entry, i: usize) !u32 {
        if (i >= e.count) return error.BadFile;
        return switch (e.kind) {
            1 => try e.f.int(u8, e.at + i),
            3 => try e.f.int(u16, e.at + i * 2),
            4 => try e.f.int(u32, e.at + i * 4),
            else => error.BadFile,
        };
    }
};

const Directory = struct {
    f: File,
    at: usize,
    count: usize,

    fn find(d: Directory, tag: Tag) !?Entry {
        for (0..d.count) |i| {
            const e = d.at + 2 + i * 12;
            if (try d.f.int(u16, e) != @intFromEnum(tag)) continue;
            const kind = try d.f.int(u16, e + 2);
            const count = try d.f.int(u32, e + 4);
            const each: u64 = switch (kind) {
                1 => 1,
                3 => 2,
                4 => 4,
                else => return .{ .f = d.f, .kind = kind, .count = 0, .at = 0 },
            };
            const at: usize = if (each * count <= 4) e + 8 else try d.f.int(u32, e + 8);
            if (each * count > d.f.b.len or at > d.f.b.len - @as(usize, @intCast(each * count))) return error.BadFile;
            return .{ .f = d.f, .kind = kind, .count = count, .at = at };
        }
        return null;
    }

    fn value(d: Directory, tag: Tag, default: ?u32) !u32 {
        if (try d.find(tag)) |e| if (e.count > 0) return e.get(0);
        return default orelse error.BadFile;
    }
};

pub fn detect(b: []const u8) bool {
    return std.mem.startsWith(u8, b, "II\x2a\x00") or std.mem.startsWith(u8, b, "MM\x00\x2a");
}

fn first(b: []const u8) !Directory {
    if (b.len < 8) return error.BadFile;
    const f: File = .{ .b = b, .order = if (b[0] == 'I') .little else .big };
    const at = try f.int(u32, 4);
    const count = try f.int(u16, at);
    if (count == 0) return error.BadFile;
    _ = try f.part(at, 2 + @as(usize, count) * 12);
    return .{ .f = f, .at = at, .count = count };
}

/// Width and height as they are shown.
pub fn size(b: []const u8) doc.Error![2]u32 {
    const d = try first(b);
    const s = [2]u32{ try d.value(.width, null), try d.value(.height, null) };
    return if (try d.value(.orientation, 1) >= 5) .{ s[1], s[0] } else s;
}

/// Whether more pictures follow the first one.
pub fn more(b: []const u8) bool {
    const d = first(b) catch return false;
    return (d.f.int(u32, d.at + 2 + d.count * 12) catch 0) != 0;
}

pub const Picture = struct { w: i32, h: i32, px: []u8 };

/// Returns upright pixels with straight transparency. The caller owns them.
pub fn read(gpa: Allocator, b: []const u8) doc.Error!Picture {
    const d = try first(b);
    const w: usize = try d.value(.width, null);
    const h: usize = try d.value(.height, null);
    if (w == 0 or h == 0) return error.BadFile;
    try doc.checkSize(@intCast(w), @intCast(h));
    const samples: usize = try d.value(.samples, 1);
    const bits: usize = try d.value(.bits, 1);
    if (try d.find(.bits)) |e| for (0..e.count) |i| if (try e.get(i) != bits) return error.Unsupported;
    if (samples == 0 or samples > 16) return error.BadFile;
    if (bits != 1 and bits != 2 and bits != 4 and bits != 8 and bits != 16) return error.Unsupported;
    // Signed and floating-point values.
    if (try d.value(.sample_format, 1) != 1) return error.Unsupported;
    const photometric = try d.value(.photometric, null);
    const colors: usize = switch (photometric) {
        0, 1, 3 => 1,
        2 => 3,
        5 => 4,
        else => return error.Unsupported,
    };
    if (samples < colors) return error.BadFile;
    const map = if (photometric == 3) blk: {
        const m = try d.find(.color_map) orelse return error.BadFile;
        if (bits > 8 or m.count < @as(u32, 3) << @intCast(bits)) return error.BadFile;
        break :blk m;
    } else null;
    const alpha: enum { none, straight, multiplied } = if (samples == colors) .none else blk: {
        const e = try d.find(.extra_samples) orelse break :blk .none;
        break :blk switch (try e.get(0)) {
            1 => .multiplied,
            2 => .straight,
            else => .none,
        };
    };
    const planes: usize = switch (try d.value(.planar, 1)) {
        1 => 1,
        2 => samples,
        else => return error.BadFile,
    };
    const together = if (planes == 1) samples else 1;
    const compression = try d.value(.compression, 1);
    const predictor = try d.value(.predictor, 1);
    if (predictor != 1 and (predictor != 2 or bits < 8)) return error.Unsupported;

    const tiled = try d.find(.tile_offsets) != null;
    const bw: usize = if (tiled) try d.value(.tile_width, null) else w;
    const bh: usize = if (tiled) try d.value(.tile_height, null) else @min(h, try d.value(.rows_per_strip, std.math.maxInt(u32)));
    if (bw == 0 or bh == 0 or bw > 2 * doc.max_side or bh > 2 * doc.max_side) return error.BadFile;
    const offsets = try d.find(if (tiled) .tile_offsets else .strip_offsets) orelse return error.BadFile;
    const sizes = try d.find(if (tiled) .tile_sizes else .strip_sizes);
    const across = std.math.divCeil(usize, w, bw) catch unreachable;
    const down = std.math.divCeil(usize, h, bh) catch unreachable;
    if (offsets.count < across * down * planes) return error.BadFile;

    // Every sample at 8 bits, except for the numbers of palette colors.
    const raw = try gpa.alloc(u8, w * h * samples);
    defer gpa.free(raw);
    @memset(raw, 0);
    const stride = (bw * together * bits + 7) / 8;
    const block = try gpa.alloc(u8, stride * bh);
    defer gpa.free(block);
    for (0..planes) |p| for (0..down) |by| for (0..across) |bx| {
        const i = (p * down + by) * across + bx;
        // The last strip can be shorter.
        const rows = if (tiled) bh else @min(bh, h - by * bh);
        const out = block[0 .. rows * stride];
        const at = try offsets.get(i);
        // Old writers left the sizes out of files that are not compressed.
        const n = if (sizes) |e| try e.get(i) else if (compression == 1) @as(u32, @intCast(out.len)) else return error.BadFile;
        try unpack(gpa, try d.f.part(at, n), compression, out);
        for (0..rows) |y| {
            const row = out[y * stride ..][0..stride];
            if (predictor == 2) undo(row, bits, together, d.f.order);
            if (by * bh + y >= h) break;
            for (0..@min(bw, w - bx * bw)) |x| for (0..together) |c| {
                const k = x * together + c;
                const v: u8 = switch (bits) {
                    8 => row[k],
                    16 => @intCast((@as(u32, std.mem.readInt(u16, row[k * 2 ..][0..2], d.f.order)) * 255 + 32767) / 65535),
                    else => blk: {
                        const shift: u3 = @intCast(8 - bits - (k * bits) % 8);
                        const v = (row[k * bits / 8] >> shift) & ((@as(u8, 1) << @intCast(bits)) - 1);
                        break :blk if (photometric == 3) v else v * (255 / ((@as(u8, 1) << @intCast(bits)) - 1));
                    },
                };
                raw[((by * bh + y) * w + bx * bw + x) * samples + (if (planes == 1) c else p)] = v;
            };
        }
    };

    // Some writers put 8-bit colors into the upper half, and leave the lower one empty.
    const plain = if (map) |m| for (0..@as(usize, 3) << @intCast(bits)) |i| {
        if (try m.get(i) & 255 != 0) break false;
    } else true else false;
    const px = try gpa.alloc(u8, w * h * 4);
    errdefer gpa.free(px);
    for (0..w * h) |i| {
        const s = raw[i * samples ..][0..samples];
        const o = px[i * 4 ..][0..4];
        switch (photometric) {
            0 => @memset(o[0..3], 255 - s[0]),
            1 => @memset(o[0..3], s[0]),
            2 => o[0..3].* = s[0..3].*,
            // Every color has 16 bits per channel, first all of red.
            3 => for (0..3) |c| {
                const v = try map.?.get((c << @intCast(bits)) + s[0]);
                o[c] = @intCast(if (plain) v >> 8 else (v * 255 + 32767) / 65535);
            },
            else => for (0..3) |c| {
                o[c] = @intCast((@as(u32, 255 - s[c]) * (255 - s[3]) + 127) / 255);
            },
        }
        o[3] = if (alpha == .none) 255 else s[colors];
        if (alpha == .multiplied and o[3] > 0) for (o[0..3]) |*v| {
            v.* = @intCast(@min(255, (@as(u32, v.*) * 255 + o[3] / 2) / o[3]));
        };
    }
    return upright(gpa, .{ .w = @intCast(w), .h = @intCast(h), .px = px }, try d.value(.orientation, 1));
}

/// Differences between neighbors become values again.
fn undo(row: []u8, bits: usize, step: usize, order: std.builtin.Endian) void {
    if (bits == 8) {
        for (step..row.len) |i| row[i] +%= row[i - step];
        return;
    }
    var i = step * 2;
    while (i + 2 <= row.len) : (i += 2) {
        const v = std.mem.readInt(u16, row[i..][0..2], order) +% std.mem.readInt(u16, row[i - step * 2 ..][0..2], order);
        std.mem.writeInt(u16, row[i..][0..2], v, order);
    }
}

/// Turns the picture the way its orientation says. Takes its pixels over.
fn upright(gpa: Allocator, p: Picture, orientation: u32) !Picture {
    if (orientation < 2 or orientation > 8) return p;
    const w: usize = @intCast(p.w);
    const h: usize = @intCast(p.h);
    const swapped = orientation >= 5;
    const nw = if (swapped) h else w;
    const nh = if (swapped) w else h;
    const out = try gpa.alloc(u8, p.px.len);
    for (0..nh) |y| for (0..nw) |x| {
        const from: [2]usize = switch (orientation) {
            2 => .{ w - 1 - x, y },
            3 => .{ w - 1 - x, h - 1 - y },
            4 => .{ x, h - 1 - y },
            5 => .{ y, x },
            6 => .{ y, h - 1 - x },
            7 => .{ w - 1 - y, h - 1 - x },
            else => .{ w - 1 - y, x },
        };
        out[(y * nw + x) * 4 ..][0..4].* = p.px[(from[1] * w + from[0]) * 4 ..][0..4].*;
    };
    gpa.free(p.px);
    return .{ .w = @intCast(nw), .h = @intCast(nh), .px = out };
}

fn unpack(gpa: Allocator, in: []const u8, compression: u32, out: []u8) !void {
    switch (compression) {
        1 => {
            if (in.len < out.len) return error.BadFile;
            @memcpy(out, in[0..out.len]);
        },
        5 => try lzw(gpa, in, out),
        8, 32946 => {
            var r: std.Io.Reader = .fixed(in);
            const window = try gpa.alloc(u8, flate.max_window_len);
            defer gpa.free(window);
            var z: flate.Decompress = .init(&r, .zlib, window);
            z.reader.readSliceAll(out) catch return error.BadFile;
        },
        32773 => {
            var i: usize = 0;
            var o: usize = 0;
            while (o < out.len) {
                if (i >= in.len) return error.BadFile;
                const n: i8 = @bitCast(in[i]);
                i += 1;
                if (n >= 0) {
                    const len = @as(usize, @intCast(n)) + 1;
                    if (in.len - i < len or out.len - o < len) return error.BadFile;
                    @memcpy(out[o..][0..len], in[i..][0..len]);
                    i += len;
                    o += len;
                } else if (n != -128) {
                    const len = @as(usize, @intCast(1 - @as(i32, n)));
                    if (i >= in.len or out.len - o < len) return error.BadFile;
                    @memset(out[o..][0..len], in[i]);
                    i += 1;
                    o += len;
                }
            }
        },
        else => return error.Unsupported,
    }
}

/// Codes of 9 to 12 bits, the highest bit first. The width grows one code early, as all writers do.
fn lzw(gpa: Allocator, in: []const u8, out: []u8) !void {
    const Row = struct { before: u16, last: u8, len: u16 };
    const table = try gpa.alloc(Row, 4096);
    defer gpa.free(table);
    for (table[0..256], 0..) |*r, i| r.* = .{ .before = 0, .last = @intCast(i), .len = 1 };
    var next: u16 = 258;
    var bits: u5 = 9;
    var before: ?u16 = null;
    var hold: u32 = 0;
    var have: u5 = 0;
    var i: usize = 0;
    var o: usize = 0;
    while (o < out.len) {
        while (have < bits) {
            if (i >= in.len) return error.BadFile;
            hold = (hold << 8) | in[i];
            i += 1;
            have += 8;
        }
        have -= bits;
        const code: u16 = @intCast((hold >> have) & ((@as(u32, 1) << bits) - 1));
        if (code == 257) return error.BadFile;
        if (code == 256) {
            next = 258;
            bits = 9;
            before = null;
            continue;
        }
        const p = before orelse {
            if (code > 255) return error.BadFile;
            out[o] = @intCast(code);
            o += 1;
            before = code;
            continue;
        };
        if (code > next or code == 256) return error.BadFile;
        // A code that is not in the table yet is the last text with its own first byte added.
        const known = code < next;
        const from = if (known) code else p;
        const len = table[from].len;
        const start = o;
        var at = from;
        var k: usize = len;
        while (k > 0) {
            k -= 1;
            if (start + k < out.len) out[start + k] = table[at].last;
            at = table[at].before;
        }
        const head = if (start < out.len) out[start] else return error.BadFile;
        o += len;
        if (!known) {
            if (o < out.len) out[o] = head;
            o += 1;
        }
        if (next < 4096) {
            table[next] = .{ .before = p, .last = head, .len = table[p].len + 1 };
            next += 1;
            if (bits < 12 and next + 1 >= @as(u16, 1) << @intCast(bits)) bits += 1;
        }
        before = code;
    }
}

/// Writes RGB or RGBA with Deflate, one strip at a time.
pub const Writer = struct {
    gpa: Allocator,
    w: usize,
    h: usize,
    bpp: usize,
    y: usize = 0,
    out: std.ArrayList(u8) = .empty,
    strips: std.ArrayList([2]u32) = .empty,

    const rows = 64;

    pub fn init(gpa: Allocator, w: usize, h: usize, solid: bool) !Writer {
        var out: std.ArrayList(u8) = .empty;
        // Where the directory is comes last.
        try out.appendSlice(gpa, "II\x2a\x00\x00\x00\x00\x00");
        return .{ .gpa = gpa, .w = w, .h = h, .bpp = if (solid) 3 else 4, .out = out };
    }

    pub fn deinit(t: *Writer) void {
        t.out.deinit(t.gpa);
        t.strips.deinit(t.gpa);
    }

    pub fn progress(t: *const Writer) f64 {
        return @as(f64, @floatFromInt(t.y)) / @as(f64, @floatFromInt(t.h));
    }

    /// Returns whether there is more to do. `px` is the whole picture as RGBA.
    pub fn step(t: *Writer, px: []const u8) doc.Error!bool {
        const gpa = t.gpa;
        const n = @min(rows, t.h - t.y);
        const strip = try gpa.alloc(u8, n * t.w * t.bpp);
        defer gpa.free(strip);
        for (0..n) |y| {
            const from = px[(t.y + y) * t.w * 4 ..][0 .. t.w * 4];
            const row = strip[y * t.w * t.bpp ..][0 .. t.w * t.bpp];
            for (0..t.w) |x| for (0..t.bpp) |c| {
                row[x * t.bpp + c] = from[x * 4 + c] -% (if (x > 0) from[x * 4 - 4 + c] else 0);
            };
        }
        const z = try deflate(gpa, strip);
        defer gpa.free(z);
        if (t.out.items.len % 2 == 1) try t.out.append(gpa, 0);
        const at = std.math.cast(u32, t.out.items.len) orelse return error.TooLarge;
        try t.strips.append(gpa, .{ at, @intCast(z.len) });
        try t.out.appendSlice(gpa, z);
        t.y += n;
        if (t.y < t.h) return true;
        try t.finish();
        return false;
    }

    fn finish(t: *Writer) !void {
        const gpa = t.gpa;
        const count: u32 = @intCast(t.strips.items.len);
        if (t.out.items.len % 2 == 1) try t.out.append(gpa, 0);
        const bits: u32 = @intCast(t.out.items.len);
        for (0..t.bpp) |_| try t.int(u16, 8);
        const dots: u32 = @intCast(t.out.items.len);
        try t.int(u32, 72);
        try t.int(u32, 1);
        const offsets: u32 = @intCast(t.out.items.len);
        for (t.strips.items) |s| try t.int(u32, s[0]);
        const sizes: u32 = @intCast(t.out.items.len);
        for (t.strips.items) |s| try t.int(u32, s[1]);
        const at = std.math.cast(u32, t.out.items.len) orelse return error.TooLarge;
        std.mem.writeInt(u32, t.out.items[4..8], at, .little);
        // In the order of their numbers, as the format wants it.
        const long: u16 = 4;
        const short: u16 = 3;
        const entries = [_]struct { Tag, u16, u32, u32 }{
            .{ .width, long, 1, @intCast(t.w) },
            .{ .height, long, 1, @intCast(t.h) },
            .{ .bits, short, @intCast(t.bpp), bits },
            .{ .compression, short, 1, 8 },
            .{ .photometric, short, 1, 2 },
            .{ .strip_offsets, long, count, if (count == 1) t.strips.items[0][0] else offsets },
            .{ .samples, short, 1, @intCast(t.bpp) },
            .{ .rows_per_strip, long, 1, rows },
            .{ .strip_sizes, long, count, if (count == 1) t.strips.items[0][1] else sizes },
            .{ .x_resolution, 5, 1, dots },
            .{ .y_resolution, 5, 1, dots },
            .{ .planar, short, 1, 1 },
            .{ .resolution_unit, short, 1, 2 },
            .{ .predictor, short, 1, 2 },
            .{ .extra_samples, short, 1, 2 },
        };
        const all = if (t.bpp == 4) entries[0..] else entries[0 .. entries.len - 1];
        try t.int(u16, @intCast(all.len));
        for (all) |e| {
            try t.int(u16, @intFromEnum(e[0]));
            try t.int(u16, e[1]);
            try t.int(u32, e[2]);
            try t.int(u32, e[3]);
        }
        try t.int(u32, 0);
    }

    fn int(t: *Writer, comptime T: type, v: T) !void {
        var b: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &b, v, .little);
        try t.out.appendSlice(t.gpa, &b);
    }
};
