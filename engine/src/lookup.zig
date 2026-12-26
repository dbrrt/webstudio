//! Color lookup tables: a cube of colors, between which every other color lies.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rgb = @import("blend.zig").Rgb;

pub const max_size = 64;

/// How to find a color in the table, which the layer holds as a plane.
pub const Lookup = struct {
    /// Steps along each side of the cube.
    size: u8,
    /// The colors at the first and the last step.
    low: [3]f32 = @splat(0),
    high: [3]f32 = @splat(1),

    pub fn valid(l: Lookup) bool {
        if (l.size < 2 or l.size > max_size) return false;
        for (l.low, l.high) |a, b| if (!(a >= -100 and b <= 100 and b - a >= 1e-3)) return false;
        return true;
    }
};

/// Entries are numbered with red changing fastest. Each takes two pixels next to each other, which hold the
/// upper and the lower bytes of 16-bit values. A tile has room for this many.
const per_tile = tile.size * tile.size / 2;

fn tilesFor(size: usize) usize {
    return (size * size * size + per_tile - 1) / per_tile;
}

/// The tiles of a table, for reading it quickly.
pub const Cube = struct {
    l: Lookup,
    tiles: [max_size * max_size * max_size / per_tile][]const u8,

    /// Returns null when something is missing.
    pub fn of(l: Lookup, p: *const Plane) ?Cube {
        var c: Cube = .{ .l = l, .tiles = undefined };
        for (c.tiles[0..tilesFor(l.size)], 0..) |*t, i| t.* = (p.tiles.get(.{ .x = @intCast(i), .y = 0 }) orelse return null).data;
        return c;
    }

    fn entry(c: *const Cube, i: usize) @Vector(4, f32) {
        const b = c.tiles[i / per_tile][i % per_tile * 8 ..][0..8];
        const upper: @Vector(4, f32) = @floatFromInt(@as(@Vector(4, u8), b[0..4].*));
        const lower: @Vector(4, f32) = @floatFromInt(@as(@Vector(4, u8), b[4..8].*));
        return (upper * @as(@Vector(4, f32), @splat(256)) + lower) / @as(@Vector(4, f32), @splat(65535));
    }

    /// Mixes the eight entries around a color.
    pub fn at(c: *const Cube, color: Rgb) Rgb {
        const n: usize = c.l.size;
        var i: [3]usize = undefined;
        var f: [3]f32 = undefined;
        for (0..3) |k| {
            const v = std.math.clamp((color[k] - c.l.low[k]) / (c.l.high[k] - c.l.low[k]), 0, 1) * @as(f32, @floatFromInt(n - 1));
            i[k] = @min(n - 2, @as(usize, @intFromFloat(v)));
            f[k] = v - @as(f32, @floatFromInt(i[k]));
        }
        var sum: @Vector(4, f32) = @splat(0);
        for (0..8) |k| {
            const x = k & 1;
            const y = k >> 1 & 1;
            const z = k >> 2;
            const w = (if (x == 1) f[0] else 1 - f[0]) * (if (y == 1) f[1] else 1 - f[1]) * (if (z == 1) f[2] else 1 - f[2]);
            if (w > 0) sum += c.entry(((i[2] + z) * n + i[1] + y) * n + i[0] + x) * @as(@Vector(4, f32), @splat(w));
        }
        return .{ sum[0], sum[1], sum[2] };
    }
};

/// Collects the entries of a table, one after the other.
pub const Maker = struct {
    size: u8,
    plane: Plane = .{ .bpp = 4 },
    count: usize = 0,
    data: []u8 = &.{},

    pub fn add(m: *Maker, gpa: Allocator, c: Rgb) !void {
        if (m.count % per_tile == 0) {
            m.data = (try m.plane.writable(gpa, .{ .x = @intCast(m.count / per_tile), .y = 0 })).data;
            @memset(m.data, 0);
        }
        const o = m.data[m.count % per_tile * 8 ..][0..8];
        for (c, 0..) |v, i| {
            const q: u16 = @intFromFloat(@round(std.math.clamp(v, 0, 1) * 65535));
            o[i] = @intCast(q >> 8);
            o[4 + i] = @truncate(q);
        }
        o[3] = 255;
        o[7] = 255;
        m.count += 1;
    }
};

fn number(word: []const u8) !f32 {
    const v = std.fmt.parseFloat(f32, word) catch return error.BadFile;
    return if (@abs(v) < 1e6) v else error.BadFile; // false for NaN
}

fn three(words: *std.mem.TokenIterator(u8, .any)) ![3]f32 {
    var out: [3]f32 = undefined;
    for (&out) |*o| o.* = try number(words.next() orelse return error.BadFile);
    return if (words.next() == null) out else error.BadFile;
}

/// Reads a .cube file. Only three-dimensional tables are supported.
pub fn parse(gpa: Allocator, text: []const u8) !struct { Lookup, Plane } {
    var l: Lookup = .{ .size = 0 };
    var m: Maker = .{ .size = 0 };
    errdefer m.plane.deinit(gpa);
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, " \t");
        const first = words.peek() orelse continue;
        if (first[0] == '#') continue;
        if (std.ascii.isAlphabetic(first[0])) {
            if (m.count > 0) return error.BadFile;
            _ = words.next();
            if (std.mem.eql(u8, first, "LUT_3D_SIZE")) {
                const n = std.fmt.parseInt(u32, words.next() orelse return error.BadFile, 10) catch return error.BadFile;
                if (n < 2 or n > max_size) return error.Unsupported;
                l.size = @intCast(n);
            } else if (std.mem.eql(u8, first, "LUT_1D_SIZE")) {
                return error.Unsupported;
            } else if (std.mem.eql(u8, first, "DOMAIN_MIN")) {
                l.low = try three(&words);
            } else if (std.mem.eql(u8, first, "DOMAIN_MAX")) {
                l.high = try three(&words);
            } else if (std.mem.eql(u8, first, "LUT_3D_INPUT_RANGE")) {
                l.low = @splat(try number(words.next() orelse return error.BadFile));
                l.high = @splat(try number(words.next() orelse return error.BadFile));
            }
            continue; // titles and other notes
        }
        const total = @as(usize, l.size) * l.size * l.size;
        if (m.count >= total) return error.BadFile; // also without a size
        const c = try three(&words);
        try m.add(gpa, c);
    }
    if (l.size == 0 or m.count != @as(usize, l.size) * l.size * l.size or !l.valid()) return error.BadFile;
    return .{ l, m.plane };
}
