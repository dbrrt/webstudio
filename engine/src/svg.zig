//! Opens SVG files as layers with shapes. Nothing in a file is run or fetched: scripts are skipped, only links to
//! other parts of the same file are followed, and entities that a file defines itself are refused.
const std = @import("std");
const Allocator = std.mem.Allocator;
const doc = @import("document.zig");
const Document = doc.Document;
const Color = @import("adjust.zig").Color;
const Matrix = @import("transform.zig").Matrix;
const Mode = @import("blend.zig").Mode;
const modeName = @import("svg_write.zig").modeName;
const source = @import("source.zig");
const Shape = source.Shape;
const vector = @import("vector.zig");
const Warnings = @import("psd.zig").Warnings;

const max_elements = 100_000;
const max_nesting = 200;

const Attribute = struct { name: []const u8, value: []const u8 };
const Element = struct {
    name: []const u8,
    attributes: []const Attribute = &.{},
    children: std.ArrayList(*Element) = .empty,
    text: std.ArrayList(u8) = .empty,

    fn get(e: *const Element, name: []const u8) ?[]const u8 {
        return for (e.attributes) |a| {
            if (std.mem.eql(u8, a.name, name)) break a.value;
        } else null;
    }

    fn number(e: *const Element, name: []const u8, full: f64) f64 {
        return length(e.get(name) orelse return 0, full) orelse 0;
    }
};

fn is(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r\n");
}

pub fn detect(b: []const u8) bool {
    const s = std.mem.trimStart(u8, if (std.mem.startsWith(u8, b, "\xef\xbb\xbf")) b[3..] else b, " \t\r\n");
    if (s.len == 0 or s[0] != '<') return false;
    const start = s[0..@min(s.len, 64 << 10)];
    return std.mem.indexOf(u8, start, "<svg") != null or std.mem.indexOf(u8, start, ":svg") != null;
}

/// Reads the elements. Everything is in `arena` or in `b`.
const Parser = struct {
    arena: Allocator,
    b: []const u8,
    i: usize = 0,
    count: usize = 0,

    fn rest(p: *const Parser) []const u8 {
        return p.b[p.i..];
    }

    fn skip(p: *Parser, end: []const u8) !void {
        const n = std.mem.indexOf(u8, p.rest(), end) orelse return error.BadFile;
        p.i += n + end.len;
    }

    fn space(p: *Parser) void {
        while (p.i < p.b.len and std.ascii.isWhitespace(p.b[p.i])) p.i += 1;
    }

    fn name(p: *Parser) ![]const u8 {
        const from = p.i;
        while (p.i < p.b.len and std.mem.indexOfScalar(u8, " \t\r\n/>=<\"'", p.b[p.i]) == null) p.i += 1;
        if (p.i == from) return error.BadFile;
        return p.b[from..p.i];
    }

    /// Without the prefix of the namespace, except for `xlink:href`, which is the same as `href`.
    fn local(s: []const u8) []const u8 {
        return if (std.mem.lastIndexOfScalar(u8, s, ':')) |k| s[k + 1 ..] else s;
    }

    /// Replaces the characters that XML writes in another way.
    fn plain(p: *Parser, s: []const u8) ![]const u8 {
        if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < s.len) {
            if (s[i] != '&') {
                try out.append(p.arena, s[i]);
                i += 1;
                continue;
            }
            const end = std.mem.indexOfScalarPos(u8, s, i, ';') orelse return error.BadFile;
            const e = s[i + 1 .. end];
            i = end + 1;
            const known = [_]struct { []const u8, u8 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "quot", '"' }, .{ "apos", '\'' } };
            for (known) |k| {
                if (is(e, k[0])) {
                    try out.append(p.arena, k[1]);
                    break;
                }
            } else {
                if (e.len < 2 or e[0] != '#') return error.Unsupported;
                const c = (if (e[1] == 'x') std.fmt.parseInt(u21, e[2..], 16) else std.fmt.parseInt(u21, e[1..], 10)) catch return error.BadFile;
                var buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(c, &buf) catch return error.BadFile;
                try out.appendSlice(p.arena, buf[0..n]);
            }
        }
        return out.items;
    }

    fn parse(p: *Parser) doc.Error!*Element {
        var root: ?*Element = null;
        var stack: [max_nesting]*Element = undefined;
        var depth: usize = 0;
        while (true) {
            const n = std.mem.indexOfScalar(u8, p.rest(), '<') orelse {
                if (depth > 0) return error.BadFile;
                return root orelse error.BadFile;
            };
            // Only the text of style sheets and names matters.
            if (depth > 0 and is(stack[depth - 1].name, "style")) try stack[depth - 1].text.appendSlice(p.arena, p.rest()[0..n]) else if (depth > 0 and is(stack[depth - 1].name, "title")) {
                try stack[depth - 1].text.appendSlice(p.arena, try p.plain(p.rest()[0..n]));
            }
            p.i += n;
            const s = p.rest();
            if (std.mem.startsWith(u8, s, "<!--")) {
                try p.skip("-->");
            } else if (std.mem.startsWith(u8, s, "<![CDATA[")) {
                const from = p.i + 9;
                try p.skip("]]>");
                if (p.i < from + 3) return error.BadFile;
                if (depth > 0 and is(stack[depth - 1].name, "style")) try stack[depth - 1].text.appendSlice(p.arena, p.b[from .. p.i - 3]);
            } else if (std.mem.startsWith(u8, s, "<?")) {
                try p.skip("?>");
            } else if (std.mem.startsWith(u8, s, "<!")) {
                const end = std.mem.indexOfScalar(u8, s, '>') orelse return error.BadFile;
                if (std.mem.indexOfScalar(u8, s[0..end], '[')) |_| try p.skip("]");
                try p.skip(">");
            } else if (std.mem.startsWith(u8, s, "</")) {
                p.i += 2;
                if (depth == 0 or !is(local(try p.name()), stack[depth - 1].name)) return error.BadFile;
                try p.skip(">");
                depth -= 1;
            } else {
                p.i += 1;
                p.count += 1;
                if (p.count > max_elements) return error.TooLarge;
                const e = try p.arena.create(Element);
                e.* = .{ .name = local(try p.name()) };
                const empty = try p.open(e);
                if (depth > 0) try stack[depth - 1].children.append(p.arena, e) else if (root == null) {
                    root = e;
                } else return error.BadFile;
                if (empty) continue;
                if (depth == stack.len) return error.Unsupported;
                stack[depth] = e;
                depth += 1;
            }
        }
    }

    /// Reads the attributes. Returns whether the element has no content.
    fn open(p: *Parser, e: *Element) !bool {
        var all: std.ArrayList(Attribute) = .empty;
        while (true) {
            p.space();
            const s = p.rest();
            if (s.len == 0) return error.BadFile;
            if (s[0] == '>' or std.mem.startsWith(u8, s, "/>")) {
                e.attributes = all.items;
                p.i += if (s[0] == '>') 1 else 2;
                return s[0] == '/';
            }
            const n = try p.name();
            p.space();
            if (!std.mem.startsWith(u8, p.rest(), "=")) return error.BadFile;
            p.i += 1;
            p.space();
            const quote = if (p.i < p.b.len) p.b[p.i] else return error.BadFile;
            if (quote != '"' and quote != '\'') return error.BadFile;
            p.i += 1;
            const from = p.i;
            try p.skip(&.{quote});
            try all.append(p.arena, .{ .name = if (is(n, "xlink:href")) "href" else n, .value = try p.plain(p.b[from .. p.i - 1]) });
        }
    }
};

