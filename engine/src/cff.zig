//! Outlines of OpenType fonts that come with cubic curves (CFF, with Type 2 charstrings). The data is
//! untrusted: every read is checked, and the work for one glyph is limited.
const std = @import("std");
const Allocator = std.mem.Allocator;
const doc = @import("document.zig");
const Builder = @import("vector.zig").Builder;

/// A list of byte strings.
const Index = struct {
    count: usize = 0,
    size: usize = 1,
    /// Where the offsets start, and the byte before the first string.
    offsets: usize = 0,
    base: usize = 0,
    end: usize = 0,
};

const Range = struct { from: usize, to: usize };

pub const Cff = struct {
    data: []const u8,
    glyphs: Index,
    global: Index,
    /// Subroutines of each part of the font. Most fonts have one part. Owned.
    local: []Index,
    /// Which part a glyph belongs to.
    select: ?usize,

    pub fn init(gpa: Allocator, data: []const u8) doc.Error!Cff {
        var c: Cff = .{ .data = data, .glyphs = .{}, .global = .{}, .local = &.{}, .select = null };
        if (try c.get(u8, 0) != 1) return error.Unsupported;
        const names = try c.index(try c.get(u8, 2));
        const tops = try c.index(names.end);
        const strings = try c.index(tops.end);
        c.global = try c.index(strings.end);
        const top = try c.item(tops, 0);
        if (try c.entry(top, 1206)) |v| if (v[0] != 2) return error.Unsupported;
        c.glyphs = try c.index(try offset((try c.entry(top, 17) orelse return error.BadFile)[0]));
        if (c.glyphs.count == 0) return error.BadFile;
        if (try c.entry(top, 1236)) |parts| {
            const all = try c.index(try offset(parts[0]));
            if (all.count == 0 or all.count > 256) return error.BadFile;
            c.local = try gpa.alloc(Index, all.count);
            errdefer gpa.free(c.local);
            for (c.local, 0..) |*l, i| l.* = try c.subroutines(try c.item(all, i));
            c.select = try offset((try c.entry(top, 1237) orelse return error.BadFile)[0]);
        } else {
            c.local = try gpa.alloc(Index, 1);
            errdefer gpa.free(c.local);
            c.local[0] = try c.subroutines(top);
        }
        return c;
    }

    pub fn deinit(c: *Cff, gpa: Allocator) void {
        gpa.free(c.local);
    }

    fn get(c: *const Cff, comptime T: type, at: usize) !T {
        const n = @divExact(@typeInfo(T).int.bits, 8);
        if (at > c.data.len or n > c.data.len - at) return error.BadFile;
        return std.mem.readInt(T, c.data[at..][0..n], .big);
    }

    fn offset(v: f64) !usize {
        return if (v >= 0 and v < 1 << 31) @intFromFloat(v) else error.BadFile;
    }

    fn index(c: *const Cff, at: usize) !Index {
        const count: usize = try c.get(u16, at);
        if (count == 0) return .{ .end = at + 2 };
        const size: usize = try c.get(u8, at + 2);
        if (size < 1 or size > 4) return error.BadFile;
        var out: Index = .{ .count = count, .size = size, .offsets = at + 3, .base = at + 2 + (count + 1) * size };
        out.end = out.base + try c.place(out, count);
        if (out.end > c.data.len) return error.BadFile;
        return out;
    }

    fn place(c: *const Cff, x: Index, i: usize) !usize {
        const at = x.offsets + i * x.size;
        return switch (x.size) {
            1 => try c.get(u8, at),
            2 => try c.get(u16, at),
            3 => try c.get(u24, at),
            else => try c.get(u32, at),
        };
    }

    fn item(c: *const Cff, x: Index, i: usize) !Range {
        if (i >= x.count) return error.BadFile;
        const r: Range = .{ .from = x.base + try c.place(x, i), .to = x.base + try c.place(x, i + 1) };
        if (r.to < r.from or r.to > x.end or r.from <= x.base) return error.BadFile;
        return r;
    }

    /// The first two values of an entry in a dictionary. Two-byte keys count from 1200.
    fn entry(c: *const Cff, r: Range, key: u16) !?[2]f64 {
        var values: [2]f64 = @splat(0);
        var n: usize = 0;
        var at = r.from;
        while (at < r.to) {
            const b = try c.get(u8, at);
            at += 1;
            if (b <= 21) {
                var k: u16 = b;
                if (b == 12) {
                    k = 1200 + @as(u16, try c.get(u8, at));
                    at += 1;
                }
                if (k == key) return if (n > 0) values else error.BadFile;
                n = 0;
                continue;
            }
            const v: f64 = switch (b) {
                28 => blk: {
                    at += 2;
                    break :blk @floatFromInt(try c.get(i16, at - 2));
                },
                29 => blk: {
                    at += 4;
                    break :blk @floatFromInt(try c.get(i32, at - 4));
                },
                // A decimal number, which none of the entries that matter here has.
                30 => blk: {
                    while (true) {
                        const d = try c.get(u8, at);
                        at += 1;
                        if (d & 15 == 15 or d >> 4 == 15) break :blk 0;
                    }
                },
                32...246 => @as(f64, @floatFromInt(b)) - 139,
                247...250 => blk: {
                    at += 1;
                    break :blk (@as(f64, @floatFromInt(b)) - 247) * 256 + @as(f64, @floatFromInt(try c.get(u8, at - 1))) + 108;
                },
                251...254 => blk: {
                    at += 1;
                    break :blk -(@as(f64, @floatFromInt(b)) - 251) * 256 - @as(f64, @floatFromInt(try c.get(u8, at - 1))) - 108;
                },
                else => return error.BadFile,
            };
            if (n < 2) values[n] = v;
            n += 1;
        }
        return null;
    }

    fn subroutines(c: *const Cff, dict: Range) !Index {
        const private = try c.entry(dict, 18) orelse return .{};
        const from = try offset(private[1]);
        const to = from + try offset(private[0]);
        if (to > c.data.len) return error.BadFile;
        const at = try c.entry(.{ .from = from, .to = to }, 19) orelse return .{};
        return c.index(from + try offset(at[0]));
    }

    fn part(c: *const Cff, g: u16) !usize {
        const at = c.select orelse return 0;
        const found: usize = switch (try c.get(u8, at)) {
            0 => try c.get(u8, at + 1 + @as(usize, g)),
            3 => blk: {
                const n = try c.get(u16, at + 1);
                for (0..n) |i| {
                    if (g < try c.get(u16, at + 3 + (i + 1) * 3)) break :blk try c.get(u8, at + 5 + i * 3);
                }
                return error.BadFile;
            },
            else => return error.BadFile,
        };
        return if (found < c.local.len) found else error.BadFile;
    }

    pub fn outline(c: *const Cff, g: u16, out: *Builder) doc.Error!void {
        if (g >= c.glyphs.count) return;
        var r: Run = .{ .c = c, .out = out, .local = c.local[try c.part(g)] };
        const code = try c.item(c.glyphs, g);
        _ = try r.run(code, 0);
        try out.close();
    }
};

