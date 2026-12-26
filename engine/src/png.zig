//! PNG reader and writer (PNG Specification, Third Edition).
const std = @import("std");
const color = @import("color.zig");
const doc = @import("document.zig");
const inflate = @import("inflate.zig");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;

pub fn deflate(gpa: Allocator, data: []const u8) ![]u8 {
    var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 4096);
    errdefer out.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    const c = try gpa.create(flate.Compress);
    defer gpa.destroy(c);
    c.* = flate.Compress.init(&out.writer, window, .zlib, .level_3) catch return error.OutOfMemory;
    c.writer.writeAll(data) catch return error.OutOfMemory;
    c.finish() catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn chunk(gpa: Allocator, out: *std.ArrayList(u8), name: *const [4]u8, data: []const u8) !void {
    var n: [4]u8 = undefined;
    std.mem.writeInt(u32, &n, @intCast(data.len), .big);
    try out.appendSlice(gpa, &n);
    const start = out.items.len;
    try out.appendSlice(gpa, name);
    try out.appendSlice(gpa, data);
    std.mem.writeInt(u32, &n, std.hash.Crc32.hash(out.items[start..]), .big);
    try out.appendSlice(gpa, &n);
}

/// Compresses what is written to it. Lives on the heap, because the compressor keeps pointers into it.
pub const Stream = struct {
    gpa: Allocator,
    window: []u8,
    z: std.Io.Writer.Allocating,
    c: flate.Compress,

    pub fn create(gpa: Allocator) !*Stream {
        const s = try gpa.create(Stream);
        errdefer gpa.destroy(s);
        const window = try gpa.alloc(u8, flate.max_window_len);
        errdefer gpa.free(window);
        s.* = .{ .gpa = gpa, .window = window, .z = try .initCapacity(gpa, 4096), .c = undefined };
        errdefer s.z.deinit();
        s.c = flate.Compress.init(&s.z.writer, window, .zlib, .level_3) catch return error.OutOfMemory;
        return s;
    }

    pub fn destroy(s: *Stream) void {
        s.z.deinit();
        s.gpa.free(s.window);
        s.gpa.destroy(s);
    }

    pub fn write(s: *Stream, b: []const u8) !void {
        s.c.writer.writeAll(b) catch return error.OutOfMemory;
    }

    /// The result belongs to the stream.
    pub fn finish(s: *Stream) ![]const u8 {
        s.c.finish() catch return error.OutOfMemory;
        return s.z.written();
    }
};

fn paeth(a: u8, b: u8, c: u8) u8 {
    const x: i16 = a;
    const y: i16 = b;
    const z: i16 = c;
    const pa = @abs(y - z);
    const pb = @abs(x - z);
    const pc = @abs(x + y - 2 * z);
    return if (pa <= pb and pa <= pc) a else if (pb <= pc) b else c;
}