/// Reads numbers from lists that need no spaces between them, as paths have.
const Numbers = struct {
    s: []const u8,
    i: usize = 0,

    fn space(n: *Numbers) void {
        while (n.i < n.s.len and (std.ascii.isWhitespace(n.s[n.i]) or n.s[n.i] == ',')) n.i += 1;
    }

    fn next(n: *Numbers) ?f64 {
        n.space();
        const s = n.s[n.i..];
        var k: usize = if (s.len > 0 and (s[0] == '-' or s[0] == '+')) 1 else 0;
        const digits = k;
        while (k < s.len and std.ascii.isDigit(s[k])) k += 1;
        var count = k - digits;
        if (k < s.len and s[k] == '.') {
            k += 1;
            const from = k;
            while (k < s.len and std.ascii.isDigit(s[k])) k += 1;
            count += k - from;
        }
        if (count == 0) return null;
        // An exponent, but not the start of a unit such as em.
        if (k + 1 < s.len and (s[k] == 'e' or s[k] == 'E')) {
            const sign: usize = if (s[k + 1] == '-' or s[k + 1] == '+') 1 else 0;
            var j = k + 1 + sign;
            if (j < s.len and std.ascii.isDigit(s[j])) {
                while (j < s.len and std.ascii.isDigit(s[j])) j += 1;
                k = j;
            }
        }
        n.i += k;
        const v = std.fmt.parseFloat(f64, s[0..k]) catch return null;
        return if (@abs(v) < 1e9) v else null;
    }

    /// Arcs write their two switches as single digits.
    fn flag(n: *Numbers) ?bool {
        n.space();
        if (n.i >= n.s.len or (n.s[n.i] != '0' and n.s[n.i] != '1')) return null;
        defer n.i += 1;
        return n.s[n.i] == '1';
    }
};

/// In pixels. `full` is what 100 % stands for.
fn length(s: []const u8, full: f64) ?f64 {
    var n: Numbers = .{ .s = s };
    const v = n.next() orelse return null;
    const unit = trim(s[n.i..]);
    if (unit.len == 0) return v;
    const units = [_]struct { []const u8, f64 }{
        .{ "px", 1 },           .{ "%", full / 100 }, .{ "pt", 4.0 / 3.0 }, .{ "pc", 16 },  .{ "mm", 96.0 / 25.4 },
        .{ "cm", 96.0 / 2.54 }, .{ "in", 96 },        .{ "em", 16 },        .{ "rem", 16 }, .{ "ex", 8 },
    };
    return for (units) |u| {
        if (std.ascii.eqlIgnoreCase(unit, u[0])) break v * u[1];
    } else null;
}

fn matrix(s: []const u8) Matrix {
    var out: Matrix = .{};
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, s, i, '(')) |open| {
        const close = std.mem.indexOfScalarPos(u8, s, open, ')') orelse break;
        const name = std.mem.trim(u8, s[i..open], " \t\r\n,");
        i = close + 1;
        var v: [6]f64 = @splat(0);
        var n: Numbers = .{ .s = s[open + 1 .. close] };
        var count: usize = 0;
        while (count < 6) : (count += 1) v[count] = n.next() orelse break;
        if (count == 0) continue;
        const r = std.math.degreesToRadians(v[0]);
        const m: Matrix = if (is(name, "matrix")) .{ .a = v[0], .b = v[1], .c = v[2], .d = v[3], .e = v[4], .f = v[5] } //
            else if (is(name, "translate")) .{ .e = v[0], .f = v[1] } //
            else if (is(name, "scale")) .{ .a = v[0], .d = if (count > 1) v[1] else v[0] } //
            else if (is(name, "rotate")) (Matrix{ .e = -v[1], .f = -v[2] }).then(.{ .a = @cos(r), .b = @sin(r), .c = -@sin(r), .d = @cos(r) }).then(.{ .e = v[1], .f = v[2] }) //
            else if (is(name, "skewX")) .{ .c = @tan(r) } //
            else if (is(name, "skewY")) .{ .b = @tan(r) } //
            else continue;
        out = m.then(out);
    }
    return out;
}

const Clear = struct { color: Color, alpha: f64 = 1 };

/// Returns null for what is not a color.
fn color(text: []const u8) ?Clear {
    const s = trim(text);
    if (s.len == 0) return null;
    if (s[0] == '#') {
        const v = std.fmt.parseInt(u32, s[1..], 16) catch return null;
        const part = struct {
            fn f(x: u32, shift: u5, short: bool) u16 {
                return if (short) @intCast((x >> shift & 15) * 17) else @intCast(x >> shift & 255);
            }
        }.f;
        return switch (s.len) {
            4 => .{ .color = .{ part(v, 8, true), part(v, 4, true), part(v, 0, true) } },
            5 => .{ .color = .{ part(v, 12, true), part(v, 8, true), part(v, 4, true) }, .alpha = @as(f64, @floatFromInt(part(v, 0, true))) / 255 },
            7 => .{ .color = .{ part(v, 16, false), part(v, 8, false), part(v, 0, false) } },
            9 => .{ .color = .{ part(v, 24, false), part(v, 16, false), part(v, 8, false) }, .alpha = @as(f64, @floatFromInt(part(v, 0, false))) / 255 },
            else => null,
        };
    }
    if (std.mem.indexOfScalar(u8, s, '(')) |open| {
        var v: [4]f64 = .{ 0, 0, 0, 1 };
        var n: Numbers = .{ .s = s[open + 1 ..] };
        for (&v, 0..) |*x, i| {
            if (i == 3) if (std.mem.indexOfScalarPos(u8, n.s, n.i, '/')) |slash| {
                n.i = slash + 1;
            };
            x.* = n.next() orelse if (i == 3) break else return null;
            const unit = n.s[n.i..];
            if (std.mem.startsWith(u8, unit, "%")) {
                x.* /= 100;
                if (i < 3 and s[0] == 'r') x.* *= 255;
                n.i += 1;
            } else if (std.mem.startsWith(u8, unit, "deg")) n.i += 3;
        }
        if (std.mem.startsWith(u8, s, "hsl")) {
            const hue = @mod(v[0], 360) / 30;
            const a = std.math.clamp(v[1], 0, 1) * @min(v[2], 1 - v[2]);
            const light = v[2];
            for (v[0..3], [3]f64{ 0, 8, 4 }) |*x, k| {
                const at = @mod(k + hue, 12);
                x.* = (light - a * @max(-1, @min(at - 3, 9 - at, 1))) * 255;
            }
        } else if (!std.mem.startsWith(u8, s, "rgb")) return null;
        var c: Color = undefined;
        for (&c, v[0..3]) |*o, x| o.* = @intFromFloat(@round(std.math.clamp(x, 0, 255)));
        return .{ .color = c, .alpha = std.math.clamp(v[3], 0, 1) };
    }
    if (std.ascii.eqlIgnoreCase(s, "transparent")) return .{ .color = .{ 0, 0, 0 }, .alpha = 0 };
    if (s.len > 24) return null;
    var buf: [24]u8 = undefined;
    const v = names.get(std.ascii.lowerString(&buf, s)) orelse return null;
    return .{ .color = .{ @intCast(v >> 16), @intCast(v >> 8 & 255), @intCast(v & 255) } };
}

