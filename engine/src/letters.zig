//! Text: which letters are drawn, where, and in which style. Everything stays editable.
const std = @import("std");
const Allocator = std.mem.Allocator;
const doc = @import("document.zig");
const Color = @import("adjust.zig").Color;
const validColor = @import("adjust.zig").validColor;
const font = @import("font.zig");
const vector = @import("vector.zig");

/// How some letters differ from the rest. Characters count from 0, and `to` is after the last one.
pub const Span = struct {
    from: u32,
    to: u32,
    font: ?[]const u8 = null,
    size: ?f32 = null,
    color: ?Color = null,
};

/// The first line's top is at the layer's origin. Without a width, the origin is the left end, middle or right end
/// of every line, depending on `alignment`. With one, lines wrap in a box that starts at the origin.
pub const Text = struct {
    text: []const u8,
    /// Full name of a font.
    font: []const u8,
    size: f32 = 48,
    color: Color = .{ 0, 0, 0 },
    alignment: enum { left, center, right, justify } = .left,
    /// Distance between lines, as a multiple of the size of their largest letters.
    line_height: f32 = 1.2,
    /// Extra distance between characters, in pixels.
    spacing: f32 = 0,
    /// Width of the box, or 0 to break lines only where the text does.
    width: f32 = 0,
    /// Moves the first line of each paragraph.
    indent: f32 = 0,
    /// Extra distance above and below each paragraph.
    before: f32 = 0,
    after: f32 = 0,
    kerning: bool = true,
    ligatures: bool = true,
    /// In order, without overlaps. Owned.
    styles: []const Span = &.{},
    /// One outline that the letters stand on, or none. Owned.
    path: []const vector.Outline = &.{},
    /// Moves the text along the path.
    start: f32 = 0,
    /// Puts the text on the other side of the path, in the other direction.
    flip: bool = false,

    pub fn valid(s: Text) bool {
        if (!(s.text.len <= 10_000 and std.unicode.utf8ValidateSlice(s.text) and validName(s.font) and validSize(s.size) and validColor(s.color) and
            s.line_height >= 0.1 and s.line_height <= 10 and @abs(s.spacing) <= 1000 and
            (s.width == 0 or s.width >= 1 and s.width <= 16384) and @abs(s.indent) <= 4000 and
            s.before >= 0 and s.before <= 4000 and s.after >= 0 and s.after <= 4000 and @abs(s.start) <= 100_000)) return false;
        const count = std.unicode.utf8CountCodepoints(s.text) catch return false;
        var last: u32 = 0;
        for (s.styles) |v| {
            if (v.from < last or v.to <= v.from or v.to > count) return false;
            if (v.font) |f| if (!validName(f)) return false;
            if (v.size) |z| if (!validSize(z)) return false;
            if (v.color) |c| if (!validColor(c)) return false;
            last = v.to;
        }
        return s.path.len == 0 or s.path.len == 1 and vector.valid(s.path);
    }

    fn validName(name: []const u8) bool {
        return name.len > 0 and name.len <= 255 and std.unicode.utf8ValidateSlice(name);
    }

    fn validSize(size: f32) bool {
        return size >= 1 and size <= 4000;
    }

    pub fn clone(s: Text, gpa: Allocator) !Text {
        var c = s;
        c.text = try gpa.dupe(u8, s.text);
        errdefer gpa.free(c.text);
        c.font = try gpa.dupe(u8, s.font);
        errdefer gpa.free(c.font);
        const styles = try gpa.dupe(Span, s.styles);
        var done: usize = 0;
        errdefer {
            for (styles[0..done]) |v| if (v.font) |f| gpa.free(f);
            gpa.free(styles);
        }
        for (styles) |*v| {
            if (v.font) |f| v.font = try gpa.dupe(u8, f);
            done += 1;
        }
        c.styles = styles;
        c.path = try vector.clone(gpa, s.path);
        return c;
    }

    pub fn deinit(s: Text, gpa: Allocator) void {
        gpa.free(s.text);
        gpa.free(s.font);
        for (s.styles) |v| if (v.font) |f| gpa.free(f);
        gpa.free(s.styles);
        vector.free(gpa, s.path);
    }
};

/// A letter in its place.
pub const Letter = struct {
    font: *const font.Font,
    glyph: u16,
    /// Pixels per font unit.
    scale: f64,
    color: Color,
    /// Distance to the letter before it on the same line, beyond that one's width.
    gap: f64,
    width: f64,
    space: bool,
    /// Whether a line can end after it.
    end: bool,
    /// Where its baseline starts.
    at: [2]f64 = .{ 0, 0 },
    /// Direction of the baseline.
    along: [2]f64 = .{ 1, 0 },
    line: u32 = 0,

    /// Maps the outline in the font, whose y points up, to where the letter is.
    pub fn matrix(l: Letter) [6]f64 {
        const x = l.along[0] * l.scale;
        const y = l.along[1] * l.scale;
        return .{ x, y, y, -x, l.at[0], l.at[1] };
    }
};

