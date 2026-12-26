//! Reads data that was compressed with Deflate, in the form that "zlib" gives it.
const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;

/// Lives on the heap, because the parts point to each other.
pub const Inflate = struct {
    gpa: Allocator,
    data: []const u8,
    /// How much of the data was handed over.
    at: usize = 0,
    /// How many bytes were added behind the data.
    added: ?usize = null,
    in: std.Io.Reader,
    buffer: [4096]u8 = undefined,
    window: [flate.max_window_len]u8 = undefined,
    z: flate.Decompress = undefined,

    pub fn create(gpa: Allocator, data: []const u8) !*Inflate {
        const s = try gpa.create(Inflate);
        s.gpa = gpa;
        s.data = data;
        s.at = 0;
        s.added = null;
        s.in = .{ .vtable = &.{ .stream = stream }, .buffer = &s.buffer, .seek = 0, .end = 0 };
        s.z = .init(&s.in, .zlib, &s.window);
        return s;
    }

    pub fn destroy(s: *Inflate) void {
        s.gpa.destroy(s);
    }

    /// Fills all of `out`.
    pub fn read(s: *Inflate, out: []u8) error{BadFile}!void {
        s.z.reader.readSliceAll(out) catch return error.BadFile;
        try s.check();
    }

    /// Returns how much was read, which is less than `out` has room for only at the end.
    pub fn some(s: *Inflate, out: []u8) error{BadFile}!usize {
        const n = s.z.reader.readSliceShort(out) catch return error.BadFile;
        try s.check();
        return n;
    }

    /// Added bytes are not data.
    fn check(s: *const Inflate) !void {
        if (s.added) |n| if (s.in.bufferedLen() < n) return error.BadFile;
    }

    /// The library of Zig 0.16 goes past the end of its input when that stops within a code. So a few more bytes
    /// follow here, and then an error. With them, the library never gets to that place.
    fn stream(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const s: *Inflate = @alignCast(@fieldParentPtr("in", r));
        if (s.at < s.data.len) {
            const n = try w.write(limit.sliceConst(s.data[s.at..][0..@min(s.buffer.len, s.data.len - s.at)]));
            s.at += n;
            return n;
        }
        if (s.added != null) return error.ReadFailed;
        s.added = try w.write(limit.sliceConst(&@as([8]u8, @splat(0))));
        return s.added.?;
    }
};

/// Everything in `data`. An error when that is more than `most`.
pub fn all(gpa: Allocator, data: []const u8, most: usize) ![]u8 {
    const z = try Inflate.create(gpa, data);
    defer z.destroy();
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    while (true) {
        if (out.items.len > most) return error.BadFile;
        try out.ensureUnusedCapacity(gpa, 4096);
        const n = try z.some(out.unusedCapacitySlice());
        if (n == 0) return out.toOwnedSlice(gpa);
        out.items.len += n;
    }
}

test "compressed data that ends anywhere is refused" {
    const gpa = std.testing.allocator;
    const deflate = @import("png.zig").deflate;
    var random: std.Random.DefaultPrng = .init(1);
    const r = random.random();
    var data: [700]u8 = undefined;
    for (0..40) |k| {
        for (&data) |*v| v.* = if (k % 2 == 0) r.int(u8) else r.uintLessThan(u8, 5) * r.uintLessThan(u8, 9);
        const small = try deflate(gpa, &data);
        defer gpa.free(small);
        const same = try all(gpa, small, 1000);
        defer gpa.free(same);
        try std.testing.expectEqualSlices(u8, &data, same);
        for (0..small.len - 5) |n| try std.testing.expectError(error.BadFile, all(gpa, small[0..n], 1000));
        for (0..200) |_| {
            const bad = try gpa.dupe(u8, small);
            defer gpa.free(bad);
            bad[r.uintLessThan(usize, bad.len)] = r.int(u8);
            var out: [900]u8 = undefined;
            const z = try Inflate.create(gpa, bad[0 .. bad.len - r.uintLessThan(usize, 9)]);
            defer z.destroy();
            _ = z.some(&out) catch {};
        }
    }
}