/// `current` is the color of text around, which can be set later on the same element.
const Paint = union(enum) { none, current, color: Clear, link: []const u8 };

/// What elements take over from the one around them.
const Look = struct {
    fill: Paint = .{ .color = .{ .color = .{ 0, 0, 0 } } },
    stroke: Paint = .none,
    fill_opacity: f64 = 1,
    stroke_opacity: f64 = 1,
    width: f64 = 1,
    cap: vector.Cap = .butt,
    join: vector.Join = .miter,
    dash: [2]f64 = .{ 0, 0 },
    alternate: bool = false,
    current: Clear = .{ .color = .{ 0, 0, 0 } },
    hidden: bool = false,
};

/// What applies to one element only.
const Own = struct {
    opacity: f64 = 1,
    shown: bool = true,
    alone: bool = false,
    mode: Mode = .normal,
    stop: Clear = .{ .color = .{ 0, 0, 0 } },
    stop_opacity: f64 = 1,
};

const Rule = struct { selector: []const u8, body: []const u8 };

const Loader = struct {
    gpa: Allocator,
    arena: Allocator,
    d: *Document,
    w: *Warnings,
    ids: std.StringHashMapUnmanaged(*Element) = .empty,
    rules: std.ArrayList(Rule) = .empty,
    size: [2]f64 = .{ 0, 0 },
    /// Elements that may still be looked at. Links can repeat them many times.
    budget: usize = max_elements * 2,
    /// Whether the element uses clipping in the way that this program writes lines.
    known: bool = false,

    fn collect(l: *Loader, e: *Element) !void {
        if (e.get("id")) |id| {
            const slot = try l.ids.getOrPut(l.arena, id);
            if (!slot.found_existing) slot.value_ptr.* = e;
        }
        if (is(e.name, "style")) try l.sheet(e.text.items);
        for (e.children.items) |c| try l.collect(c);
    }

    fn sheet(l: *Loader, given: []const u8) !void {
        var text: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < given.len) {
            if (std.mem.startsWith(u8, given[i..], "/*")) {
                i = (std.mem.indexOfPos(u8, given, i + 2, "*/") orelse break) + 2;
                continue;
            }
            try text.append(l.arena, given[i]);
            i += 1;
        }
        const s = text.items;
        i = 0;
        while (std.mem.indexOfScalarPos(u8, s, i, '{')) |open| {
            const head = trim(s[i..open]);
            if (head.len > 0 and head[0] == '@') {
                // Rules for some screens only, fonts and imports are skipped as a whole.
                var depth: usize = 0;
                i = for (s[open..], open..) |c, k| {
                    if (c == '{') depth += 1;
                    if (c == '}') depth -= 1;
                    if (depth == 0) break k + 1;
                } else s.len;
                continue;
            }
            const close = std.mem.indexOfScalarPos(u8, s, open, '}') orelse break;
            i = close + 1;
            var all = std.mem.splitScalar(u8, head, ',');
            while (all.next()) |one| try l.rules.append(l.arena, .{ .selector = trim(one), .body = s[open + 1 .. close] });
        }
    }

    fn matches(e: *const Element, s: []const u8, kind: u2) bool {
        const dot = std.mem.indexOfScalar(u8, s, '.');
        switch (kind) {
            0 => return is(s, "*") or is(s, e.name),
            1 => {
                const at = dot orelse return false;
                if (at > 0 and !is(s[0..at], e.name)) return false;
                var have = std.mem.tokenizeAny(u8, e.get("class") orelse return false, " \t\r\n");
                while (have.next()) |c| if (is(c, s[at + 1 ..])) return true;
                return false;
            },
            else => return s.len > 1 and s[0] == '#' and is(s[1..], e.get("id") orelse return false),
        }
    }

    /// Takes everything that says how an element looks, the most specific last.
    fn style(l: *Loader, e: *const Element, look: *Look, own: *Own) void {
        for (e.attributes) |a| l.set(a.name, a.value, look, own);
        for ([_]u2{ 0, 1, 2 }) |kind| for (l.rules.items) |r| if (matches(e, r.selector, kind)) l.declarations(r.body, look, own);
        if (e.get("style")) |s| l.declarations(s, look, own);
    }

    fn declarations(l: *Loader, body: []const u8, look: *Look, own: *Own) void {
        var all = std.mem.splitScalar(u8, body, ';');
        while (all.next()) |one| {
            const colon = std.mem.indexOfScalar(u8, one, ':') orelse continue;
            var value = trim(one[colon + 1 ..]);
            if (std.mem.endsWith(u8, value, "!important")) value = trim(value[0 .. value.len - 10]);
            l.set(trim(one[0..colon]), value, look, own);
        }
    }

    fn share(s: []const u8, old: f64) f64 {
        return std.math.clamp(length(s, 1) orelse return old, 0, 1);
    }

    fn painted(s: []const u8, old: Paint) Paint {
        if (is(s, "none")) return .none;
        if (std.ascii.eqlIgnoreCase(s, "currentColor")) return .current;
        if (std.mem.startsWith(u8, s, "url(")) {
            const close = std.mem.indexOfScalar(u8, s, ')') orelse return old;
            const link = std.mem.trim(u8, s[4..close], " \t\r\n\"'");
            return if (link.len > 1 and link[0] == '#') .{ .link = link[1..] } else .none;
        }
        return .{ .color = color(s) orelse return old };
    }

    fn set(l: *Loader, name: []const u8, given: []const u8, look: *Look, own: *Own) void {
        const v = trim(given);
        if (is(v, "inherit")) return;
        const Key = enum { fill, stroke, @"fill-opacity", @"stroke-opacity", @"stroke-width", @"stroke-linecap", @"stroke-linejoin", @"stroke-dasharray", @"fill-rule", color, visibility, opacity, display, isolation, @"mix-blend-mode", @"stop-color", @"stop-opacity", @"clip-path", mask, filter };
        switch (std.meta.stringToEnum(Key, name) orelse return) {
            .fill => look.fill = painted(v, look.fill),
            .stroke => look.stroke = painted(v, look.stroke),
            .@"fill-opacity" => look.fill_opacity = share(v, look.fill_opacity),
            .@"stroke-opacity" => look.stroke_opacity = share(v, look.stroke_opacity),
            .@"stroke-width" => look.width = @max(0, length(v, std.math.hypot(l.size[0], l.size[1]) / @sqrt(2.0)) orelse look.width),
            .@"stroke-linecap" => look.cap = std.meta.stringToEnum(vector.Cap, v) orelse look.cap,
            .@"stroke-linejoin" => look.join = std.meta.stringToEnum(vector.Join, v) orelse .miter,
            .@"stroke-dasharray" => {
                look.dash = .{ 0, 0 };
                var n: Numbers = .{ .s = v };
                const first = n.next() orelse return;
                look.dash = .{ first, n.next() orelse first };
                if (n.next() != null) l.w.add("Dashes with more than two lengths were simplified.");
            },
            .@"fill-rule" => look.alternate = is(v, "evenodd"),
            .color => look.current = color(v) orelse look.current,
            .visibility => look.hidden = is(v, "hidden") or is(v, "collapse"),
            .opacity => own.opacity = share(v, own.opacity),
            .display => own.shown = !is(v, "none"),
            .isolation => own.alone = is(v, "isolate"),
            .@"mix-blend-mode" => for (std.enums.values(Mode)) |m| {
                if (modeName(m)) |n| if (is(n, v)) {
                    own.mode = m;
                };
            },
            .@"stop-color" => own.stop = if (std.ascii.eqlIgnoreCase(v, "currentColor")) look.current else color(v) orelse own.stop,
            .@"stop-opacity" => own.stop_opacity = share(v, own.stop_opacity),
            .@"clip-path", .mask, .filter => if (!is(v, "none") and !l.known) l.w.add("Clipping, masks and filters were left out."),
        }
    }

    fn target(l: *const Loader, e: *const Element) ?*Element {
        const link = e.get("href") orelse return null;
        return if (link.len > 1 and link[0] == '#') l.ids.get(link[1..]) else null;
    }

    fn walk(l: *Loader, e: *Element, around: Look, m: Matrix, parent: u32, depth: usize) doc.Error!void {
        if (l.budget == 0) return error.TooLarge;
        l.budget -= 1;
        if (depth > max_nesting) return error.Unsupported;
        const Tag = enum { svg, g, a, @"switch", symbol, use, path, rect, circle, ellipse, line, polyline, polygon, text, image, foreignObject, script };
        const tag = std.meta.stringToEnum(Tag, e.name) orelse return;
        var look = around;
        var own: Own = .{};
        const outline = e.get("data-outline") orelse "";
        l.known = is(outline, "inside");
        l.style(e, &look, &own);
        l.known = false;
        var here = if (e.get("transform")) |t| matrix(t).then(m) else m;
        switch (tag) {
            .script => l.w.add("Scripts were left out."),
            .text => l.w.add("Text was left out. Turn it into paths before saving the SVG file."),
            .image, .foreignObject => l.w.add("Pictures inside the file were left out."),
            .path, .rect, .circle, .ellipse, .line, .polyline, .polygon => {
                const s = try l.shape(e, @tagName(tag), &look) orelse return;
                try l.put(e, s[0], s[1].then(here), look, own, parent, is(outline, "inside"));
            },
            .svg, .g, .a, .@"switch", .symbol, .use => {
                if (is(outline, "outside") and e.children.items.len == 2) if (try l.outside(e, look, own, here, parent)) return;
                var into = parent;
                const named = e.get("data-name") != null or e.get("label") != null or e.get("inkscape:label") != null;
                if ((named or own.opacity != 1 or own.mode != .normal or !own.shown) and l.d.depth(parent) + 2 < doc.max_depth) {
                    const n = try l.add(.group, e, "Group", own, parent);
                    n.through = own.opacity == 1 and own.mode == .normal and !own.alone;
                    into = n.id;
                }
                const count = l.d.nodes.items.len;
                if (tag == .use) {
                    here = (Matrix{ .e = e.number("x", l.size[0]), .f = e.number("y", l.size[1]) }).then(here);
                    if (l.target(e)) |t| {
                        // Links in circles end here.
                        if (depth > 40) return error.Unsupported;
                        try l.walk(t, look, here, into, depth + 5);
                    } else l.w.add("Links to other files were not followed.");
                } else {
                    if (tag == .svg and depth > 0) here = (Matrix{ .e = e.number("x", l.size[0]), .f = e.number("y", l.size[1]) }).then(here);
                    for (e.children.items) |c| if (!is(c.name, "symbol")) try l.walk(c, look, here, into, depth + 1);
                }
                if (into != parent and l.d.nodes.items.len == count) l.d.remove(l.gpa, into);
            },
        }
    }

    fn add(l: *Loader, kind: doc.Kind, e: *const Element, fallback: []const u8, own: Own, parent: u32) !*doc.Node {
        var name = e.get("data-name") orelse e.get("inkscape:label") orelse e.get("id") orelse fallback;
        for (e.children.items) |c| if (is(c.name, "title") and c.text.items.len > 0) {
            name = c.text.items;
        };
        name = name[0..@min(name.len, 200)];
        while (!std.unicode.utf8ValidateSlice(name)) name = name[0 .. name.len - 1];
        l.d.active = 0;
        const n = try l.d.add(l.gpa, kind, if (trim(name).len > 0) name else fallback);
        n.parent = parent;
        n.opacity = @floatCast(own.opacity);
        n.mode = own.mode;
        n.visible = own.shown;
        return n;
    }

    const Placed = struct { Shape, Matrix };

    /// The geometry of an element, and where it is.
    fn shape(l: *Loader, e: *const Element, tag: []const u8, look: *const Look) doc.Error!?Placed {
        const w, const h = l.size;
        var s: Shape = .{ .kind = .path };
        var m: Matrix = .{};
        if (is(tag, "rect")) {
            s.width = @floatCast(e.number("width", w));
            s.height = @floatCast(e.number("height", h));
            if (!(s.width > 0 and s.height > 0)) return null;
            const rx = if (e.get("rx")) |v| length(v, w) else null;
            const ry = if (e.get("ry")) |v| length(v, h) else null;
            const r = [2]f64{ @min(@max(0, rx orelse ry orelse 0), s.width / 2), @min(@max(0, ry orelse rx orelse 0), s.height / 2) };
            m = .{ .e = e.number("x", w), .f = e.number("y", h) };
            if (r[0] == r[1]) {
                s.kind = .rectangle;
                s.radius = @floatCast(rx orelse ry orelse 0);
                if (s.radius < 0) s.radius = 0;
            } else {
                const all = try l.arena.alloc(vector.Outline, 1);
                all[0] = .{ .nodes = try vector.round(l.arena, s.width, s.height, r[0], r[1]) };
                s.outlines = all;
            }
        } else if (is(tag, "circle") or is(tag, "ellipse")) {
            const around = is(tag, "circle");
            const rx = e.number(if (around) "r" else "rx", w);
            const ry = if (around) rx else e.number("ry", h);
            if (!(rx > 0 and ry > 0)) return null;
            s.kind = .ellipse;
            s.width = @floatCast(rx * 2);
            s.height = @floatCast(ry * 2);
            m = .{ .e = e.number("cx", w) - rx, .f = e.number("cy", h) - ry };
        } else if (is(tag, "line")) {
            m = .{ .e = e.number("x1", w), .f = e.number("y1", h) };
            s.kind = .line;
            s.width = @floatCast(e.number("x2", w) - m.e);
            s.height = @floatCast(e.number("y2", h) - m.f);
            if (s.width == 0 and s.height == 0) return null;
        } else {
            var b: vector.Builder = .{ .gpa = l.arena };
            if (is(tag, "path")) try path(&b, e.get("d") orelse return null) else {
                var n: Numbers = .{ .s = e.get("points") orelse return null };
                var first = true;
                while (n.next()) |x| {
                    const y = n.next() orelse break;
                    if (first) try b.move(x, y) else try b.line(x, y);
                    first = false;
                }
                try b.end(is(tag, "polygon"));
            }
            for (b.all.items) |*o| if (look.alternate and o.op == .same) {
                o.op = .exclude;
            };
            s.outlines = b.all.items;
            if (s.outlines.len == 0) return null;
        }
        return .{ s, m };
    }

    /// The gradient of a link, for a shape that covers `box`, or a plain color.
    fn gradient(l: *Loader, id: []const u8, look: Look, box: [4]f64, s: *Shape) doc.Error!void {
        var e = l.ids.get(id) orelse return;
        const radial = is(e.name, "radialGradient");
        if (!radial and !is(e.name, "linearGradient")) return l.w.add("Patterns were left out.");
        var chain: [8]*Element = undefined;
        var count: usize = 0;
        while (count < chain.len) {
            chain[count] = e;
            count += 1;
            e = l.target(e) orelse break;
        }
        const get = struct {
            fn f(all: []*Element, name: []const u8) ?[]const u8 {
                return for (all) |x| {
                    if (x.get(name)) |v| break v;
                } else null;
            }
        }.f;
        const all = chain[0..count];
        var stops: [2]Clear = undefined;
        var offsets: [2]f64 = .{ 0, 1 };
        var n: usize = 0;
        for (all) |x| {
            for (x.children.items) |c| if (is(c.name, "stop")) {
                var ignored = look;
                var own: Own = .{};
                l.style(c, &ignored, &own);
                const k = @min(n, 1);
                stops[k] = .{ .color = own.stop.color, .alpha = own.stop.alpha * own.stop_opacity };
                offsets[k] = share(c.get("offset") orelse "0", 0);
                n += 1;
            };
            if (n > 0) break;
        }
        if (n == 0) return;
        s.fill = stops[0].color;
        const last = stops[if (n > 1) 1 else 0];
        const whole = get(all, "gradientUnits") != null and is(get(all, "gradientUnits").?, "userSpaceOnUse");
        const full: [2]f64 = if (whole) l.size else .{ 1, 1 };
        const value = struct {
            fn f(v: ?[]const u8, of: f64, other: f64) f64 {
                return if (v) |x| length(x, of) orelse other else other;
            }
        }.f;
        var m = matrix(get(all, "gradientTransform") orelse "");
        const size = [2]f64{ @max(1e-6, box[2] - box[0]), @max(1e-6, box[3] - box[1]) };
        if (!whole) m = m.then(.{ .a = size[0], .d = size[1], .e = box[0], .f = box[1] });
        const from = if (radial) m.map(value(get(all, "cx"), full[0], full[0] / 2), value(get(all, "cy"), full[1], full[1] / 2)) //
            else m.map(value(get(all, "x1"), full[0], 0), value(get(all, "y1"), full[1], 0));
        const r = value(get(all, "r"), full[0], full[0] / 2);
        const to = if (radial) [2]f64{ from[0] + r * std.math.hypot(m.a, m.b), from[1] } //
            else m.map(value(get(all, "x2"), full[0], full[0]), value(get(all, "y2"), full[1], 0));
        s.fade = .{
            .end = last.color,
            .opacity = @floatCast(stops[0].alpha * look.fill_opacity),
            .end_opacity = @floatCast(last.alpha * look.fill_opacity),
            .angle = if (radial) 90 else @floatCast(std.math.radiansToDegrees(std.math.atan2(from[1] - to[1], to[0] - from[0]))),
            .radial = radial,
        };
        // Here a gradient always covers the shape exactly.
        const g = source.Fade.of(s.fill.?, s.fade.?, box, .{}).g;
        var off: f64 = @abs(offsets[0]) + @abs(1 - offsets[1]);
        const slack = 0.01 * (size[0] + size[1]);
        const len = @max(1e-6, std.math.hypot(to[0] - from[0], to[1] - from[1]));
        if (radial) {
            const off_center = std.math.hypot(g.from[0] - from[0], g.from[1] - from[1]);
            const other_size = @abs(std.math.hypot(g.to[0] - g.from[0], g.to[1] - g.from[1]) - len);
            off += @max(0, off_center + other_size - slack) / slack;
        } else for ([2][4]f64{ .{ g.from[0], g.from[1], from[0], from[1] }, .{ g.to[0], g.to[1], to[0], to[1] } }) |v| {
            // Across its direction, a straight gradient is the same everywhere.
            const away = @abs((v[0] - v[2]) * (to[0] - from[0]) + (v[1] - v[3]) * (to[1] - from[1])) / len;
            off += @max(0, away - slack) / slack;
        }
        if (n != 2 or off > 0.02) l.w.add("Gradients were simplified to two colors across each shape.");
    }

    fn put(l: *Loader, e: *const Element, given: Shape, m: Matrix, look: Look, given_own: Own, parent: u32, inside: bool) doc.Error!void {
        var s = given;
        var own = given_own;
        if (look.hidden) own.shown = false;
        s.position = .center;
        var stroke_opacity = look.stroke_opacity;
        const stroke: Paint = if (look.stroke == .current) .{ .color = look.current } else look.stroke;
        const fill: Paint = if (look.fill == .current) .{ .color = look.current } else look.fill;
        switch (stroke) {
            .none, .current => {},
            .color => |c| {
                s.stroke = c.color;
                stroke_opacity *= c.alpha;
            },
            .link => {
                s.stroke = .{ 0, 0, 0 };
                l.w.add("Lines with a gradient or pattern became black.");
            },
        }
        if (look.width == 0 or stroke_opacity == 0) s.stroke = null;
        s.stroke_width = @floatCast(if (look.width > 0) look.width else 1);
        s.cap = look.cap;
        s.join = look.join;
        if (look.dash[0] > 0 and look.dash[1] > 0) s.dash = .{ @floatCast(look.dash[0]), @floatCast(look.dash[1]) };
        if (inside) {
            s.stroke_width /= 2;
            s.position = .inside;
        }
        var fill_opacity = look.fill_opacity;
        if (s.kind != .line) switch (fill) {
            .none, .current => {},
            .color => |c| {
                s.fill = c.color;
                fill_opacity *= c.alpha;
            },
            .link => |id| {
                var probe = s;
                probe.stroke_width = 1;
                if (!probe.valid()) return l.w.add("Some shapes were too large or had too many points, and were left out.");
                try l.gradient(id, look, try s.box(l.arena), &s);
                fill_opacity = 1;
            },
        };
        if (fill_opacity == 0) s.fill = null;
        if (s.fill == null and s.stroke == null) return;
        if (s.stroke == null) {
            // Left at its usual value, as nothing shows it.
            s.position = .inside;
            s.stroke_width = 4;
            own.opacity *= fill_opacity;
        } else if (s.fill == null) {
            own.opacity *= stroke_opacity;
        } else if (stroke_opacity < 1) {
            // A layer for each, because a line has no opacity of its own.
            var inner = s;
            inner.stroke = null;
            var one = own;
            one.opacity *= fill_opacity;
            try l.keep(e, inner, m, one, parent);
            s.fill = null;
            s.fade = null;
            own.opacity *= stroke_opacity;
        } else if (fill_opacity < 1) {
            const part: f32 = @floatCast(fill_opacity);
            s.fade = .{ .end = s.fill.?, .opacity = part, .end_opacity = part };
        }
        try l.keep(e, s, m, own, parent);
    }

    fn keep(l: *Loader, e: *const Element, s: Shape, m: Matrix, own: Own, parent: u32) doc.Error!void {
        const what: source.Source = .{ .matrix = m, .what = .{ .shape = s } };
        if (!what.valid()) return l.w.add("Some shapes were too large or had too many points, and were left out.");
        var px = source.render(l.gpa, what) catch |x| return if (x == error.TooLarge) l.w.add("Some shapes were too large or had too many points, and were left out.") else x;
        errdefer px.deinit(l.gpa);
        var owned = try what.clone(l.gpa);
        errdefer owned.deinit(l.gpa);
        const n = try l.add(.pixel, e, switch (s.kind) {
            .rectangle => "Box",
            .ellipse => "Oval",
            .line => "Line",
            else => "Path",
        }, own, parent);
        n.pixels = px;
        n.source = owned;
    }

    /// A line outside of its shape, which this program writes as two elements.
    fn outside(l: *Loader, e: *Element, around: Look, own: Own, m: Matrix, parent: u32) doc.Error!bool {
        const a = e.children.items[0];
        const b = e.children.items[1];
        if (!is(a.name, b.name)) return false;
        var looks: [2]Look = .{ around, around };
        var ignored: Own = .{};
        l.known = true;
        for ([2]*Element{ a, b }, &looks) |x, *k| l.style(x, k, &ignored);
        l.known = false;
        const s = try l.shape(a, a.name, &looks[0]) orelse return false;
        var look = looks[1];
        look.fill = looks[0].fill;
        look.width /= 2;
        const from = l.d.nodes.items.len;
        try l.put(e, s[0], s[1].then(m), look, own, parent, false);
        for (l.d.nodes.items[from..]) |*n| if (n.source.?.what.shape.stroke != null) {
            n.source.?.what.shape.position = .outside;
            const px = try source.render(l.gpa, n.source.?);
            n.pixels.deinit(l.gpa);
            n.pixels = px;
        };
        return true;
    }
};

