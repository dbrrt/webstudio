//! Reads outlines, kerning and ligatures from OpenType fonts, following the specification. Hinting and
//! scripts that need more shaping are not supported. Fonts are untrusted: every read is checked.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Builder = @import("vector.zig").Builder;
const Cff = @import("cff.zig").Cff;
const Rules = @import("shaping.zig").Rules;
const doc = @import("document.zig");

const max_fonts = 64;
const max_file = 40 << 20;

/// Fonts that text can use, by full name.
var fonts: std.ArrayList(*Font) = .empty;

/// Returns the font's name. A font that is already there is kept.
pub fn add(gpa: Allocator, bytes: []const u8) doc.Error![]const u8 {
    if (bytes.len > max_file or fonts.items.len >= max_fonts) return error.TooLarge;
    const f = try Font.create(gpa, bytes);
    errdefer f.destroy(gpa);
    if (find(f.name)) |old| {
        f.destroy(gpa);
        return old.name;
    }
    try fonts.append(gpa, f);
    return f.name;
}

pub fn find(name: []const u8) ?*const Font {
    for (fonts.items) |f| if (std.mem.eql(u8, f.name, name)) return f;
    for (fonts.items) |f| if (alike(f.name, name)) return f;
    return null;
}

/// Files from other programs name fonts without spaces, such as "LiberationSans-Bold".
fn alike(a: []const u8, b: []const u8) bool {
    var i: usize = 0;
    var k: usize = 0;
    const short = [2][]const u8{ plain(a), plain(b) };
    while (true) {
        while (i < short[0].len and (short[0][i] == ' ' or short[0][i] == '-')) i += 1;
        while (k < short[1].len and (short[1][k] == ' ' or short[1][k] == '-')) k += 1;
        if (i == short[0].len or k == short[1].len) return i == short[0].len and k == short[1].len and i > 0;
        if (std.ascii.toLower(short[0][i]) != std.ascii.toLower(short[1][k])) return false;
        i += 1;
        k += 1;
    }
}

fn plain(name: []const u8) []const u8 {
    return if (std.ascii.endsWithIgnoreCase(name, "regular") and name.len > 7) name[0 .. name.len - 7] else name;
}

pub fn clear(gpa: Allocator) void {
    for (fonts.items) |f| f.destroy(gpa);
    fonts.deinit(gpa);
    fonts = .empty;
}

const Table = struct { at: usize = 0, len: usize = 0 };

