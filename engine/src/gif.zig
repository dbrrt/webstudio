//! Reads and writes GIF files, also with several frames (GIF89a).
const std = @import("std");
const Allocator = std.mem.Allocator;
const doc = @import("document.zig");

pub const max_frames = doc.max_nodes;
/// All frames of an opened file together, in pixels.
const max_total = 4 * doc.max_pixels;

pub fn detect(b: []const u8) bool {
    return std.mem.startsWith(u8, b, "GIF87a") or std.mem.startsWith(u8, b, "GIF89a");
}

pub fn size(b: []const u8) doc.Error![2]u32 {
    if (b.len < 13) return error.BadFile;
    return .{ std.mem.readInt(u16, b[6..8], .little), std.mem.readInt(u16, b[8..10], .little) };
}

/// Hands out the frames of a file one by one, each as the whole picture.
pub const Reader = struct {
    gpa: Allocator,
    b: []const u8,
    at: usize,
    w: usize,
    h: usize,
    colors: []const u8,
    /// The picture so far.
    px: []u8,
    /// The picture before the newest frame, when the next one needs it.
    kept: []u8,
    /// What happens to the newest frame before the next one.
    disposal: u3 = 0,
    area: [4]usize = @splat(0),
    delay: u32 = 0,
    count: usize = 0,

    pub fn init(gpa: Allocator, b: []const u8) doc.Error!Reader {
        const s = try size(b);
        if (!detect(b) or s[0] == 0 or s[1] == 0) return error.BadFile;
        try doc.checkSize(s[0], s[1]);
        const n = @as(usize, s[0]) * s[1] * 4;
        const px = try gpa.alloc(u8, n);
        errdefer gpa.free(px);
        @memset(px, 0);
        const kept = try gpa.alloc(u8, n);
        errdefer gpa.free(kept);
        @memset(kept, 0);
        var r: Reader = .{ .gpa = gpa, .b = b, .at = 13, .w = s[0], .h = s[1], .colors = "", .px = px, .kept = kept };
        if (b[10] & 0x80 != 0) r.colors = try r.take(@as(usize, 6) << @intCast(b[10] & 7));
        return r;
    }

    pub fn deinit(r: *Reader) void {
        r.gpa.free(r.px);
        r.gpa.free(r.kept);
    }

    fn take(r: *Reader, n: usize) ![]const u8 {
        if (n > r.b.len - r.at) return error.BadFile;
        defer r.at += n;
        return r.b[r.at..][0..n];
    }

    /// Returns whether there is another frame, which is in `px` then, for `delay` milliseconds.
    pub fn next(r: *Reader) doc.Error!bool {
        var transparent: ?u8 = null;
        var disposal: u3 = 0;
        r.delay = 0;
        while (true) {
            // Files without an end are common, and whole otherwise.
            if (r.at >= r.b.len) return if (r.count == 0) error.BadFile else false;
            switch ((try r.take(1))[0]) {
                0x21 => {
                    const label = (try r.take(1))[0];
                    if (label == 0xf9) {
                        const n = (try r.take(1))[0];
                        const c = try r.take(n);
                        if (n < 4) return error.BadFile;
                        disposal = @truncate(c[0] >> 2);
                        r.delay = @as(u32, std.mem.readInt(u16, c[1..3], .little)) * 10;
                        transparent = if (c[0] & 1 != 0) c[3] else null;
                    }
                    while (true) {
                        const n = (try r.take(1))[0];
                        if (n == 0) break;
                        _ = try r.take(n);
                    }
                },
                0x2c => break,
                0x3b => return if (r.count == 0) error.BadFile else false,
                else => return error.BadFile,
            }
        }
        r.count += 1;
        if (r.count > max_frames or r.count * r.w * r.h > max_total) return error.TooLarge;
        switch (r.disposal) {
            // The background of a GIF is see-through in every program.
            2 => for (r.area[1]..r.area[3]) |y| @memset(r.px[(y * r.w + r.area[0]) * 4 .. (y * r.w + r.area[2]) * 4], 0),
            3 => @memcpy(r.px, r.kept),
            else => {},
        }
        if (disposal == 3) @memcpy(r.kept, r.px);
        r.disposal = disposal;

        const head = try r.take(9);
        const x = std.mem.readInt(u16, head[0..2], .little);
        const y = std.mem.readInt(u16, head[2..4], .little);
        const w = std.mem.readInt(u16, head[4..6], .little);
        const h = std.mem.readInt(u16, head[6..8], .little);
        r.area = .{ @min(x, r.w), @min(y, r.h), @min(@as(usize, x) + w, r.w), @min(@as(usize, y) + h, r.h) };
        const colors = if (head[8] & 0x80 != 0) try r.take(@as(usize, 6) << @intCast(head[8] & 7)) else r.colors;
        const interlaced = head[8] & 0x40 != 0;
        const least = (try r.take(1))[0];
        if (least < 1 or least > 8) return error.BadFile;
        try r.unpack(least, .{ x, y, w, h }, interlaced, colors, transparent);
        return true;
    }

    fn unpack(r: *Reader, least: u8, area: [4]usize, interlaced: bool, colors: []const u8, transparent: ?u8) !void {
        const x0, const y0, const w, const h = area;
        const Row = struct { before: u16, last: u8, len: u16 };
        var table: [4096]Row = undefined;
        const clear = @as(u16, 1) << @intCast(least);
        for (table[0..clear], 0..) |*v, i| v.* = .{ .before = 0, .last = @intCast(i), .len = 1 };
        var next_code = clear + 2;
        var bits: u5 = @intCast(least + 1);
        var before: ?u16 = null;
        var hold: u32 = 0;
        var have: u5 = 0;
        var block: []const u8 = "";
        var text: [4096]u8 = undefined;
        const total = w * h;
        var o: usize = 0;
        var pass: usize = 0;
        var row: usize = 0;
        var col: usize = 0;
        const starts = [4]usize{ 0, 4, 2, 1 };
        const steps = [4]usize{ 8, 8, 4, 2 };
        codes: while (true) {
            while (have < bits) {
                if (block.len == 0) {
                    const n = (try r.take(1))[0];
                    // Some files end their data without the code for it.
                    if (n == 0) return if (o < total) error.BadFile else {};
                    block = try r.take(n);
                }
                hold |= @as(u32, block[0]) << have;
                block = block[1..];
                have += 8;
            }
            const code: u16 = @intCast(hold & ((@as(u32, 1) << bits) - 1));
            hold >>= bits;
            have -= bits;
            if (code == clear) {
                next_code = clear + 2;
                bits = @intCast(least + 1);
                before = null;
                continue;
            }
            if (code == clear + 1) break :codes;
            var out: []u8 = undefined;
            if (before) |p| {
                if (code > next_code) return error.BadFile;
                const known = code < next_code;
                var at = if (known) code else p;
                const len: usize = table[at].len;
                out = text[0 .. len + @intFromBool(!known)];
                var k = len;
                while (k > 0) {
                    k -= 1;
                    out[k] = table[at].last;
                    at = table[at].before;
                }
                if (!known) out[len] = out[0];
                if (next_code < 4096) {
                    table[next_code] = .{ .before = p, .last = out[0], .len = table[p].len + 1 };
                    next_code += 1;
                    if (bits < 12 and next_code == @as(u16, 1) << @intCast(bits)) bits += 1;
                }
            } else {
                if (code >= clear) return error.BadFile;
                text[0] = @intCast(code);
                out = text[0..1];
            }
            before = code;
            for (out) |v| {
                if (o == total) break;
                o += 1;
                const px = x0 + col;
                const py = y0 + row;
                if (px < r.w and py < r.h and v != (transparent orelse @as(u16, 256))) {
                    if (@as(usize, v) * 3 + 3 > colors.len) return error.BadFile;
                    const to = r.px[(py * r.w + px) * 4 ..][0..4];
                    to[0..3].* = colors[@as(usize, v) * 3 ..][0..3].*;
                    to[3] = 255;
                }
                col += 1;
                if (col < w) continue;
                col = 0;
                if (!interlaced) {
                    row += 1;
                } else {
                    row += steps[pass];
                    while (row >= h and pass < 3) {
                        pass += 1;
                        row = starts[pass];
                    }
                }
            }
        }
        if (o < total) return error.BadFile;
        // What follows the end of the picture means nothing.
        while (true) {
            const n = (try r.take(1))[0];
            if (n == 0) return;
            _ = try r.take(n);
        }
    }
};