/// Reads as far as the data makes sense, as browsers do.
fn path(b: *vector.Builder, d: []const u8) !void {
    var n: Numbers = .{ .s = d };
    var c: u8 = 0;
    var at: [2]f64 = .{ 0, 0 };
    var start = at;
    // The last control point, for curves that go on smoothly.
    var bend: [2]f64 = at;
    var before: u8 = 0;
    while (true) {
        n.space();
        if (n.i >= d.len) break;
        if (std.ascii.isAlphabetic(d[n.i])) {
            c = d[n.i];
            n.i += 1;
        } else if (c == 0 or c == 'Z' or c == 'z') break;
        const up = std.ascii.toUpper(c);
        if (before == 0 and up != 'M') break;
        const o: [2]f64 = if (std.ascii.isLower(c)) at else .{ 0, 0 };
        if (up == 'Z') {
            try b.close();
            at = start;
            b.at = at;
            before = up;
            continue;
        }
        const need: usize = switch (up) {
            'M', 'L', 'T' => 2,
            'H', 'V' => 1,
            'C' => 6,
            'S', 'Q' => 4,
            'A' => 7,
            else => break,
        };
        var v: [7]f64 = undefined;
        const complete = for (v[0..need], 0..) |*x, i| {
            x.* = if (up == 'A' and (i == 3 or i == 4)) @floatFromInt(@intFromBool(n.flag() orelse break false)) else n.next() orelse break false;
        } else true;
        if (!complete) break;
        // Pairs are points, relative or not.
        if (up != 'H' and up != 'V' and up != 'A') for (v[0..need], 0..) |*x, i| {
            x.* += o[i % 2];
        };
        var to = [2]f64{ v[need - @min(need, 2)], v[need - 1] };
        switch (up) {
            'M' => {
                try b.end(false);
                try b.move(to[0], to[1]);
                start = to;
                // More points after the first are lines.
                c = if (c == 'M') 'L' else 'l';
            },
            'H', 'V' => {
                to = if (up == 'H') .{ v[0] + o[0], at[1] } else .{ at[0], v[0] + o[1] };
                try b.line(to[0], to[1]);
            },
            'C' => {
                bend = .{ v[2], v[3] };
                try b.cubic(.{ v[0], v[1] }, bend, to);
            },
            'S' => {
                const first = if (before == 'C' or before == 'S') [2]f64{ 2 * at[0] - bend[0], 2 * at[1] - bend[1] } else at;
                bend = .{ v[0], v[1] };
                try b.cubic(first, bend, to);
            },
            'Q', 'T' => {
                bend = if (up == 'Q') .{ v[0], v[1] } else if (before == 'Q' or before == 'T') .{ 2 * at[0] - bend[0], 2 * at[1] - bend[1] } else at;
                try b.quadratic(bend, to);
            },
            'A' => {
                to = .{ v[5] + o[0], v[6] + o[1] };
                try arc(b, at, .{ @abs(v[0]), @abs(v[1]) }, std.math.degreesToRadians(v[2]), v[3] != 0, v[4] != 0, to);
            },
            else => try b.line(to[0], to[1]),
        }
        at = to;
        before = up;
    }
    try b.end(false);
}