/// The state of one charstring.
const Run = struct {
    c: *const Cff,
    out: *Builder,
    local: Index,
    stack: [64]f64 = undefined,
    n: usize = 0,
    x: f64 = 0,
    y: f64 = 0,
    hints: usize = 0,
    budget: usize = 100_000,

    fn push(r: *Run, v: f64) !void {
        if (r.n == r.stack.len) return error.BadFile;
        r.stack[r.n] = v;
        r.n += 1;
    }

    fn line(r: *Run, dx: f64, dy: f64) !void {
        r.x += dx;
        r.y += dy;
        try r.out.line(r.x, r.y);
    }

    fn curve(r: *Run, d: [6]f64) !void {
        const a = [2]f64{ r.x + d[0], r.y + d[1] };
        const b = [2]f64{ a[0] + d[2], a[1] + d[3] };
        r.x = b[0] + d[4];
        r.y = b[1] + d[5];
        try r.out.cubic(a, b, .{ r.x, r.y });
    }

    fn move(r: *Run, dx: f64, dy: f64) !void {
        r.x += dx;
        r.y += dy;
        try r.out.move(r.x, r.y);
    }

    /// The last `want` values. The first instruction can have the width of the glyph before them.
    fn last(r: *Run, comptime want: usize) ![want]f64 {
        if (r.n < want) return error.BadFile;
        defer r.n = 0;
        return r.stack[r.n - want ..][0..want].*;
    }

    fn call(r: *Run, x: Index, depth: usize) !bool {
        if (r.n == 0 or depth >= 10) return error.BadFile;
        r.n -= 1;
        const bias: f64 = if (x.count < 1240) 107 else if (x.count < 33900) 1131 else 32768;
        const i = r.stack[r.n] + bias;
        if (!(i >= 0 and i < @as(f64, @floatFromInt(x.count)))) return error.BadFile;
        return r.run(try r.c.item(x, @intFromFloat(i)), depth + 1);
    }

    /// Returns whether the glyph is complete.
    fn run(r: *Run, code: Range, depth: usize) doc.Error!bool {
        const c = r.c;
        var at = code.from;
        while (at < code.to) {
            if (r.budget == 0) return error.BadFile;
            r.budget -= 1;
            const b = try c.get(u8, at);
            at += 1;
            const s = r.stack[0..r.n];
            switch (b) {
                1, 3, 18, 23 => {
                    r.hints += r.n / 2;
                    r.n = 0;
                },
                19, 20 => {
                    r.hints += r.n / 2;
                    r.n = 0;
                    at += (r.hints + 7) / 8;
                },
                21 => {
                    const v = try r.last(2);
                    try r.move(v[0], v[1]);
                },
                22 => try r.move((try r.last(1))[0], 0),
                4 => try r.move(0, (try r.last(1))[0]),
                5 => {
                    var i: usize = 0;
                    while (i + 2 <= s.len) : (i += 2) try r.line(s[i], s[i + 1]);
                    r.n = 0;
                },
                6, 7 => {
                    for (s, 0..) |v, i| if ((i % 2 == 0) == (b == 6)) try r.line(v, 0) else try r.line(0, v);
                    r.n = 0;
                },
                8, 24 => {
                    var i: usize = 0;
                    while (i + 6 <= s.len) : (i += 6) try r.curve(s[i..][0..6].*);
                    if (b == 24) {
                        if (i + 2 > s.len) return error.BadFile;
                        try r.line(s[i], s[i + 1]);
                    }
                    r.n = 0;
                },
                25 => {
                    if (s.len < 6) return error.BadFile;
                    var i: usize = 0;
                    while (i + 8 <= s.len) : (i += 2) try r.line(s[i], s[i + 1]);
                    try r.curve(s[i..][0..6].*);
                    r.n = 0;
                },
                26, 27 => {
                    var i: usize = s.len % 4;
                    var side: f64 = if (i > 0) s[0] else 0;
                    if (i > 1) i = 1;
                    while (i + 4 <= s.len) : (i += 4) {
                        const v = s[i..][0..4];
                        try r.curve(if (b == 26) .{ side, v[0], v[1], v[2], 0, v[3] } else .{ v[0], side, v[1], v[2], v[3], 0 });
                        side = 0;
                    }
                    r.n = 0;
                },
                30, 31 => {
                    var across = b == 31;
                    var i: usize = 0;
                    while (i + 4 <= s.len) : (i += 4) {
                        const v = s[i..][0..4];
                        const more = if (s.len - i == 5) s[i + 4] else 0;
                        try r.curve(if (across) .{ v[0], 0, v[1], v[2], more, v[3] } else .{ 0, v[0], v[1], v[2], v[3], more });
                        across = !across;
                    }
                    r.n = 0;
                },
                10 => if (try r.call(r.local, depth)) return true,
                29 => if (try r.call(c.global, depth)) return true,
                11 => return false,
                14 => return true,
                12 => {
                    const e = try c.get(u8, at);
                    at += 1;
                    switch (e) {
                        34 => {
                            const v = try r.last(7);
                            try r.curve(.{ v[0], 0, v[1], v[2], v[3], 0 });
                            try r.curve(.{ v[4], 0, v[5], -v[2], v[6], 0 });
                        },
                        35 => {
                            const v = try r.last(13);
                            try r.curve(v[0..6].*);
                            try r.curve(v[6..12].*);
                        },
                        36 => {
                            const v = try r.last(9);
                            try r.curve(.{ v[0], v[1], v[2], v[3], v[4], 0 });
                            try r.curve(.{ v[5], 0, v[6], v[7], v[8], -(v[1] + v[3] + v[7]) });
                        },
                        37 => {
                            const v = try r.last(11);
                            const dx = v[0] + v[2] + v[4] + v[6] + v[8];
                            const dy = v[1] + v[3] + v[5] + v[7] + v[9];
                            try r.curve(v[0..6].*);
                            const wide = @abs(dx) > @abs(dy);
                            try r.curve(.{ v[6], v[7], v[8], v[9], if (wide) v[10] else -dx, if (wide) -dy else v[10] });
                        },
                        else => return error.Unsupported,
                    }
                },
                28 => {
                    try r.push(@floatFromInt(try c.get(i16, at)));
                    at += 2;
                },
                32...246 => try r.push(@as(f64, @floatFromInt(b)) - 139),
                247...250 => {
                    try r.push((@as(f64, @floatFromInt(b)) - 247) * 256 + @as(f64, @floatFromInt(try c.get(u8, at))) + 108);
                    at += 1;
                },
                251...254 => {
                    try r.push(-(@as(f64, @floatFromInt(b)) - 251) * 256 - @as(f64, @floatFromInt(try c.get(u8, at))) - 108);
                    at += 1;
                },
                255 => {
                    try r.push(@as(f64, @floatFromInt(try c.get(i32, at))) / 65536);
                    at += 4;
                },
                else => return error.BadFile,
            }
        }
        return false;
    }
};