/// Opens a file with one layer for each frame. Only the first one is visible.
pub fn load(gpa: Allocator, b: []const u8) doc.Error!doc.Document {
    var r = try Reader.init(gpa, b);
    defer r.deinit();
    var d: doc.Document = .{ .w = @intCast(r.w), .h = @intCast(r.h) };
    errdefer d.deinit(gpa);
    while (try r.next()) {
        var name: [32]u8 = undefined;
        const n = try d.add(gpa, .pixel, std.fmt.bufPrint(&name, "{s} {}", .{ doc.word("Frame"), r.count }) catch unreachable);
        // Browsers show frames without a useful time for this long.
        n.delay = if (r.delay < 20) 100 else r.delay;
        n.visible = r.count == 1;
        try n.pixels.write(gpa, .{ .x = 0, .y = 0, .w = d.w, .h = d.h }, r.px);
        n.pixels.trim(gpa);
    }
    if (d.nodes.items.len == 1) {
        d.nodes.items[0].delay = 0;
        try d.nodes.items[0].setName(gpa, doc.word("Background"));
    }
    d.active = d.nodes.items[0].id;
    return d;
}

const Palette = struct {
    /// Red, green and blue of up to 255 colors. The last number stands for transparency.
    colors: [255][3]u8 = undefined,
    len: usize = 0,
    /// The closest color for every combination of 5 bits per channel, or 0xffff when it is not known yet.
    near: [1 << 15]u16 = undefined,
    /// Whether every color of the picture is in the palette.
    exact: bool = false,

    fn closest(p: *Palette, c: [3]u8) u8 {
        const key = bin(c);
        if (!p.exact and p.near[key] != 0xffff) return @intCast(p.near[key]);
        var best: u32 = std.math.maxInt(u32);
        var at: usize = 0;
        for (p.colors[0..p.len], 0..) |q, i| {
            var d: u32 = 0;
            // Eyes tell greens apart best.
            for (0..3, [3]u32{ 3, 6, 1 }) |k, weight| {
                const e = @abs(@as(i32, q[k]) - c[k]);
                d += e * e * weight;
            }
            if (d < best) {
                best = d;
                at = i;
            }
            if (d == 0) break;
        }
        if (!p.exact) p.near[key] = @intCast(at);
        return @intCast(at);
    }
};