/// An arc between two points, as up to four curves. From the notes on arcs in the SVG specification.
fn arc(b: *vector.Builder, from: [2]f64, radii: [2]f64, turn: f64, large: bool, sweep: bool, to: [2]f64) !void {
    var rx, var ry = radii;
    if (rx < 1e-9 or ry < 1e-9 or std.meta.eql(from, to)) return b.line(to[0], to[1]);
    const cos = @cos(turn);
    const sin = @sin(turn);
    const hx = (from[0] - to[0]) / 2;
    const hy = (from[1] - to[1]) / 2;
    const x = cos * hx + sin * hy;
    const y = cos * hy - sin * hx;
    const over = x * x / (rx * rx) + y * y / (ry * ry);
    if (over > 1) {
        rx *= @sqrt(over);
        ry *= @sqrt(over);
    }
    const below = rx * rx * y * y + ry * ry * x * x;
    const k = @sqrt(@max(0, (rx * rx * ry * ry - below) / below)) * @as(f64, if (large == sweep) -1 else 1);
    const cx = k * rx * y / ry;
    const cy = -k * ry * x / rx;
    const mid = [2]f64{ cos * cx - sin * cy + (from[0] + to[0]) / 2, sin * cx + cos * cy + (from[1] + to[1]) / 2 };
    const first = std.math.atan2((y - cy) / ry, (x - cx) / rx);
    var span = std.math.atan2((-y - cy) / ry, (-x - cx) / rx) - first;
    if (sweep and span < 0) span += std.math.tau;
    if (!sweep and span > 0) span -= std.math.tau;
    const n: usize = @intFromFloat(std.math.clamp(@ceil(@abs(span) / (std.math.pi / 2.0) - 1e-9), 1, 4));
    const step = span / @as(f64, @floatFromInt(n));
    const reach = 4.0 / 3.0 * @tan(step / 4);
    const m: Matrix = .{ .a = cos * rx, .b = sin * rx, .c = -sin * ry, .d = cos * ry, .e = mid[0], .f = mid[1] };
    for (0..n) |i| {
        const a = first + step * @as(f64, @floatFromInt(i));
        const z = a + step;
        try b.cubic(m.map(@cos(a) - reach * @sin(a), @sin(a) + reach * @cos(a)), m.map(@cos(z) + reach * @sin(z), @sin(z) - reach * @cos(z)), if (i + 1 == n) to else m.map(@cos(z), @sin(z)));
    }
}