/// Places the letters. The caller owns the result.
pub fn layout(gpa: Allocator, t: Text) doc.Error![]Letter {
    var out: std.ArrayList(Letter) = .empty;
    errdefer out.deinit(gpa);
    var looks: Looks = .{ .t = t, .now = undefined };
    var first: u32 = 0;
    var line: u32 = 0;
    var y: f64 = 0;
    var parts = std.mem.splitScalar(u8, t.text, '\n');
    while (parts.next()) |part| {
        const from = out.items.len;
        const count = try letters(gpa, &looks, part, first, &out);
        const all = out.items[from..];
        // An empty line is as high as a letter there would be.
        const empty = try looks.at(first);
        first += count + 1;
        if (line > 0) y += t.before;
        var start: usize = 0;
        while (true) : (line += 1) {
            const indent: f64 = if (start == 0) t.indent else 0;
            const end = if (t.width > 0 and t.path.len == 0) fit(all, start, t.width - indent) else all.len;
            const row = all[start..end];
            var size: f64 = if (row.len == 0) empty.size else 0;
            var top: f64 = if (row.len == 0) empty.font.ascent * empty.size / empty.font.units else 0;
            for (row) |l| {
                size = @max(size, l.scale * l.font.units);
                top = @max(top, l.scale * l.font.ascent);
            }
            // The first line hangs from the origin, and each other one from the line before it.
            y += if (line == 0) top else size * t.line_height;
            place(t, row, line, indent, y, end == all.len);
            start = end;
            if (start == all.len) break;
        }
        line += 1;
        y += t.after;
    }
    if (t.path.len > 0) try follow(gpa, t, &out);
    return out.toOwnedSlice(gpa);
}

const Look = struct { font: *const font.Font, size: f64, color: Color, until: u32 };

/// The style of each character, asked for in order.
const Looks = struct {
    t: Text,
    next: usize = 0,
    now: Look,

    fn at(l: *Looks, i: u32) !Look {
        const all = l.t.styles;
        while (l.next < all.len and all[l.next].to <= i) l.next += 1;
        var name = l.t.font;
        var out: Look = .{ .font = undefined, .size = l.t.size, .color = l.t.color, .until = std.math.maxInt(u32) };
        if (l.next < all.len) {
            const v = all[l.next];
            if (v.from <= i) {
                if (v.font) |f| name = f;
                if (v.size) |s| out.size = s;
                if (v.color) |c| out.color = c;
                out.until = v.to;
            } else out.until = v.from;
        }
        out.font = font.find(name) orelse return error.NoFont;
        return out;
    }
};

/// Adds the letters of one paragraph, and returns how many characters it has.
fn letters(gpa: Allocator, looks: *Looks, part: []const u8, first: u32, out: *std.ArrayList(Letter)) !u32 {
    const t = looks.t;
    var chars: std.ArrayList(u21) = .empty;
    defer chars.deinit(gpa);
    var it = (std.unicode.Utf8View.init(part) catch return error.InvalidParams).iterator();
    while (it.nextCodepoint()) |c| try chars.append(gpa, c);
    const count: u32 = @intCast(chars.items.len);
    var glyphs: std.ArrayList(u16) = .empty;
    defer glyphs.deinit(gpa);
    var before: ?Letter = null;
    var i: u32 = 0;
    while (i < count) {
        const look = try looks.at(first + i);
        const to = @min(count, look.until - @min(look.until, first));
        const scale = look.size / look.font.units;
        glyphs.clearRetainingCapacity();
        for (chars.items[i..to]) |c| try glyphs.append(gpa, look.font.glyph(if (c == '\t') ' ' else c));
        var k: usize = 0;
        while (k < glyphs.items.len) {
            const c = chars.items[i + k];
            var g = glyphs.items[k];
            k += 1;
            if (c == '\r') continue;
            // Letters that are moved apart do not join.
            if (t.ligatures and t.spacing == 0) if (look.font.joined.ligature(glyphs.items[k - 1 ..])) |v| {
                g = v[0];
                k += v[1] - 1;
            };
            var l: Letter = .{
                .font = look.font,
                .glyph = g,
                .scale = scale,
                .color = look.color,
                .gap = 0,
                .width = look.font.advance(g) * scale,
                .space = c == ' ' or c == '\t',
                .end = c == ' ' or c == '\t' or c == '-',
            };
            if (before) |b| {
                l.gap = t.spacing;
                if (t.kerning and b.font == l.font and b.scale == l.scale) l.gap += l.font.pair(b.glyph, g) * scale;
            }
            try out.append(gpa, l);
            before = l;
        }
        i = to;
    }
    return count;
}

