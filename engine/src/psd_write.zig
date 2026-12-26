//! Writes PSD files, following Adobe's published file format specification. Works in small steps, as
//! jobs need. Adjustments keep their settings. Everything else becomes pixels: a layer's effects go into a
//! layer of their own below it.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const doc = @import("document.zig");
const style = @import("style.zig");
const Document = doc.Document;
const psd = @import("psd.zig");
const blocks = @import("psd_blocks.zig");
const color = @import("color.zig");
const Stream = @import("png.zig").Stream;
const transform = @import("transform.zig");

/// A record in the file, bottom to top. The end of a group comes before its contents.
const Item = struct {
    kind: enum { pixels, effects, adjustment, folder, end },
    node: usize = 0,
    /// Pixels and mask, in document coordinates.
    area: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    mask: ?Rect = null,
    /// Which plane of effects.
    plane: u8 = 0,
    /// Lengths of the channel data: alpha, red, green, blue, mask.
    sizes: [5]u32 = @splat(2),
};

const rows_per_step = 32;

pub const Writer = struct {
    gpa: Allocator,
    d: *const Document,
    /// The flattened document, straight RGBA, in one of these. The second one is for files with 16 bits.
    px: []const u8,
    fine: []const u16,
    items: std.ArrayList(Item) = .empty,
    /// Channel data of all layers.
    data: std.ArrayList(u8) = .empty,
    out: std.ArrayList(u8) = .empty,
    row: []u16,
    /// Compresses the current channel in files with 16 bits.
    stream: ?*Stream = null,
    /// Position in the work: item, channel and row. After the last item comes the flattened image.
    item: usize = 0,
    channel: usize = 0,
    y: usize = 0,
    /// Where the current channel's row lengths are, and where its data started.
    table: usize = 0,
    start: usize = 0,
    solid: bool = true,

    pub fn init(gpa: Allocator, d: *const Document, px: []const u8, fine: []const u16) doc.Error!Writer {
        var w: Writer = .{ .gpa = gpa, .d = d, .px = px, .fine = fine, .row = try gpa.alloc(u16, doc.max_side * 6) };
        errdefer w.deinit();
        try w.list(0);
        if (w.items.items.len > std.math.maxInt(i16)) return error.TooLarge;
        var i: usize = 3;
        while (i < px.len and w.solid) : (i += 4) w.solid = px[i] == 255;
        i = 3;
        while (i < fine.len and w.solid) : (i += 4) w.solid = fine[i] == 65535;
        return w;
    }

    pub fn deinit(w: *Writer) void {
        if (w.stream) |s| s.destroy();
        w.items.deinit(w.gpa);
        w.data.deinit(w.gpa);
        w.out.deinit(w.gpa);
        w.gpa.free(w.row);
    }

    fn deep(w: *const Writer) bool {
        return w.fine.len > 0;
    }

    /// Turns values into the bytes of the file, which need the same place.
    fn bytes(w: *const Writer, row: []u16) []u8 {
        const out = std.mem.sliceAsBytes(row);
        if (w.deep()) {
            for (row) |*v| v.* = std.mem.nativeToBig(u16, v.*);
            return out;
        }
        for (0..row.len) |i| out[i] = tile.narrow(row[i]);
        return out[0..row.len];
    }

    pub fn progress(w: *const Writer) f64 {
        return @as(f64, @floatFromInt(w.item)) / @as(f64, @floatFromInt(w.items.items.len + 1));
    }

    fn list(w: *Writer, parent: u32) doc.Error!void {
        for (w.d.nodes.items, 0..) |*n, i| {
            if (n.parent != parent) continue;
            const mask: ?Rect = if (n.mask) |*m| blk: {
                // Outside its area a mask can only be 0 or 255.
                if (m.fill != 0 and m.fill != 255) break :blk w.d.canvas();
                break :blk w.fit(transform.content(m), n);
            } else null;
            // A group with effects is written as one layer.
            switch (if (n.flat != null) .pixel else n.kind) {
                // Color tables have no settings that could be written.
                .adjustment => if (n.adjustment.? != .lookup) try w.items.append(w.gpa, .{ .kind = .adjustment, .node = i, .mask = mask }),
                .group => {
                    try w.items.append(w.gpa, .{ .kind = .end });
                    try w.list(n.id);
                    try w.items.append(w.gpa, .{ .kind = .folder, .node = i, .mask = mask });
                },
                .pixel => {
                    if (n.drawn) |*s| for (&s.behind, 0..) |*p, j| if (transform.content(p)) |c|
                        try w.items.append(w.gpa, .{ .kind = .effects, .node = i, .area = w.fit(c, n), .mask = mask, .plane = @intCast(j) });
                    try w.items.append(w.gpa, .{ .kind = .pixels, .node = i, .area = w.fit(transform.content(n.shown()), n), .mask = mask });
                },
            }
        }
    }

    /// An area of a layer in document coordinates, limited to the canvas when it is too large.
    fn fit(w: *const Writer, area: ?Rect, n: *const doc.Node) Rect {
        var r = area orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        r.x += n.x;
        r.y += n.y;
        doc.checkSize(r.w, r.h) catch return r.intersect(w.d.canvas());
        return r;
    }

    fn put(w: *Writer, comptime T: type, v: T) !void {
        try w.out.appendSlice(w.gpa, &std.mem.toBytes(std.mem.nativeToBig(T, v)));
    }

    fn patch(list_: *std.ArrayList(u8), at: usize) !void {
        const n = std.math.cast(u32, list_.items.len - at - 4) orelse return error.TooLarge;
        std.mem.writeInt(u32, list_.items[at..][0..4], n, .big);
    }

    /// Returns whether there is more to do. Then `out` holds the file.
    pub fn step(w: *Writer) doc.Error!bool {
        if (w.item == w.items.items.len) return w.flat();
        const it = &w.items.items[w.item];
        // Alpha, red, green, blue, and the mask.
        const r = if (w.channel == 4) it.mask orelse {
            w.next();
            return true;
        } else it.area;
        const high: usize = @intCast(@max(0, r.h));
        if (w.y == 0) {
            w.start = w.data.items.len;
            try w.data.appendSlice(w.gpa, if (r.empty()) "\x00\x00" else if (w.deep()) "\x00\x03" else "\x00\x01");
            w.table = w.data.items.len;
            if (!r.empty()) if (w.deep()) {
                w.stream = try .create(w.gpa);
            } else try w.data.appendNTimes(w.gpa, 0, high * 2);
        }
        if (!r.empty()) {
            const n = &w.d.nodes.items[it.node];
            const wide: usize = @intCast(r.w);
            const plane = switch (it.kind) {
                .effects => &n.drawn.?.behind[it.plane],
                else => n.face(),
            };
            const end = @min(high, w.y + rows_per_step);
            while (w.y < end) : (w.y += 1) {
                const line: Rect = .{ .x = r.x - n.x, .y = r.y - n.y + @as(i32, @intCast(w.y)), .w = r.w, .h = 1 };
                const row = w.row[doc.max_side * 4 ..][0..wide];
                if (w.channel == 4) n.mask.?.readWide(line, row) else {
                    plane.readWide(line, w.row[0 .. wide * 4]);
                    const c = if (w.channel == 0) 3 else w.channel - 1;
                    for (row, 0..) |*o, x| o.* = w.row[x * 4 + c];
                    if (it.kind == .effects and w.channel == 0) try w.behind(n, line, row);
                }
                if (w.stream) |s| {
                    // Differences between neighbors are easier to compress.
                    var x = wide;
                    while (x > 1) {
                        x -= 1;
                        row[x] -%= row[x - 1];
                    }
                    try s.write(w.bytes(row));
                } else try pack(w.gpa, &w.data, w.table + w.y * 2, w.bytes(row));
            }
            if (w.y < high) return true;
            if (w.stream) |s| {
                try w.data.appendSlice(w.gpa, try s.finish());
                s.destroy();
                w.stream = null;
            }
        }
        it.sizes[w.channel] = std.math.cast(u32, w.data.items.len - w.start) orelse return error.TooLarge;
        w.next();
        return true;
    }

    /// Leaves out what the layer's own pixels hide. In the file, effects are a layer that knows nothing of them.
    fn behind(w: *Writer, n: *const doc.Node, line: Rect, alpha: []u16) !void {
        n.shown().readWide(line, w.row[0 .. alpha.len * 4]);
        const front = try w.gpa.alloc(u16, alpha.len * 4);
        defer w.gpa.free(front);
        n.face().readWide(line, front);
        const mask = if (n.mask_enabled) (if (n.mask) |*m| m else null) else null;
        const cover = try w.gpa.alloc(u16, alpha.len);
        defer w.gpa.free(cover);
        if (mask) |m| m.readWide(line, cover) else @memset(cover, 65535);
        const left = n.faceFill() * n.opacity;
        for (alpha, cover, 0..) |*o, m, x| {
            const part = style.behindShare(color.unit(u16, w.row[x * 4 + 3]), color.unit(u16, front[x * 4 + 3]) * left * color.unit(u16, m));
            o.* = @intFromFloat(@round(@as(f32, @floatFromInt(o.*)) * part));
        }
    }

    fn next(w: *Writer) void {
        w.y = 0;
        w.channel += 1;
        if (w.channel < 5) return;
        w.channel = 0;
        w.item += 1;
    }

    fn flat(w: *Writer) doc.Error!bool {
        const wide: usize = @intCast(w.d.w);
        const high: usize = @intCast(w.d.h);
        const channels: usize = if (w.solid) 3 else 4;
        if (w.channel == 0 and w.y == 0) {
            try w.head(channels);
            try w.put(u16, 1);
            w.table = w.out.items.len;
            try w.out.appendNTimes(w.gpa, 0, high * channels * 2);
        }
        const end = @min(high, w.y + rows_per_step);
        while (w.y < end) : (w.y += 1) {
            const row = w.row[0..wide];
            // Colors are stored as if they lay on white.
            if (w.deep()) flatRow(u16, w.channel, w.fine[w.y * wide * 4 ..][0 .. wide * 4], row) else flatRow(u8, w.channel, w.px[w.y * wide * 4 ..][0 .. wide * 4], row);
            try pack(w.gpa, &w.out, w.table + (w.channel * high + w.y) * 2, w.bytes(row));
        }
        if (w.y < high) return true;
        w.y = 0;
        w.channel += 1;
        return w.channel < channels;
    }

    fn flatRow(comptime T: type, c: usize, from: []const T, out: []u16) void {
        const most: u64 = std.math.maxInt(T);
        for (out, 0..) |*o, x| {
            const a = from[x * 4 + 3];
            const v: T = if (c == 3) a else @intCast((@as(u64, from[x * 4 + c]) * a + most * (most - a) + most / 2) / most);
            o.* = if (T == u8) tile.widen(v) else v;
        }
    }

    /// Everything before the flattened image.
    fn head(w: *Writer, channels: usize) doc.Error!void {
        const out = &w.out;
        try out.appendSlice(w.gpa, "8BPS\x00\x01" ++ "\x00" ** 6);
        try w.put(u16, @intCast(channels));
        try w.put(u32, @intCast(w.d.h));
        try w.put(u32, @intCast(w.d.w));
        try w.put(u16, if (w.deep()) 16 else 8);
        try w.put(u16, 3);
        try w.put(u32, 0); // color table
        const notes = out.items.len;
        try w.put(u32, 0);
        const guides = w.d.guides.items;
        if (guides.len > 0) {
            try out.appendSlice(w.gpa, "8BIM");
            try w.put(u16, psd.notes_guides);
            try w.put(u16, 0); // no name
            const size = out.items.len;
            try w.put(u32, 0);
            try w.put(u32, 1);
            for (0..2) |_| try w.put(u32, 18 * psd.guide_unit); // the grid
            try w.put(u32, @intCast(guides.len));
            for (guides) |g| {
                try w.put(i32, g.at * psd.guide_unit);
                try out.append(w.gpa, if (g.axis == .x) 0 else 1);
            }
            try patch(out, size);
            if (out.items.len % 2 == 1) try out.append(w.gpa, 0);
        }
        try out.appendSlice(w.gpa, "8BIM");
        try w.put(u16, psd.notes_profile);
        try w.put(u16, 0);
        try w.put(u32, color.plain_profile.len);
        try out.appendSlice(w.gpa, &color.plain_profile);
        try patch(out, notes);
        const section = out.items.len;
        try w.put(u32, 0);
        if (w.deep()) {
            // There, the layers have a block of their own, behind the settings of masks.
            for (0..2) |_| try w.put(u32, 0);
            if (!w.solid) {
                try out.appendSlice(w.gpa, "8BIMMt16");
                try w.put(u32, 0);
            }
            try out.appendSlice(w.gpa, "8BIMLr16");
        }
        const info = out.items.len;
        try w.put(u32, 0);
        const count: i16 = @intCast(w.items.items.len);
        // A negative number says that the fourth channel of the flattened image is its transparency.
        try w.put(i16, if (w.solid) count else -count);
        for (w.items.items) |*it| try w.record(it);
        try out.appendSlice(w.gpa, w.data.items);
        w.data.clearAndFree(w.gpa);
        while ((out.items.len - info) % 4 != 0) try out.append(w.gpa, 0);
        try patch(out, info);
        if (!w.deep()) try w.put(u32, 0); // global mask
        try patch(out, section);
    }

    fn record(w: *Writer, it: *const Item) doc.Error!void {
        const out = &w.out;
        const n: ?*const doc.Node = if (it.kind == .end) null else &w.d.nodes.items[it.node];
        for ([4]i32{ it.area.y, it.area.x, it.area.y + it.area.h, it.area.x + it.area.w }) |v| try w.put(i32, v);
        try w.put(u16, if (it.mask != null) 5 else 4);
        for ([5]i16{ -1, 0, 1, 2, -2 }, it.sizes, 0..) |id, size, i| {
            if (i == 4 and it.mask == null) continue;
            try w.put(i16, id);
            try w.put(u32, size);
        }
        try out.appendSlice(w.gpa, "8BIM");
        const key: []const u8 = if (n == null) "norm" else if (it.kind == .effects) psd.modeKey(n.?.style.?.modes()[it.plane].?) else if (n.?.through) "pass" else psd.modeKey(n.?.mode);
        try out.appendSlice(w.gpa, key);
        const opacity: u8 = if (n) |v| @intFromFloat(@round(v.opacity * 255)) else 255;
        const hidden = if (n) |v| !v.visible else false;
        const clipped = it.kind != .end and w.d.base(it.node) != null;
        try out.appendSlice(w.gpa, &.{ opacity, @intFromBool(clipped), if (hidden) 2 else 0, 0 });
        const extra = out.items.len;
        try w.put(u32, 0);
        if (it.mask) |m| {
            try w.put(u32, 20);
            for ([4]i32{ m.y, m.x, m.y + m.h, m.x + m.w }) |v| try w.put(i32, v);
            try out.appendSlice(w.gpa, &.{ if (n.?.mask.?.fill >= 128) 255 else 0, if (n.?.mask_enabled) 0 else 2, 0, 0 });
        } else try w.put(u32, 0);
        try w.put(u32, 0); // blending ranges
        var buf: [300]u8 = undefined;
        const name = switch (it.kind) {
            .end => "</Layer group>",
            .effects => std.fmt.bufPrint(&buf, "{s} effects", .{n.?.name}) catch "Effects",
            else => n.?.name,
        };
        // The short name is only for old programs, which expect one byte per character.
        var short: [31]u8 = undefined;
        const len: usize = @min(name.len, short.len);
        for (short[0..len], name[0..len]) |*o, c| o.* = if (c < 128) c else '?';
        try out.append(w.gpa, @intCast(len));
        try out.appendSlice(w.gpa, short[0..len]);
        try out.appendNTimes(w.gpa, 0, (4 - (len + 1) % 4) % 4);

        try out.appendSlice(w.gpa, "8BIMluni");
        const block = out.items.len;
        try w.put(u32, 0);
        var units: [300]u16 = undefined;
        const chars = std.unicode.utf8ToUtf16Le(&units, name) catch return error.BadFile;
        try w.put(u32, @intCast(chars));
        for (units[0..chars]) |u| try w.put(u16, std.mem.littleToNative(u16, u));
        if (chars % 2 == 1) try w.put(u16, 0);
        try patch(out, block);
        if (it.kind == .pixels and n.?.faceFill() != 1) {
            try out.appendSlice(w.gpa, "8BIMiOpa");
            try w.put(u32, 4);
            try out.appendSlice(w.gpa, &.{ @intFromFloat(@round(n.?.fill * 255)), 0, 0, 0 });
        }
        if (it.kind == .adjustment) {
            try out.appendSlice(w.gpa, "8BIMnone");
            const size = out.items.len;
            try w.put(u32, 0);
            const made = (try blocks.writeAdjustment(w.gpa, out, n.?.adjustment.?)).?;
            out.items[size - 4 ..][0..4].* = made.key.*;
            while ((out.items.len - size) % 4 != 0) try out.append(w.gpa, 0);
            try patch(out, size);
        }
        if (it.kind == .folder or it.kind == .end) {
            try out.appendSlice(w.gpa, "8BIMlsct");
            try w.put(u32, 12);
            try w.put(u32, if (it.kind == .folder) 1 else 3);
            try out.appendSlice(w.gpa, "8BIM");
            try out.appendSlice(w.gpa, key);
        }
        try patch(out, extra);
    }
};

/// Appends one row in the PackBits encoding, and stores its length at `size`.
fn pack(gpa: Allocator, out: *std.ArrayList(u8), size: usize, row: []const u8) !void {
    const start = out.items.len;
    var i: usize = 0;
    while (i < row.len) {
        var n: usize = 1;
        while (i + n < row.len and n < 128 and row[i + n] == row[i]) n += 1;
        if (n >= 3 or (n == 2 and i + 2 == row.len)) {
            try out.appendSlice(gpa, &.{ @intCast(257 - n), row[i] });
            i += n;
            continue;
        }
        const from = i;
        while (i < row.len and i - from < 128) : (i += 1) {
            if (i + 2 < row.len and row[i] == row[i + 1] and row[i] == row[i + 2]) break;
        }
        try out.append(gpa, @intCast(i - from - 1));
        try out.appendSlice(gpa, row[from..i]);
    }
    std.mem.writeInt(u16, out.items[size..][0..2], @intCast(out.items.len - start), .big);
}