/// Encodes row by row, with 8 or 16 bits for each channel.
pub const Encoder = struct {
    gpa: Allocator,
    w: usize,
    h: usize,
    channels: usize,
    bits: u8,
    y: usize = 0,
    /// The previous row, the current one, and the filtered one with its type byte.
    rows: []u8,
    stream: *Stream,

    pub fn create(gpa: Allocator, w: usize, h: usize, opaque_: bool, bits: u8) !*Encoder {
        const e = try gpa.create(Encoder);
        errdefer gpa.destroy(e);
        const channels: usize = if (opaque_) 3 else 4;
        const rows = try gpa.alloc(u8, w * channels * bits / 8 * 3 + 1);
        errdefer gpa.free(rows);
        @memset(rows, 0);
        e.* = .{ .gpa = gpa, .w = w, .h = h, .channels = channels, .bits = bits, .rows = rows, .stream = try .create(gpa) };
        return e;
    }

    pub fn destroy(e: *Encoder) void {
        e.stream.destroy();
        e.gpa.free(e.rows);
        e.gpa.destroy(e);
    }

    /// Adds whole rows of RGBA pixels. `T` has as many bits as the file.
    pub fn write(e: *Encoder, comptime T: type, rgba: []const T) !void {
        std.debug.assert(@bitSizeOf(T) == e.bits);
        const bpp = e.channels * @sizeOf(T);
        const stride = e.w * bpp;
        var at: usize = 0;
        while (at < rgba.len) : (at += e.w * 4) {
            const row = e.rows[(e.y & 1) * stride ..][0..stride];
            const prev = e.rows[(1 - (e.y & 1)) * stride ..][0..stride];
            for (0..e.w) |x| {
                const from = rgba[at + x * 4 ..][0..e.channels];
                if (T == u8) @memcpy(row[x * bpp ..][0..bpp], from) else for (from, 0..) |v, c| std.mem.writeInt(T, row[x * bpp + c * 2 ..][0..2], v, .big);
            }
            const o = e.rows[stride * 2 ..];
            o[0] = 4; // Paeth
            for (o[1..], 0..) |*v, k| v.* = row[k] -% (if (k >= bpp) paeth(row[k - bpp], prev[k], prev[k - bpp]) else prev[k]);
            try e.stream.write(o);
            e.y += 1;
        }
    }

    pub fn finish(e: *Encoder) ![]u8 {
        std.debug.assert(e.y == e.h);
        const data = try e.stream.finish();
        const gpa = e.gpa;
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        try out.appendSlice(gpa, magic);
        var head: [13]u8 = .{0} ** 13;
        std.mem.writeInt(u32, head[0..4], @intCast(e.w), .big);
        std.mem.writeInt(u32, head[4..8], @intCast(e.h), .big);
        head[8] = e.bits;
        head[9] = if (e.channels == 3) 2 else 6;
        try chunk(gpa, &out, "IHDR", &head);
        try chunk(gpa, &out, "sRGB", &.{0});
        try chunk(gpa, &out, "IDAT", data);
        try chunk(gpa, &out, "IEND", "");
        return out.toOwnedSlice(gpa);
    }
};

const magic = "\x89PNG\r\n\x1a\n";