fn bin(c: [3]u8) usize {
    return @as(usize, c[0] >> 3) << 10 | @as(usize, c[1] >> 3) << 5 | c[2] >> 3;
}

/// Chooses up to 255 colors for a picture: all of them when there are no more, and otherwise the averages
/// of groups, which are split where their colors differ most.
fn choose(gpa: Allocator, p: *Palette, px: []const u8) !void {
    p.len = 0;
    p.exact = true;
    var seen: std.AutoHashMapUnmanaged([3]u8, void) = .empty;
    defer seen.deinit(gpa);
    var last: [3]u8 = undefined;
    var any = false;
    var i: usize = 0;
    while (i < px.len) : (i += 4) {
        if (px[i + 3] < 128) continue;
        const c = px[i..][0..3].*;
        if (any and std.meta.eql(c, last)) continue;
        any = true;
        last = c;
        if ((try seen.getOrPut(gpa, c)).found_existing) continue;
        if (p.len == p.colors.len) {
            p.exact = false;
            break;
        }
        p.colors[p.len] = c;
        p.len += 1;
    }
    if (p.exact) {
        if (p.len == 0) {
            p.colors[0] = .{ 0, 0, 0 };
            p.len = 1;
        }
        return;
    }

    const Bin = struct { n: u64 = 0, sum: [3]u64 = @splat(0) };
    const bins = try gpa.alloc(Bin, 1 << 15);
    defer gpa.free(bins);
    @memset(bins, .{});
    i = 0;
    while (i < px.len) : (i += 4) {
        if (px[i + 3] < 128) continue;
        const c = px[i..][0..3].*;
        const b = &bins[bin(c)];
        b.n += 1;
        for (0..3) |k| b.sum[k] += c[k];
    }
    var used: std.ArrayList(Bin) = .empty;
    defer used.deinit(gpa);
    for (bins) |b| if (b.n > 0) try used.append(gpa, b);
    const Group = struct {
        from: usize,
        to: usize,
        /// How much the colors differ along the channel where they do most, weighted by how many there are.
        spread: f64,
        channel: usize,

        fn of(all: []const Bin, from: usize, to: usize) @This() {
            var best: f64 = 0;
            var channel: usize = 0;
            for (0..3) |k| {
                var n: f64 = 0;
                var sum: f64 = 0;
                var squares: f64 = 0;
                for (all[from..to]) |b| {
                    const m: f64 = @floatFromInt(b.n);
                    const v = @as(f64, @floatFromInt(b.sum[k])) / m;
                    n += m;
                    sum += v * m;
                    squares += v * v * m;
                }
                const s = squares - sum * sum / n;
                if (s > best) {
                    best = s;
                    channel = k;
                }
            }
            return .{ .from = from, .to = to, .spread = if (to - from > 1) best else 0, .channel = channel };
        }
    };
    var groups: [p.colors.len]Group = undefined;
    groups[0] = .of(used.items, 0, used.items.len);
    var n: usize = 1;
    while (n < groups.len) {
        var at: usize = 0;
        for (groups[0..n], 0..) |g, k| {
            if (g.spread > groups[at].spread) at = k;
        }
        const g = groups[at];
        if (g.spread <= 0) break;
        const part = used.items[g.from..g.to];
        const order = struct {
            fn less(channel: usize, a: Bin, b: Bin) bool {
                return a.sum[channel] * b.n < b.sum[channel] * a.n;
            }
        };
        std.mem.sortUnstable(Bin, part, g.channel, order.less);
        var total: f64 = 0;
        var weight: f64 = 0;
        for (part) |b| {
            total += @floatFromInt(b.sum[g.channel]);
            weight += @floatFromInt(b.n);
        }
        const mean = total / weight;
        var cut: usize = 1;
        while (cut < part.len - 1 and @as(f64, @floatFromInt(part[cut].sum[g.channel])) / @as(f64, @floatFromInt(part[cut].n)) < mean) cut += 1;
        groups[at] = .of(used.items, g.from, g.from + cut);
        groups[n] = .of(used.items, g.from + cut, g.to);
        n += 1;
    }
    for (groups[0..n], p.colors[0..n]) |g, *c| {
        var all: Bin = .{};
        for (used.items[g.from..g.to]) |b| {
            all.n += b.n;
            for (0..3) |k| all.sum[k] += b.sum[k];
        }
        for (0..3) |k| c[k] = @intCast((all.sum[k] + all.n / 2) / all.n);
    }
    p.len = n;
    @memset(&p.near, 0xffff);
}

