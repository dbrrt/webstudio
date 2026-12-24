//! PNG writer (PNG Specification, Third Edition).
const std = @import("std");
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

/// Encodes row by row. Lives on the heap, because the compressor keeps pointers into it.
pub const Encoder = struct {
    gpa: Allocator,
    w: usize,
    h: usize,
    bpp: usize,
    y: usize = 0,
    /// The previous row, the current one, and the filtered one with its type byte.
    rows: []u8,
    window: []u8,
    z: std.Io.Writer.Allocating,
    c: flate.Compress,

    pub fn create(gpa: Allocator, w: usize, h: usize, opaque_: bool) !*Encoder {
        const e = try gpa.create(Encoder);
        errdefer gpa.destroy(e);
        const bpp: usize = if (opaque_) 3 else 4;
        const rows = try gpa.alloc(u8, w * bpp * 3 + 1);
        errdefer gpa.free(rows);
        @memset(rows, 0);
        const window = try gpa.alloc(u8, flate.max_window_len);
        errdefer gpa.free(window);
        e.* = .{ .gpa = gpa, .w = w, .h = h, .bpp = bpp, .rows = rows, .window = window, .z = try .initCapacity(gpa, 4096), .c = undefined };
        errdefer e.z.deinit();
        e.c = flate.Compress.init(&e.z.writer, window, .zlib, .level_3) catch return error.OutOfMemory;
        return e;
    }

    pub fn destroy(e: *Encoder) void {
        e.z.deinit();
        e.gpa.free(e.window);
        e.gpa.free(e.rows);
        e.gpa.destroy(e);
    }

    /// Adds whole rows of RGBA pixels.
    pub fn write(e: *Encoder, rgba: []const u8) !void {
        const stride = e.w * e.bpp;
        const bpp = e.bpp;
        var at: usize = 0;
        while (at < rgba.len) : (at += e.w * 4) {
            const row = e.rows[(e.y & 1) * stride ..][0..stride];
            const prev = e.rows[(1 - (e.y & 1)) * stride ..][0..stride];
            for (0..e.w) |x| @memcpy(row[x * bpp ..][0..bpp], rgba[at + x * 4 ..][0..bpp]);
            const o = e.rows[stride * 2 ..];
            o[0] = 4; // Paeth
            for (o[1..], 0..) |*v, k| {
                const a: i16 = if (k >= bpp) row[k - bpp] else 0;
                const c: i16 = if (k >= bpp) prev[k - bpp] else 0;
                const b: i16 = prev[k];
                const pa = @abs(b - c);
                const pb = @abs(a - c);
                const pc = @abs(a + b - 2 * c);
                const pred = if (pa <= pb and pa <= pc) a else if (pb <= pc) b else c;
                v.* = row[k] -% @as(u8, @intCast(pred));
            }
            e.c.writer.writeAll(o) catch return error.OutOfMemory;
            e.y += 1;
        }
    }

    pub fn finish(e: *Encoder) ![]u8 {
        std.debug.assert(e.y == e.h);
        e.c.finish() catch return error.OutOfMemory;
        const gpa = e.gpa;
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        try out.appendSlice(gpa, "\x89PNG\r\n\x1a\n");
        var head: [13]u8 = .{0} ** 13;
        std.mem.writeInt(u32, head[0..4], @intCast(e.w), .big);
        std.mem.writeInt(u32, head[4..8], @intCast(e.h), .big);
        head[8] = 8;
        head[9] = if (e.bpp == 3) 2 else 6;
        try chunk(gpa, &out, "IHDR", &head);
        try chunk(gpa, &out, "sRGB", &.{0});
        try chunk(gpa, &out, "IDAT", e.z.written());
        try chunk(gpa, &out, "IEND", "");
        return out.toOwnedSlice(gpa);
    }
};
