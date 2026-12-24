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

pub fn encode(gpa: Allocator, w: u32, h: u32, rgba: []const u8) ![]u8 {
    var opaque_ = true;
    var i: usize = 3;
    while (i < rgba.len) : (i += 4) if (rgba[i] != 255) {
        opaque_ = false;
        break;
    };
    const bpp: usize = if (opaque_) 3 else 4;
    const stride = w * bpp;
    const raw = try gpa.alloc(u8, (stride + 1) * h);
    defer gpa.free(raw);
    const rows = try gpa.alloc(u8, stride * 2);
    defer gpa.free(rows);
    @memset(rows, 0);
    var prev = rows[0..stride];
    var row = rows[stride..];
    for (0..h) |y| {
        for (0..w) |x| @memcpy(row[x * bpp ..][0..bpp], rgba[(y * w + x) * 4 ..][0..bpp]);
        const o = raw[y * (stride + 1) ..][0 .. stride + 1];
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
        std.mem.swap([]u8, &prev, &row);
    }
    const z = try deflate(gpa, raw);
    defer gpa.free(z);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, "\x89PNG\r\n\x1a\n");
    var head: [13]u8 = .{0} ** 13;
    std.mem.writeInt(u32, head[0..4], w, .big);
    std.mem.writeInt(u32, head[4..8], h, .big);
    head[8] = 8;
    head[9] = if (opaque_) 2 else 6;
    try chunk(gpa, &out, "IHDR", &head);
    try chunk(gpa, &out, "sRGB", &.{0});
    try chunk(gpa, &out, "IDAT", z);
    try chunk(gpa, &out, "IEND", "");
    return out.toOwnedSlice(gpa);
}