/// Writes frames one after the other.
pub const Writer = struct {
    gpa: Allocator,
    w: usize,
    h: usize,
    dither: bool,
    out: std.ArrayList(u8) = .empty,
    palette: *Palette,
    /// What the rounding of the row above and of this one left over, per channel.
    left: []f32,
    codes: Codes,
    /// The next row of the frame that is being written.
    y: usize = 0,

    pub fn init(gpa: Allocator, w: usize, h: usize, frames: usize, loop: bool, dither: bool) doc.Error!Writer {
        if (w > 65535 or h > 65535) return error.TooLarge;
        const palette = try gpa.create(Palette);
        errdefer gpa.destroy(palette);
        const left = try gpa.alloc(f32, (w + 2) * 6);
        errdefer gpa.free(left);
        var t: Writer = .{ .gpa = gpa, .w = w, .h = h, .dither = dither, .palette = palette, .left = left, .codes = .{} };
        errdefer t.out.deinit(gpa);
        try t.out.appendSlice(gpa, "GIF89a");
        try t.int(@intCast(w));
        try t.int(@intCast(h));
        try t.out.appendSlice(gpa, &.{ 0x70, 0, 0 });
        if (frames > 1 and loop) try t.out.appendSlice(gpa, "\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00");
        return t;
    }

    pub fn deinit(t: *Writer) void {
        t.gpa.destroy(t.palette);
        t.gpa.free(t.left);
        t.out.deinit(t.gpa);
    }

    fn int(t: *Writer, v: u16) !void {
        try t.out.appendSlice(t.gpa, &.{ @truncate(v), @truncate(v >> 8) });
    }

    /// Starts a frame that is shown for `delay` milliseconds.
    pub fn begin(t: *Writer, px: []const u8, delay: u32) doc.Error!void {
        const gpa = t.gpa;
        try choose(gpa, t.palette, px);
        const clear = blk: {
            var i: usize = 3;
            while (i < px.len) : (i += 4) if (px[i] < 128) break :blk true;
            break :blk false;
        };
        // Frames with holes go away before the next one, which would shine through otherwise.
        try t.out.appendSlice(gpa, &.{ 0x21, 0xf9, 4, @as(u8, if (clear) 2 else 1) << 2 | @intFromBool(clear) });
        try t.int(@intCast(@min(65535, (delay + 5) / 10)));
        try t.out.appendSlice(gpa, &.{ 255, 0, 0x2c, 0, 0, 0, 0 });
        try t.int(@intCast(t.w));
        try t.int(@intCast(t.h));
        try t.out.append(gpa, 0x87);
        for (0..256) |i| try t.out.appendSlice(gpa, &(if (i < t.palette.len) t.palette.colors[i] else [3]u8{ 0, 0, 0 }));
        try t.out.append(gpa, 8);
        t.y = 0;
        @memset(t.left, 0);
        t.codes.start();
        try t.codes.put(gpa, &t.out, 256);
    }

    /// Writes the next rows of the frame. Returns whether there are more.
    pub fn rows(t: *Writer, px: []const u8, n: usize) doc.Error!bool {
        const until = @min(t.h, t.y + n);
        while (t.y < until) : (t.y += 1) {
            const above = t.left[(t.y & 1) * (t.w + 2) * 3 ..][0 .. (t.w + 2) * 3];
            const below = t.left[(1 - (t.y & 1)) * (t.w + 2) * 3 ..][0 .. (t.w + 2) * 3];
            @memset(below, 0);
            for (0..t.w) |x| {
                const from = px[(t.y * t.w + x) * 4 ..][0..4];
                if (from[3] < 128) {
                    try t.codes.add(t.gpa, &t.out, 255);
                    continue;
                }
                var c = from[0..3].*;
                const spread = t.dither and !t.palette.exact;
                if (spread) for (0..3) |k| {
                    c[k] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(c[k])) + above[(x + 1) * 3 + k], 0, 255)));
                };
                const at = t.palette.closest(c);
                if (spread) for (0..3) |k| {
                    const e = @as(f32, @floatFromInt(c[k])) - @as(f32, @floatFromInt(t.palette.colors[at][k]));
                    above[(x + 2) * 3 + k] += e * 7 / 16;
                    below[x * 3 + k] += e * 3 / 16;
                    below[(x + 1) * 3 + k] += e * 5 / 16;
                    below[(x + 2) * 3 + k] += e / 16;
                };
                try t.codes.add(t.gpa, &t.out, at);
            }
        }
        if (t.y < t.h) return true;
        try t.codes.finish(t.gpa, &t.out);
        return false;
    }

    pub fn finish(t: *Writer) ![]u8 {
        try t.out.append(t.gpa, 0x3b);
        return t.out.toOwnedSlice(t.gpa);
    }
};