/// The end of the line that starts at `start`. Spaces at its end can stick out.
fn fit(all: []const Letter, start: usize, width: f64) usize {
    var x: f64 = 0;
    var end: ?usize = null;
    for (all[start..], start..) |l, i| {
        x += l.width + if (i > start) l.gap else 0;
        // A word that is wider than the box breaks anywhere.
        if (!l.space and x > width + 1e-6 and i > start) return end orelse i;
        if (l.end) end = i + 1;
    }
    return all.len;
}

fn place(t: Text, row: []Letter, line: u32, indent: f64, y: f64, last: bool) void {
    var width: f64 = 0;
    var spaces: usize = 0;
    // Spaces at the end only count without a box.
    var len = row.len;
    if (t.width > 0) while (len > 0 and row[len - 1].space) : (len -= 1) {};
    for (row[0..len], 0..) |l, i| {
        width += l.width + if (i > 0) l.gap else 0;
        if (l.space) spaces += 1;
    }
    const free = t.width - width - indent;
    var x = indent + switch (t.alignment) {
        .left, .justify => 0,
        .center => (if (t.width > 0) free else -width) / 2,
        .right => if (t.width > 0) free else -width,
    };
    const extra = if (t.alignment == .justify and t.width > 0 and !last and spaces > 0 and free > 0) free / @as(f64, @floatFromInt(spaces)) else 0;
    for (row, 0..) |*l, i| {
        if (i > 0) x += l.gap;
        l.at = .{ x, y };
        l.line = line;
        x += l.width + if (l.space) extra else 0;
    }
}

/// Puts the letters on the path, as one line. What does not fit is left out.
fn follow(gpa: Allocator, t: Text, out: *std.ArrayList(Letter)) !void {
    var lines: vector.Lines = try .init(gpa, t.path, 8);
    defer lines.deinit();
    const l = lines.lines[0];
    if (t.flip) std.mem.reverse(vector.Point, l.points);
    const n = l.points.len + @intFromBool(l.closed);
    const far = try gpa.alloc(f64, n);
    defer gpa.free(far);
    far[0] = 0;
    for (1..n) |i| {
        const a = l.points[i - 1];
        const b = l.points[i % l.points.len];
        far[i] = far[i - 1] + std.math.hypot(b[0] - a[0], b[1] - a[1]);
    }
    const length = far[n - 1];
    var width: f64 = 0;
    for (out.items, 0..) |v, i| width += v.width + if (i > 0) v.gap else 0;
    var x = t.start + t.indent + switch (t.alignment) {
        .left, .justify => 0,
        .center => (length - width) / 2,
        .right => length - width,
    };
    const from = x;
    var kept: usize = 0;
    for (out.items, 0..) |v, i| {
        if (i > 0) x += v.gap;
        var d = x + v.width / 2;
        x += v.width;
        if (l.closed and length > 0) {
            // Once around is enough.
            if (d - from > length) break;
            d = @mod(d, length);
        } else if (d < 0 or d > length) continue;
        const above = std.sort.upperBound(f64, far, d, struct {
            fn f(want: f64, have: f64) std.math.Order {
                return std.math.order(want, have);
            }
        }.f);
        const k = std.math.clamp(above, 1, n - 1);
        const step = far[k] - far[k - 1];
        if (step <= 0) continue;
        const a = l.points[k - 1];
        const b = l.points[k % l.points.len];
        const along = [2]f64{ (b[0] - a[0]) / step, (b[1] - a[1]) / step };
        const back = d - far[k - 1] - v.width / 2;
        var c = v;
        c.along = along;
        c.at = .{ a[0] + along[0] * back, a[1] + along[1] * back };
        c.line = 0;
        out.items[kept] = c;
        kept += 1;
    }
    out.items.len = kept;
}

/// The outlines of letters, as one group. The caller owns the result.
pub fn outlines(gpa: Allocator, all: []const Letter) doc.Error![]const vector.Outline {
    var b: vector.Builder = .{ .gpa = gpa };
    defer b.deinit();
    for (all) |l| {
        b.m = l.matrix();
        try l.font.outline(gpa, l.glyph, &b);
    }
    return b.take();
}