/// Everything in a file that says what its pixels are.
const Head = struct {
    w: usize,
    h: usize,
    bits: u8,
    kind: u8,
    laced: bool,
    /// Compressed pixels.
    data: std.ArrayList(u8) = .empty,
    palette: []const u8 = "",
    clear: ?[]const u8 = null,
    profile: ?[]const u8 = null,
    plain: bool = false,
    gamma: ?f32 = null,
    places: ?[8]f32 = null,

    fn read(arena: Allocator, b: []const u8) doc.Error!Head {
        if (!std.mem.startsWith(u8, b, magic) or b.len < 33) return error.BadFile;
        var h: Head = undefined;
        var i: usize = 8;
        var ended = false;
        while (!ended) {
            if (b.len - i < 12) return error.BadFile;
            const n: usize = std.mem.readInt(u32, b[i..][0..4], .big);
            if (n > b.len - i - 12) return error.BadFile;
            const name = b[i + 4 ..][0..4];
            const d = b[i + 8 ..][0..n];
            const right = std.hash.Crc32.hash(b[i + 4 ..][0 .. n + 4]) == std.mem.readInt(u32, b[i + 8 + n ..][0..4], .big);
            // Chunks with a small first letter can be left out.
            if (!right and name[0] & 32 == 0) return error.BadFile;
            if ((i == 8) != std.mem.eql(u8, name, "IHDR")) return error.BadFile;
            i += n + 12;
            if (!right) continue;
            const is = struct {
                name: *const [4]u8,
                fn f(s: @This(), other: *const [4]u8) bool {
                    return std.mem.eql(u8, s.name, other);
                }
            }{ .name = name };
            if (is.f("IHDR")) {
                if (n != 13) return error.BadFile;
                h = .{ .w = std.mem.readInt(u32, d[0..4], .big), .h = std.mem.readInt(u32, d[4..8], .big), .bits = d[8], .kind = d[9], .laced = d[12] == 1 };
                if (h.w == 0 or h.h == 0 or d[10] != 0 or d[11] != 0 or d[12] > 1) return error.BadFile;
                try doc.checkSize(@intCast(h.w), @intCast(h.h));
                const good = switch (h.kind) {
                    0 => h.bits == 1 or h.bits == 2 or h.bits == 4 or h.bits == 8 or h.bits == 16,
                    3 => h.bits == 1 or h.bits == 2 or h.bits == 4 or h.bits == 8,
                    2, 4, 6 => h.bits == 8 or h.bits == 16,
                    else => false,
                };
                if (!good) return error.BadFile;
            } else if (is.f("PLTE")) {
                if (n % 3 != 0 or n > 768) return error.BadFile;
                h.palette = d;
            } else if (is.f("tRNS")) h.clear = d else if (is.f("sRGB")) h.plain = true else if (is.f("iCCP")) {
                // Its name, one byte, and the compressed profile.
                const end = std.mem.indexOfScalar(u8, d, 0) orelse continue;
                if (n < end + 2) continue;
                h.profile = inflate.all(arena, d[end + 2 ..], 1 << 24) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory else "";
            } else if (is.f("gAMA") and n == 4) {
                h.gamma = @as(f32, @floatFromInt(std.mem.readInt(u32, d[0..4], .big))) / 100000;
            } else if (is.f("cHRM") and n == 32) {
                var p: [8]f32 = undefined;
                for (&p, 0..) |*v, k| v.* = @as(f32, @floatFromInt(std.mem.readInt(u32, d[k * 4 ..][0..4], .big))) / 100000;
                h.places = p;
            } else if (is.f("IDAT")) try h.data.appendSlice(arena, d) else if (is.f("IEND")) {
                ended = true;
            } else if (name[0] & 32 == 0) return error.Unsupported;
        }
        if (h.kind == 3 and h.palette.len == 0) return error.BadFile;
        return h;
    }

    fn converter(h: *const Head, arena: Allocator, ignored: *bool) !color.Converter {
        const space: color.Space = if (h.kind == 0 or h.kind == 4) .gray else .rgb;
        if (h.profile) |b| return .init(arena, space, b, false, ignored);
        var c: color.Converter = .{ .space = space };
        // Files that say sRGB often say this too, for old programs, but less exactly.
        if (h.plain) return c;
        const g = h.gamma orelse return c;
        const p = h.places orelse return c;
        const usual = [8]f32{ 0.3127, 0.329, 0.64, 0.33, 0.3, 0.6, 0.15, 0.06 };
        const near = for (p, usual) |a, b| {
            if (@abs(a - b) > 0.002) break false;
        } else true;
        if (near and @abs(g - 0.45455) < 0.001) return c;
        c.profile = color.Profile.from(if (g > 0) 1 / g else 0, p[0..2].*, .{ p[2..4].*, p[4..6].*, p[6..8].* });
        if (c.profile != null and space == .gray) c.space = .rgb;
        return c;
    }
};

/// Reads the pixels as sRGB. Files with 16 bits for each channel keep them.
pub fn read(gpa: Allocator, b: []const u8) doc.Error!color.Picture {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const h = try Head.read(arena, b);
    var ignored = false;
    var c = try h.converter(arena, &ignored);
    var p = if (h.bits == 16) color.Picture.of(u16, h.w, h.h, try decode(gpa, u16, &h, &c)) else color.Picture.of(u8, h.w, h.h, try decode(gpa, u8, &h, &c));
    p.ignored = ignored;
    return p;
}