/// Turns numbers of 8 bits into the codes of GIF, the lowest bit first, in blocks of up to 255 bytes.
const Codes = struct {
    /// Which code a text followed by one more number has, found by hashing.
    keys: [8192]u32 = undefined,
    values: [8192]u16 = undefined,
    next: u16 = 258,
    bits: u5 = 9,
    before: ?u16 = null,
    hold: u32 = 0,
    have: u5 = 0,
    block: [255]u8 = undefined,
    len: usize = 0,

    const none = std.math.maxInt(u32);

    fn start(c: *Codes) void {
        c.reset();
        c.before = null;
        c.hold = 0;
        c.have = 0;
        c.len = 0;
    }

    fn reset(c: *Codes) void {
        @memset(&c.keys, none);
        c.next = 258;
        c.bits = 9;
    }

    fn put(c: *Codes, gpa: Allocator, out: *std.ArrayList(u8), code: u16) !void {
        c.hold |= @as(u32, code) << c.have;
        c.have += c.bits;
        while (c.have >= 8) {
            c.block[c.len] = @truncate(c.hold);
            c.len += 1;
            c.hold >>= 8;
            c.have -= 8;
            if (c.len == 255) try c.flush(gpa, out);
        }
    }

    fn flush(c: *Codes, gpa: Allocator, out: *std.ArrayList(u8)) !void {
        if (c.len == 0) return;
        try out.append(gpa, @intCast(c.len));
        try out.appendSlice(gpa, c.block[0..c.len]);
        c.len = 0;
    }

    fn add(c: *Codes, gpa: Allocator, out: *std.ArrayList(u8), v: u8) !void {
        const p = c.before orelse {
            c.before = v;
            return;
        };
        const key = @as(u32, p) << 8 | v;
        var i: usize = (key *% 0x9e3779b1) >> 19;
        while (c.keys[i] != none) : (i = (i + 1) % c.keys.len) if (c.keys[i] == key) {
            c.before = c.values[i];
            return;
        };
        try c.put(gpa, out, p);
        c.before = v;
        if (c.next == 4096) {
            try c.put(gpa, out, 256);
            c.reset();
            return;
        }
        c.keys[i] = key;
        c.values[i] = c.next;
        // Readers know this code one step later than it is made here.
        if (c.next == @as(u16, 1) << @intCast(c.bits)) c.bits += 1;
        c.next += 1;
    }

    fn finish(c: *Codes, gpa: Allocator, out: *std.ArrayList(u8)) !void {
        if (c.before) |p| try c.put(gpa, out, p);
        // The reader has added one more code by now, which can make the last one wider.
        if (c.next == @as(u16, 1) << @intCast(@min(c.bits, 12)) and c.bits < 12) c.bits += 1;
        try c.put(gpa, out, 257);
        if (c.have > 0) {
            c.block[c.len] = @truncate(c.hold);
            c.len += 1;
        }
        try c.flush(gpa, out);
        try out.append(gpa, 0);
    }
};