pub fn load(gpa: Allocator, bytes: []const u8, w: *Warnings) doc.Error!Document {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.BadFile;
    var p: Parser = .{ .arena = arena, .b = if (std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) bytes[3..] else bytes };
    const root = try p.parse();
    if (!is(root.name, "svg")) return error.BadFile;

    // The size in pixels, and the area of the drawing that fills it.
    var view: ?[4]f64 = null;
    if (root.get("viewBox")) |s| {
        var n: Numbers = .{ .s = s };
        var v: [4]f64 = undefined;
        for (&v) |*x| x.* = n.next() orelse break;
        if (n.i == s.len and v[2] > 0 and v[3] > 0) view = v;
    }
    var size: [2]f64 = if (view) |v| .{ v[2], v[3] } else .{ 300, 150 };
    const given = [2]?f64{ fixed(root.get("width")), fixed(root.get("height")) };
    if (given[0] != null and given[1] != null) size = .{ given[0].?, given[1].? } //
    else if (given[0]) |v| size = .{ v, size[1] * v / size[0] } //
    else if (given[1]) |v| size = .{ size[0] * v / size[1], v };
    if (!(size[0] <= doc.max_side and size[1] <= doc.max_side)) return error.TooLarge;
    var d: Document = .{ .w = @intFromFloat(@max(1, @ceil(size[0] - 1e-6))), .h = @intFromFloat(@max(1, @ceil(size[1] - 1e-6))) };
    errdefer d.deinit(gpa);
    try doc.checkSize(d.w, d.h);

    var m: Matrix = .{};
    var l: Loader = .{ .gpa = gpa, .arena = arena, .d = &d, .w = w, .size = size };
    if (view) |v| {
        l.size = .{ v[2], v[3] };
        var sx = size[0] / v[2];
        var sy = size[1] / v[3];
        const fit = root.get("preserveAspectRatio") orelse "";
        if (!std.mem.startsWith(u8, trim(fit), "none")) {
            sx = if (std.mem.indexOf(u8, fit, "slice") != null) @max(sx, sy) else @min(sx, sy);
            sy = sx;
        }
        m = .{ .a = sx, .d = sy, .e = (size[0] - v[2] * sx) / 2 - v[0] * sx, .f = (size[1] - v[3] * sy) / 2 - v[1] * sy };
    }
    try l.collect(root);
    try l.walk(root, .{}, m, 0, 0);
    if (d.nodes.items.len == 0) {
        d.active = 0;
        _ = try d.add(gpa, .pixel, "Layer 1");
    }
    d.active = d.nodes.items[d.nodes.items.len - 1].id;
    try d.validate();
    return d;
}