pub const Font = struct {
    data: []u8,
    name: []u8,
    /// Units per em.
    units: f64,
    ascent: f64,
    glyphs: u16,
    /// Glyphs with a width of their own; later ones repeat the last width.
    widths: u16,
    long: bool,
    /// Outlines are here, or in `cubic`.
    loca: Table,
    glyf: Table,
    cubic: ?Cff,
    pairs: Rules,
    joined: Rules,
    hmtx: Table,
    kern: Table,
    /// A subtable in format 4 or 12.
    cmap: Table,

    fn create(gpa: Allocator, bytes: []const u8) !*Font {
        const f = try gpa.create(Font);
        errdefer gpa.destroy(f);
        const data = try gpa.dupe(u8, bytes);
        errdefer gpa.free(data);
        f.data = data;
        if (bytes.len < 12) return error.BadFile;
        const kind = std.mem.readInt(u32, bytes[0..4], .big);
        if (kind != 0x00010000 and kind != 0x74727565 and kind != 0x4f54544f) return error.Unsupported;
        const head = try f.table("head");
        const hhea = try f.table("hhea");
        const maxp = try f.table("maxp");
        f.units = @floatFromInt(try f.get(u16, head.at + 18));
        if (f.units < 16) return error.BadFile;
        f.long = try f.get(u16, head.at + 50) != 0;
        f.ascent = @floatFromInt(try f.get(i16, hhea.at + 4));
        f.widths = try f.get(u16, hhea.at + 34);
        f.glyphs = try f.get(u16, maxp.at + 4);
        if (f.widths == 0 or f.glyphs == 0) return error.BadFile;
        f.cubic = null;
        errdefer if (f.cubic) |*c| c.deinit(gpa);
        f.loca = .{};
        f.glyf = .{};
        if (kind == 0x4f54544f) f.cubic = try .init(gpa, f.bytesOf(f.table("CFF ") catch return error.Unsupported)) else {
            f.loca = try f.table("loca");
            f.glyf = try f.table("glyf");
        }
        f.pairs = try .init(gpa, f.bytesOf(f.table("GPOS") catch .{}), .kerning);
        errdefer f.pairs.deinit(gpa);
        f.joined = try .init(gpa, f.bytesOf(f.table("GSUB") catch .{}), .ligatures);
        errdefer f.joined.deinit(gpa);
        f.hmtx = try f.table("hmtx");
        f.kern = f.table("kern") catch .{};
        f.cmap = try f.characters(try f.table("cmap"));
        f.name = try f.fullName(gpa, try f.table("name"));
        return f;
    }

    fn destroy(f: *Font, gpa: Allocator) void {
        if (f.cubic) |*c| c.deinit(gpa);
        f.pairs.deinit(gpa);
        f.joined.deinit(gpa);
        gpa.free(f.data);
        gpa.free(f.name);
        gpa.destroy(f);
    }

    fn get(f: *const Font, comptime T: type, at: usize) !T {
        const n = @sizeOf(T);
        if (at > f.data.len or n > f.data.len - at) return error.BadFile;
        return std.mem.readInt(T, f.data[at..][0..n], .big);
    }

    fn bytesOf(f: *const Font, t: Table) []const u8 {
        return f.data[t.at..][0..t.len];
    }

    fn table(f: *const Font, name: *const [4]u8) !Table {
        for (0..try f.get(u16, 4)) |i| {
            const at = 12 + i * 16;
            if (at + 16 > f.data.len) return error.BadFile;
            if (!std.mem.eql(u8, f.data[at..][0..4], name)) continue;
            const t: Table = .{ .at = try f.get(u32, at + 8), .len = try f.get(u32, at + 12) };
            if (t.at > f.data.len or t.len > f.data.len - t.at) return error.BadFile;
            return t;
        }
        return error.BadFile;
    }

    fn characters(f: *const Font, t: Table) !Table {
        var found: ?Table = null;
        for (0..try f.get(u16, t.at + 2)) |i| {
            const at = t.at + 4 + i * 8;
            const platform = try f.get(u16, at);
            const encoding = try f.get(u16, at + 2);
            if (platform != 0 and !(platform == 3 and (encoding == 1 or encoding == 10))) continue;
            const s = t.at + try f.get(u32, at + 4);
            const format = f.get(u16, s) catch continue;
            if (format == 12) return .{ .at = s, .len = 12 };
            if (format == 4 and found == null) found = .{ .at = s, .len = 4 };
        }
        return found orelse error.Unsupported;
    }

    fn fullName(f: *const Font, gpa: Allocator, t: Table) ![]u8 {
        const strings = t.at + try f.get(u16, t.at + 4);
        for (0..try f.get(u16, t.at + 2)) |i| {
            const at = t.at + 6 + i * 12;
            if (try f.get(u16, at) != 3 or try f.get(u16, at + 6) != 4) continue;
            const len = try f.get(u16, at + 8);
            const from = strings + try f.get(u16, at + 10);
            if (len == 0 or len > 200 or from > f.data.len or len > f.data.len - from) continue;
            var units: [100]u16 = undefined;
            for (units[0 .. len / 2], 0..) |*u, k| u.* = std.mem.nativeToLittle(u16, try f.get(u16, from + k * 2));
            const name = std.unicode.utf16LeToUtf8Alloc(gpa, units[0 .. len / 2]) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory else continue;
            if (name.len > 0) return name;
            gpa.free(name);
        }
        return gpa.dupe(u8, "Unnamed font");
    }

    /// Returns 0, the box for missing characters, when the font does not have it.
    pub fn glyph(f: *const Font, c: u21) u16 {
        return f.lookup(c) catch 0;
    }

    fn lookup(f: *const Font, c: u21) !u16 {
        const s = f.cmap.at;
        if (f.cmap.len == 12) {
            var lo: usize = 0;
            var hi: usize = try f.get(u32, s + 12);
            while (lo < hi) {
                const mid = lo + (hi - lo) / 2;
                const at = s + 16 + mid * 12;
                const first = try f.get(u32, at);
                if (c < first) hi = mid else if (c > try f.get(u32, at + 4)) lo = mid + 1 else return @truncate(try f.get(u32, at + 8) +% (c - first));
            }
            return 0;
        }
        if (c > 0xffff) return 0;
        const n = try f.get(u16, s + 6) / 2;
        for (0..n) |i| {
            if (c > try f.get(u16, s + 14 + i * 2)) continue;
            const first = try f.get(u16, s + 16 + (n + i) * 2);
            if (c < first) return 0;
            const delta = try f.get(u16, s + 16 + (2 * @as(usize, n) + i) * 2);
            const here = s + 16 + (3 * @as(usize, n) + i) * 2;
            const range = try f.get(u16, here);
            const cp: u16 = @intCast(c);
            if (range == 0) return cp +% delta;
            const g = try f.get(u16, here + range + @as(usize, cp - first) * 2);
            return if (g == 0) 0 else g +% delta;
        }
        return 0;
    }

    pub fn advance(f: *const Font, g: u16) f64 {
        const i: usize = @min(g, f.widths - 1);
        return @floatFromInt(f.get(u16, f.hmtx.at + i * 4) catch 0);
    }

    /// The change of distance between two neighbours.
    pub fn pair(f: *const Font, left: u16, right: u16) f64 {
        if (f.pairs.lookups.len > 0) return f.pairs.pair(left, right);
        return f.kerning(left, right) catch 0;
    }

    fn kerning(f: *const Font, left: u16, right: u16) !f64 {
        if (f.kern.len < 18 or try f.get(u16, f.kern.at) != 0) return 0;
        const s = f.kern.at + 4;
        // Only the common kind: horizontal, sorted pairs.
        if (try f.get(u16, s + 4) != 1) return 0;
        const want = @as(u32, left) << 16 | right;
        var lo: usize = 0;
        var hi: usize = try f.get(u16, s + 6);
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const at = s + 14 + mid * 6;
            const key = try f.get(u32, at);
            if (key == want) return @floatFromInt(try f.get(i16, at + 4));
            if (key < want) lo = mid + 1 else hi = mid;
        }
        return 0;
    }

    /// Adds a glyph's outline, with y pointing up.
    pub fn outline(f: *const Font, gpa: Allocator, g: u16, out: *Builder) doc.Error!void {
        if (f.cubic) |*c| return c.outline(g, out);
        var budget: usize = 200;
        const m = out.m;
        defer out.m = m;
        try f.part(gpa, g, out, 0, &budget);
    }

    fn part(f: *const Font, gpa: Allocator, g: u16, out: *Builder, depth: usize, budget: *usize) doc.Error!void {
        // Damaged fonts can refer to themselves.
        if (depth > 6 or budget.* == 0) return error.BadFile;
        budget.* -= 1;
        if (g >= f.glyphs) return;
        const i: usize = g;
        const from: usize = if (f.long) try f.get(u32, f.loca.at + i * 4) else @as(usize, try f.get(u16, f.loca.at + i * 2)) * 2;
        const to: usize = if (f.long) try f.get(u32, f.loca.at + i * 4 + 4) else @as(usize, try f.get(u16, f.loca.at + i * 2 + 2)) * 2;
        if (to <= from) return;
        if (to > f.glyf.len) return error.BadFile;
        var at = f.glyf.at + from;
        const contours = try f.get(i16, at);
        at += 10;
        if (contours < 0) return f.composite(gpa, at, out, depth, budget);
        return f.simple(gpa, at, @intCast(contours), out);
    }

    fn composite(f: *const Font, gpa: Allocator, start: usize, out: *Builder, depth: usize, budget: *usize) doc.Error!void {
        var at = start;
        const m = out.m;
        while (true) {
            const flags = try f.get(u16, at);
            const child = try f.get(u16, at + 2);
            at += 4;
            var x: f64 = 0;
            var y: f64 = 0;
            // Without bit 1 the arguments are points to join, which almost no font uses.
            if (flags & 1 != 0) {
                if (flags & 2 != 0) {
                    x = @floatFromInt(try f.get(i16, at));
                    y = @floatFromInt(try f.get(i16, at + 2));
                }
                at += 4;
            } else {
                if (flags & 2 != 0) {
                    x = @floatFromInt(try f.get(i8, at));
                    y = @floatFromInt(try f.get(i8, at + 1));
                }
                at += 2;
            }
            var s: [4]f64 = .{ 1, 0, 0, 1 };
            const count: usize = if (flags & 8 != 0) 1 else if (flags & 0x40 != 0) 2 else if (flags & 0x80 != 0) 4 else 0;
            var v: [4]f64 = undefined;
            for (0..count) |k| v[k] = @as(f64, @floatFromInt(try f.get(i16, at + k * 2))) / 16384;
            at += count * 2;
            switch (count) {
                1 => s = .{ v[0], 0, 0, v[0] },
                2 => s = .{ v[0], 0, 0, v[1] },
                4 => s = v,
                else => {},
            }
            out.m = .{
                m[0] * s[0] + m[2] * s[1],  m[1] * s[0] + m[3] * s[1],
                m[0] * s[2] + m[2] * s[3],  m[1] * s[2] + m[3] * s[3],
                m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5],
            };
            try f.part(gpa, child, out, depth + 1, budget);
            if (flags & 0x20 == 0) return;
        }
    }

    const Dot = struct { x: f64, y: f64, on: bool };

    fn simple(f: *const Font, gpa: Allocator, start: usize, contours: usize, out: *Builder) doc.Error!void {
        if (contours == 0) return;
        const count: usize = @as(usize, try f.get(u16, start + (contours - 1) * 2)) + 1;
        var at = start + contours * 2;
        at += 2 + @as(usize, try f.get(u16, at));
        const dots = try gpa.alloc(Dot, count);
        defer gpa.free(dots);
        const flags = try gpa.alloc(u8, count);
        defer gpa.free(flags);
        var i: usize = 0;
        while (i < count) {
            const flag = try f.get(u8, at);
            at += 1;
            var n: usize = 1;
            if (flag & 8 != 0) {
                n += try f.get(u8, at);
                at += 1;
            }
            if (n > count - i) return error.BadFile;
            @memset(flags[i..][0..n], flag);
            i += n;
        }
        inline for (.{ .{ 2, 16, "x" }, .{ 4, 32, "y" } }) |axis| {
            var v: i32 = 0;
            for (dots, flags) |*d, flag| {
                if (flag & axis[0] != 0) {
                    const by: i32 = try f.get(u8, at);
                    at += 1;
                    v += if (flag & axis[1] != 0) by else -by;
                } else if (flag & axis[1] == 0) {
                    v += try f.get(i16, at);
                    at += 2;
                }
                @field(d, axis[2]) = @floatFromInt(v);
                d.on = flag & 1 != 0;
            }
        }
        var first: usize = 0;
        for (0..contours) |c| {
            const end = @as(usize, try f.get(u16, start + c * 2)) + 1;
            if (end < first or end > count) return error.BadFile;
            try contour(dots[first..end], out);
            first = end;
        }
    }

    /// Quadratic curves, with a point on the curve implied between two control points.
    fn contour(dots: []const Dot, out: *Builder) !void {
        if (dots.len < 2) return;
        const last = dots[dots.len - 1];
        const start: Dot = if (dots[0].on) dots[0] else if (last.on) last else middle(dots[0], last);
        try out.move(start.x, start.y);
        const from: usize = if (dots[0].on) 1 else 0;
        for (from..dots.len + 1) |i| {
            const d = dots[i % dots.len];
            if (d.on) {
                try out.line(d.x, d.y);
                continue;
            }
            // The last round only closes a curve that ends at the first point.
            if (i == dots.len) break;
            const next = dots[(i + 1) % dots.len];
            const to = if (next.on) next else middle(d, next);
            if (@abs(d.x - out.at[0]) + @abs(d.y - out.at[1]) > 0) try out.quadratic(.{ d.x, d.y }, .{ to.x, to.y });
        }
        try out.close();
    }

    fn middle(a: Dot, b: Dot) Dot {
        return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2, .on = true };
    }
};