fn decode(gpa: Allocator, comptime T: type, h: *const Head, c: *color.Converter) doc.Error![]T {
    const channels: usize = switch (h.kind) {
        2 => 3,
        4 => 2,
        6 => 4,
        else => 1,
    };
    const most = std.math.maxInt(T);
    // Colors of a palette are converted once.
    var palette: [256][4]T = undefined;
    if (T == u8 and h.kind == 3) for (0..h.palette.len / 3) |i| {
        var v: [4]u8 = .{ h.palette[i * 3], h.palette[i * 3 + 1], h.palette[i * 3 + 2], if (h.clear) |a| (if (i < a.len) a[i] else 255) else 255 };
        c.pixels(u8, &v);
        palette[i] = v;
    };
    // One value or color can stand for clear.
    var clear: [3]u16 = undefined;
    const has = if (h.clear) |v| h.kind == 0 and v.len >= 2 or h.kind == 2 and v.len >= 6 else false;
    if (has) for (clear[0..channels], 0..) |*v, k| {
        v.* = std.mem.readInt(u16, h.clear.?[k * 2 ..][0..2], .big);
    };

    const out = try gpa.alloc(T, h.w * h.h * 4);
    errdefer gpa.free(out);
    const z: *inflate.Inflate = try .create(gpa, h.data.items);
    defer z.destroy();
    const bpp = @max(1, channels * h.bits / 8);
    const rows = try gpa.alloc(u8, ((h.w * channels * h.bits + 7) / 8 + 1) * 2);
    defer gpa.free(rows);

    const Pass = struct { x: usize, y: usize, across: usize, down: usize };
    const laced = [7]Pass{
        .{ .x = 0, .y = 0, .across = 8, .down = 8 }, .{ .x = 4, .y = 0, .across = 8, .down = 8 },
        .{ .x = 0, .y = 4, .across = 4, .down = 8 }, .{ .x = 2, .y = 0, .across = 4, .down = 4 },
        .{ .x = 0, .y = 2, .across = 2, .down = 4 }, .{ .x = 1, .y = 0, .across = 2, .down = 2 },
        .{ .x = 0, .y = 1, .across = 1, .down = 2 },
    };
    const whole = [1]Pass{.{ .x = 0, .y = 0, .across = 1, .down = 1 }};
    for (if (h.laced) @as([]const Pass, &laced) else &whole) |p| {
        if (p.x >= h.w or p.y >= h.h) continue;
        const wide = (h.w - p.x + p.across - 1) / p.across;
        const stride = (wide * channels * h.bits + 7) / 8;
        @memset(rows, 0);
        var turn: usize = 0;
        var y = p.y;
        while (y < h.h) : (y += p.down) {
            const row = rows[turn * (rows.len / 2) ..][0 .. stride + 1];
            const prev = rows[(1 - turn) * (rows.len / 2) + 1 ..][0..stride];
            turn = 1 - turn;
            try z.read(row);
            const v = row[1..];
            switch (row[0]) {
                0 => {},
                1 => for (bpp..@max(bpp, stride)) |k| {
                    v[k] +%= v[k - bpp];
                },
                2 => for (v, prev) |*q, u| {
                    q.* +%= u;
                },
                3 => for (v, prev, 0..) |*q, u, k| {
                    q.* +%= @intCast((@as(u16, if (k >= bpp) v[k - bpp] else 0) + u) / 2);
                },
                4 => for (v, prev, 0..) |*q, u, k| {
                    q.* +%= if (k >= bpp) paeth(v[k - bpp], u, prev[k - bpp]) else u;
                },
                else => return error.BadFile,
            }
            for (0..wide) |x| {
                const o = out[(y * h.w + p.x + x * p.across) * 4 ..][0..4];
                var s: [4]u16 = undefined;
                for (s[0..channels], x * channels..) |*q, k| q.* = switch (h.bits) {
                    8 => v[k],
                    16 => std.mem.readInt(u16, v[k * 2 ..][0..2], .big),
                    else => (v[k * h.bits / 8] >> @intCast(8 - h.bits - (k * h.bits) % 8)) & ((@as(u16, 1) << @intCast(h.bits)) - 1),
                };
                if (T == u8 and h.kind == 3) {
                    if (s[0] >= h.palette.len / 3) return error.BadFile;
                    o.* = palette[s[0]];
                    continue;
                }
                o[3] = if (h.kind == 4 or h.kind == 6) @intCast(s[channels - 1]) else if (has and std.mem.eql(u16, s[0..channels], clear[0..channels])) 0 else most;
                if (h.kind == 0 or h.kind == 4) {
                    const g: T = if (h.bits < 8) @intCast(s[0] * (255 / ((@as(u16, 1) << @intCast(h.bits)) - 1))) else @intCast(s[0]);
                    if (c.profile == null) @memset(o[0..3], g) else o[0..3].* = color.number(T, c.at(@splat(color.unit(T, g))));
                } else {
                    for (o[0..3], s[0..3]) |*q, k| q.* = @intCast(k);
                    c.pixels(T, o);
                }
            }
        }
    }
    return out;
}