fn fixed(s: ?[]const u8) ?f64 {
    const v = s orelse return null;
    if (std.mem.endsWith(u8, trim(v), "%")) return null;
    const n = length(v, 0) orelse return null;
    return if (n > 0) n else null;
}

const names = std.StaticStringMap(u32).initComptime(.{
    .{ "aliceblue", 0xf0f8ff },            .{ "antiquewhite", 0xfaebd7 },   .{ "aqua", 0x00ffff },             .{ "aquamarine", 0x7fffd4 },        .{ "azure", 0xf0ffff },
    .{ "beige", 0xf5f5dc },                .{ "bisque", 0xffe4c4 },         .{ "black", 0x000000 },            .{ "blanchedalmond", 0xffebcd },    .{ "blue", 0x0000ff },
    .{ "blueviolet", 0x8a2be2 },           .{ "brown", 0xa52a2a },          .{ "burlywood", 0xdeb887 },        .{ "cadetblue", 0x5f9ea0 },         .{ "chartreuse", 0x7fff00 },
    .{ "chocolate", 0xd2691e },            .{ "coral", 0xff7f50 },          .{ "cornflowerblue", 0x6495ed },   .{ "cornsilk", 0xfff8dc },          .{ "crimson", 0xdc143c },
    .{ "cyan", 0x00ffff },                 .{ "darkblue", 0x00008b },       .{ "darkcyan", 0x008b8b },         .{ "darkgoldenrod", 0xb8860b },     .{ "darkgray", 0xa9a9a9 },
    .{ "darkgreen", 0x006400 },            .{ "darkgrey", 0xa9a9a9 },       .{ "darkkhaki", 0xbdb76b },        .{ "darkmagenta", 0x8b008b },       .{ "darkolivegreen", 0x556b2f },
    .{ "darkorange", 0xff8c00 },           .{ "darkorchid", 0x9932cc },     .{ "darkred", 0x8b0000 },          .{ "darksalmon", 0xe9967a },        .{ "darkseagreen", 0x8fbc8f },
    .{ "darkslateblue", 0x483d8b },        .{ "darkslategray", 0x2f4f4f },  .{ "darkslategrey", 0x2f4f4f },    .{ "darkturquoise", 0x00ced1 },     .{ "darkviolet", 0x9400d3 },
    .{ "deeppink", 0xff1493 },             .{ "deepskyblue", 0x00bfff },    .{ "dimgray", 0x696969 },          .{ "dimgrey", 0x696969 },           .{ "dodgerblue", 0x1e90ff },
    .{ "firebrick", 0xb22222 },            .{ "floralwhite", 0xfffaf0 },    .{ "forestgreen", 0x228b22 },      .{ "fuchsia", 0xff00ff },           .{ "gainsboro", 0xdcdcdc },
    .{ "ghostwhite", 0xf8f8ff },           .{ "gold", 0xffd700 },           .{ "goldenrod", 0xdaa520 },        .{ "gray", 0x808080 },              .{ "green", 0x008000 },
    .{ "greenyellow", 0xadff2f },          .{ "grey", 0x808080 },           .{ "honeydew", 0xf0fff0 },         .{ "hotpink", 0xff69b4 },           .{ "indianred", 0xcd5c5c },
    .{ "indigo", 0x4b0082 },               .{ "ivory", 0xfffff0 },          .{ "khaki", 0xf0e68c },            .{ "lavender", 0xe6e6fa },          .{ "lavenderblush", 0xfff0f5 },
    .{ "lawngreen", 0x7cfc00 },            .{ "lemonchiffon", 0xfffacd },   .{ "lightblue", 0xadd8e6 },        .{ "lightcoral", 0xf08080 },        .{ "lightcyan", 0xe0ffff },
    .{ "lightgoldenrodyellow", 0xfafad2 }, .{ "lightgray", 0xd3d3d3 },      .{ "lightgreen", 0x90ee90 },       .{ "lightgrey", 0xd3d3d3 },         .{ "lightpink", 0xffb6c1 },
    .{ "lightsalmon", 0xffa07a },          .{ "lightseagreen", 0x20b2aa },  .{ "lightskyblue", 0x87cefa },     .{ "lightslategray", 0x778899 },    .{ "lightslategrey", 0x778899 },
    .{ "lightsteelblue", 0xb0c4de },       .{ "lightyellow", 0xffffe0 },    .{ "lime", 0x00ff00 },             .{ "limegreen", 0x32cd32 },         .{ "linen", 0xfaf0e6 },
    .{ "magenta", 0xff00ff },              .{ "maroon", 0x800000 },         .{ "mediumaquamarine", 0x66cdaa }, .{ "mediumblue", 0x0000cd },        .{ "mediumorchid", 0xba55d3 },
    .{ "mediumpurple", 0x9370db },         .{ "mediumseagreen", 0x3cb371 }, .{ "mediumslateblue", 0x7b68ee },  .{ "mediumspringgreen", 0x00fa9a }, .{ "mediumturquoise", 0x48d1cc },
    .{ "mediumvioletred", 0xc71585 },      .{ "midnightblue", 0x191970 },   .{ "mintcream", 0xf5fffa },        .{ "mistyrose", 0xffe4e1 },         .{ "moccasin", 0xffe4b5 },
    .{ "navajowhite", 0xffdead },          .{ "navy", 0x000080 },           .{ "oldlace", 0xfdf5e6 },          .{ "olive", 0x808000 },             .{ "olivedrab", 0x6b8e23 },
    .{ "orange", 0xffa500 },               .{ "orangered", 0xff4500 },      .{ "orchid", 0xda70d6 },           .{ "palegoldenrod", 0xeee8aa },     .{ "palegreen", 0x98fb98 },
    .{ "paleturquoise", 0xafeeee },        .{ "palevioletred", 0xdb7093 },  .{ "papayawhip", 0xffefd5 },       .{ "peachpuff", 0xffdab9 },         .{ "peru", 0xcd853f },
    .{ "pink", 0xffc0cb },                 .{ "plum", 0xdda0dd },           .{ "powderblue", 0xb0e0e6 },       .{ "purple", 0x800080 },            .{ "rebeccapurple", 0x663399 },
    .{ "red", 0xff0000 },                  .{ "rosybrown", 0xbc8f8f },      .{ "royalblue", 0x4169e1 },        .{ "saddlebrown", 0x8b4513 },       .{ "salmon", 0xfa8072 },
    .{ "sandybrown", 0xf4a460 },           .{ "seagreen", 0x2e8b57 },       .{ "seashell", 0xfff5ee },         .{ "sienna", 0xa0522d },            .{ "silver", 0xc0c0c0 },
    .{ "skyblue", 0x87ceeb },              .{ "slateblue", 0x6a5acd },      .{ "slategray", 0x708090 },        .{ "slategrey", 0x708090 },         .{ "snow", 0xfffafa },
    .{ "springgreen", 0x00ff7f },          .{ "steelblue", 0x4682b4 },      .{ "tan", 0xd2b48c },              .{ "teal", 0x008080 },              .{ "thistle", 0xd8bfd8 },
    .{ "tomato", 0xff6347 },               .{ "turquoise", 0x40e0d0 },      .{ "violet", 0xee82ee },           .{ "wheat", 0xf5deb3 },             .{ "white", 0xffffff },
    .{ "whitesmoke", 0xf5f5f5 },           .{ "yellow", 0xffff00 },         .{ "yellowgreen", 0x9acd32 },
});
