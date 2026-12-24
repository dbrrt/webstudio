const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const tile = @import("tile.zig");
const bl = @import("blend.zig");
const adj = @import("adjust.zig");
const commands = @import("commands.zig");
const composite = @import("composite.zig");
const doc = @import("document.zig");
const format = @import("format.zig");
const probe = @import("probe.zig");
const psd = @import("psd.zig");
const transform = @import("transform.zig");
const Session = @import("session.zig").Session;

test {
    _ = @import("abi.zig");
}

fn run(s: *Session, comptime name: []const u8, params: anytype) !void {
    const text = try std.json.Stringify.valueAlloc(gpa, .{ .name = name, .params = params }, .{});
    defer gpa.free(text);
    try commands.run(s, text);
}

fn new(w: i32, h: i32, color: ?[3]u8) !Session {
    var s: Session = .{ .gpa = gpa };
    errdefer s.deinit();
    try run(&s, "document.create", .{ .width = w, .height = h, .background = color });
    return s;
}

fn cur(s: *Session) *doc.Document {
    return s.docs.items[s.active].current();
}

fn pixel(s: *Session, x: i32, y: i32) ![4]u8 {
    var out: [4]u8 = undefined;
    try composite.render(gpa, cur(s), .{ .x = x, .y = y, .w = 1, .h = 1 }, &out);
    return out;
}

fn image(s: *Session) ![]u8 {
    const d = cur(s);
    const out = try gpa.alloc(u8, @intCast(d.w * d.h * 4));
    errdefer gpa.free(out);
    try composite.render(gpa, d, d.canvas(), out);
    return out;
}

test "planes share tiles until they are written" {
    var a: tile.Plane = .{ .bpp = 4 };
    defer a.deinit(gpa);
    try a.write(gpa, .{ .x = -1, .y = 0, .w = 2, .h = 1 }, &.{ 1, 2, 3, 4, 5, 6, 7, 8 });
    try t.expectEqual(2, a.tiles.count());
    var b = try a.clone(gpa);
    defer b.deinit(gpa);
    try b.write(gpa, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, &.{ 9, 9, 9, 9 });
    try t.expectEqual([4]u8{ 5, 6, 7, 8 }, a.rgba(0, 0));
    try t.expectEqual([4]u8{ 9, 9, 9, 9 }, b.rgba(0, 0));
    try t.expectEqual(a.tiles.get(.{ .x = -1, .y = 0 }), b.tiles.get(.{ .x = -1, .y = 0 }));
}

test "coarse tiles average color by its alpha" {
    var p: tile.Plane = .{ .bpp = 4 };
    defer p.deinit(gpa);
    try p.write(gpa, .{ .x = -512, .y = 256, .w = 2, .h = 1 }, &.{ 200, 100, 0, 255, 0, 0, 255, 0 });
    var out: [tile.size * tile.size * 4]u8 = undefined;
    p.coarse(.{ .x = -1, .y = 0 }, 1, &out);
    try t.expectEqual([4]u8{ 50, 25, 0, 64 }, out[128 * tile.size * 4 ..][0..4].*);
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, out[0..4].*);
    var m: tile.Plane = .{ .bpp = 1, .fill = 255 };
    defer m.deinit(gpa);
    const zeros: [16 * 16]u8 = @splat(0);
    try m.write(gpa, .{ .x = 256 * 15, .y = 0, .w = 16, .h = 16 }, &zeros);
    m.coarse(.{ .x = 0, .y = 0 }, 4, out[0 .. tile.size * tile.size]);
    try t.expectEqual(0, out[240]);
    try t.expectEqual(255, out[241]);
    try t.expectEqual(255, out[0]);
}

test "blend modes" {
    const cases = .{
        .{ bl.Mode.normal, 0.8 },      .{ bl.Mode.multiply, 0.2 },      .{ bl.Mode.screen, 0.85 },
        .{ bl.Mode.overlay, 0.4 },     .{ bl.Mode.darken, 0.25 },       .{ bl.Mode.lighten, 0.8 },
        .{ bl.Mode.color_dodge, 1.0 }, .{ bl.Mode.color_burn, 0.0625 }, .{ bl.Mode.hard_light, 0.7 },
        .{ bl.Mode.soft_light, 0.4 },  .{ bl.Mode.difference, 0.55 },   .{ bl.Mode.exclusion, 0.65 },
    };
    inline for (cases) |c| {
        const r = bl.blend(c[0], @splat(0.25), @splat(0.8));
        try t.expectApproxEqAbs(@as(f32, c[1]), r[0], 1e-5);
    }
    const b: bl.Rgb = .{ 0.2, 0.5, 0.7 };
    const s: bl.Rgb = .{ 0.9, 0.3, 0.1 };
    for ([_]bl.Mode{ .hue, .saturation, .color }) |m| try t.expectApproxEqAbs(bl.lum(b), bl.lum(bl.blend(m, b, s)), 1e-4);
    try t.expectApproxEqAbs(bl.lum(s), bl.lum(bl.blend(.luminosity, b, s)), 1e-4);
}

test "opacity, visibility and groups" {
    var s = try new(4, 4, .{ 0, 0, 0 });
    defer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 255, 255, 255 } });
    try run(&s, "layer.set", .{ .id = 2, .opacity = 0.5 });
    try t.expectEqual([4]u8{ 128, 128, 128, 255 }, try pixel(&s, 1, 1));
    try run(&s, "layer.group", .{ .id = 2 });
    try run(&s, "layer.set", .{ .id = 3, .opacity = 0.5 });
    try t.expectEqual([4]u8{ 64, 64, 64, 255 }, try pixel(&s, 1, 1));
    try run(&s, "layer.set", .{ .id = 3, .visible = false });
    try t.expectEqual([4]u8{ 0, 0, 0, 255 }, try pixel(&s, 1, 1));
}

test "tree edits" {
    var s = try new(4, 4, null);
    defer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "layer.group", .{ .id = 2 });
    try t.expectError(error.InvalidParams, run(&s, "layer.arrange", .{ .id = 3, .parent = 3 }));
    try run(&s, "layer.duplicate", .{ .id = 3 });
    try t.expectEqual(5, cur(&s).nodes.items.len);
    try cur(&s).validate();
    try run(&s, "layer.delete", .{ .id = 3 });
    try t.expectEqual(3, cur(&s).nodes.items.len);
    try cur(&s).validate();
    try run(&s, "layer.arrange", .{ .id = 1, .above = cur(&s).active });
    try t.expectEqual(1, cur(&s).nodes.items[2].id);
    for ([_]u32{ 1, 4 }) |id| run(&s, "layer.delete", .{ .id = id }) catch {};
    try cur(&s).validate();
}

test "undo and redo restore exact states" {
    var s = try new(300, 280, .{ 200, 100, 50 });
    defer s.deinit();
    var images: [7][]u8 = undefined;
    var n: usize = 0;
    defer for (images[0..n]) |i| gpa.free(i);
    images[n] = try image(&s);
    n += 1;
    const steps = .{
        .{ "layer.add", .{} },
        .{ "paint.stroke", .{ .brush = .{ .layer = 2, .size = 30, .opacity = 0.6 }, .points = .{ .{ 10, 10, 1 }, .{ 280, 260, 1 } } } },
        .{ "layer.set", .{ .id = 2, .mode = "difference" } },
        .{ "layer.transform", .{ .id = 2, .rotate = 30 } },
        .{ "select.ellipse", .{ .x = 50, .y = 50, .width = 100, .height = 80 } },
        .{ "layer.clear", .{ .id = 1 } },
    };
    inline for (steps) |c| {
        try run(&s, c[0], c[1]);
        images[n] = try image(&s);
        n += 1;
    }
    var i: usize = n - 1;
    while (i > 0) {
        i -= 1;
        try s.undo();
        const now = try image(&s);
        defer gpa.free(now);
        try t.expectEqualSlices(u8, images[i], now);
    }
    try t.expectError(error.NothingToUndo, s.undo());
    while (i < n - 1) {
        i += 1;
        try s.redo();
        const now = try image(&s);
        defer gpa.free(now);
        try t.expectEqualSlices(u8, images[i], now);
    }
}

test "history keeps 100 steps and coalesces" {
    var s = try new(2, 2, null);
    defer s.deinit();
    for (0..120) |_| try run(&s, "layer.move", .{ .id = 1, .dx = 1, .dy = 0 });
    try t.expectEqual(101, s.docs.items[0].entries.items.len);
    for (0..5) |_| try commands.run(&s, "{\"name\":\"layer.move\",\"params\":{\"id\":1,\"dx\":1,\"dy\":0},\"coalesce\":\"drag\"}");
    try t.expectEqual(125, cur(&s).nodes.items[0].x);
    try s.undo();
    try t.expectEqual(120, cur(&s).nodes.items[0].x);
}

test "a stroke has no gaps, respects opacity and replays exactly" {
    var s = try new(400, 60, null);
    defer s.deinit();
    const points = [_][3]f32{ .{ 20, 30, 1 }, .{ 380, 30, 1 }, .{ 20, 30, 1 } };
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .size = 12, .hardness = 1, .opacity = 0.5, .color = .{ 255, 0, 0 } }, .points = points });
    var x: i32 = 20;
    while (x < 380) : (x += 1) try t.expectEqual([4]u8{ 255, 0, 0, 128 }, try pixel(&s, x, 30));
    const a = try image(&s);
    defer gpa.free(a);
    try s.undo();
    try s.beginStroke(.{ .layer = 1, .size = 12, .hardness = 1, .opacity = 0.5, .color = .{ 255, 0, 0 } });
    for (points) |p| try s.strokePoint(p[0], p[1], p[2]);
    try s.endStroke();
    const b = try image(&s);
    defer gpa.free(b);
    try t.expectEqualSlices(u8, a, b);
}

test "locked and hidden layers refuse paint" {
    var s = try new(8, 8, null);
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 1, .locked = true });
    try t.expectError(error.LayerLocked, run(&s, "paint.fill", .{ .layer = 1 }));
    try run(&s, "layer.set", .{ .id = 1, .locked = false, .visible = false });
    try t.expectError(error.LayerHidden, run(&s, "paint.fill", .{ .layer = 1 }));
    try run(&s, "layer.set", .{ .id = 1, .visible = true });
    try run(&s, "layer.group", .{ .id = 1 });
    try t.expectError(error.NotPaintable, run(&s, "paint.fill", .{ .layer = 2 }));
}

test "selections limit painting and become reversible masks" {
    var s = try new(20, 20, .{ 0, 0, 255 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 10, .height = 20 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 0, 0 } });
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, 9, 5));
    try t.expectEqual([4]u8{ 0, 0, 255, 255 }, try pixel(&s, 10, 5));
    try run(&s, "select.rectangle", .{ .x = 5, .y = 0, .width = 5, .height = 20, .combine = "subtract" });
    try run(&s, "select.invert", .{});
    try run(&s, "mask.add", .{ .id = 1 });
    try t.expectEqual(0, (try pixel(&s, 2, 5))[3]);
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, 7, 5));
    try run(&s, "layer.set", .{ .id = 1, .mask_enabled = false });
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, 2, 5));
    try run(&s, "select.similar", .{ .x = 15, .y = 5 });
    try t.expectEqual(0, cur(&s).selection.?.byte(3, 3));
    try t.expectEqual(255, cur(&s).selection.?.byte(12, 19));
    try run(&s, "select.feather", .{ .radius = 2 });
    const edge = cur(&s).selection.?.byte(10, 10);
    try t.expect(edge > 60 and edge < 200);
}

test "adjustments" {
    const identity = (adj.Adjustment{ .levels = .{} }).table();
    for (identity, 0..) |v, i| try t.expectEqual(i, v);
    const l = (adj.Adjustment{ .levels = .{ .in_black = 50, .in_white = 200 } }).table();
    try t.expectEqual(0, l[50]);
    try t.expectEqual(128, l[125]);
    try t.expectEqual(255, l[200]);
    var c: adj.Curves = .{ .len = 3 };
    c.points[0..3].* = .{ .{ .x = 0, .y = 0 }, .{ .x = 128, .y = 200 }, .{ .x = 255, .y = 255 } };
    const k = (adj.Adjustment{ .curves = c }).table();
    try t.expectEqual(200, k[128]);
    for (1..256) |i| try t.expect(k[i] >= k[i - 1]);
    const h: adj.Adjustment = .{ .hue_saturation = .{ .hue = 120 } };
    const g = h.apply(&identity, .{ 1, 0, 0 });
    try t.expectApproxEqAbs(1, g[1], 1e-5);
    try t.expectApproxEqAbs(0, g[0], 1e-5);

    var s = try new(4, 4, .{ 100, 100, 100 });
    defer s.deinit();
    const before = cur(&s).nodes.items[0].pixels.at(0, 0).?.ptr;
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .in_white = 200 } } });
    try t.expectEqual([4]u8{ 128, 128, 128, 255 }, try pixel(&s, 0, 0));
    try t.expectEqual(before, cur(&s).nodes.items[0].pixels.at(0, 0).?.ptr);
    try run(&s, "layer.delete", .{ .id = 2 });
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 0, 0));
}

test "flips and quarter turns are exact" {
    var s = try new(5, 3, null);
    defer s.deinit();
    const src = try gpa.alloc(u8, 5 * 3 * 4);
    defer gpa.free(src);
    for (src, 0..) |*v, i| v.* = if (i % 4 == 3) 255 else @intCast(i * 4);
    try cur(&s).nodes.items[0].pixels.write(gpa, cur(&s).canvas(), src);
    try run(&s, "layer.transform", .{ .id = 1, .scale_x = -1 });
    try t.expectEqual(src[16..20].*, try pixel(&s, 0, 0));
    try run(&s, "layer.transform", .{ .id = 1, .scale_x = -1 });
    const back = try image(&s);
    defer gpa.free(back);
    try t.expectEqualSlices(u8, src, back);
    try run(&s, "document.resize_image", .{ .width = 10, .height = 6 });
    try t.expectEqual(255, (try pixel(&s, 0, 0))[3]);
    try t.expectEqual(255, (try pixel(&s, 9, 5))[3]);
}

test "crop keeps the pixels outside" {
    var s = try new(20, 20, .{ 1, 2, 3 });
    defer s.deinit();
    try run(&s, "document.crop", .{ .x = 5, .y = 5, .width = 4, .height = 4 });
    try run(&s, "document.crop", .{ .x = -5, .y = -5, .width = 20, .height = 20 });
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, try pixel(&s, 19, 0));
}

fn rich() !Session {
    var s = try new(300, 270, .{ 90, 120, 30 });
    errdefer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 2, .size = 40, .hardness = 0.2, .color = .{ 250, 10, 90 } }, .points = .{ .{ 10, 10, 1 }, .{ 290, 250, 1 } } });
    try run(&s, "layer.set", .{ .id = 2, .mode = "soft_light", .opacity = 0.7, .name = "Größe 山" });
    try run(&s, "layer.group", .{ .id = 2 });
    try run(&s, "select.ellipse", .{ .x = 20, .y = 30, .width = 200, .height = 200 });
    try run(&s, "mask.add", .{ .id = 3 });
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .curves = .{ .points = .{ .{ .x = 0, .y = 20 }, .{ .x = 100, .y = 150 }, .{ .x = 255, .y = 240 } } } } });
    return s;
}

test "native files round trip" {
    var s = try rich();
    defer s.deinit();
    const a = try image(&s);
    defer gpa.free(a);
    for ([_]format.Encoding{ .compressed, .raw }) |encoding| {
        const file = try format.save(gpa, cur(&s), encoding);
        defer gpa.free(file);
        const d = try format.load(gpa, file);
        try s.addDocument(d, "copy");
        const x = s.docs.items[0].current();
        const y = cur(&s);
        try t.expectEqual(x.nodes.items.len, y.nodes.items.len);
        try t.expect(x.selection.?.eql(&y.selection.?, x.canvas()));
        for (x.nodes.items, y.nodes.items) |*n, *m| {
            try t.expectEqualStrings(n.name, m.name);
            try t.expectEqual(n.id, m.id);
            try t.expectEqual(n.parent, m.parent);
            try t.expectEqual(n.mode, m.mode);
            try t.expectEqual(n.opacity, m.opacity);
            try t.expectEqual(n.adjustment, m.adjustment);
            try t.expect(n.pixels.eql(&m.pixels, x.canvas()));
        }
        const b = try image(&s);
        defer gpa.free(b);
        try t.expectEqualSlices(u8, a, b);
        s.active = 0;
    }
}

test "damaged native files are refused" {
    var s = try rich();
    defer s.deinit();
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    var i: usize = 0;
    while (i < file.len) : (i += file.len / 60 + 1) try t.expectError(error.BadFile, format.load(gpa, file[0..i]));
    var rng = std.Random.DefaultPrng.init(7);
    for (0..200) |_| {
        const at = rng.random().uintLessThan(usize, file.len);
        const old = file[at];
        file[at] ^= rng.random().intRangeAtMost(u8, 1, 255);
        defer file[at] = old;
        if (format.load(gpa, file)) |loaded| {
            var d = loaded;
            d.deinit(gpa);
        } else |e| try t.expect(e == error.BadFile or e == error.OutOfMemory);
    }
}

test "running out of memory changes nothing" {
    var fail_at: usize = 0;
    while (true) : (fail_at += 1) {
        var failing = t.FailingAllocator.init(gpa, .{});
        var s: Session = .{ .gpa = failing.allocator() };
        defer s.deinit();
        try run(&s, "document.create", .{ .width = 30, .height = 30, .background = .{ 5, 6, 7 } });
        try run(&s, "layer.add", .{});
        failing.fail_index = failing.alloc_index + fail_at;
        const r = commands.run(&s,
            \\{"name":"paint.stroke","params":{"brush":{"layer":2},"points":[[1,1,1],[20,20,1]]}}
        );
        failing.fail_index = std.math.maxInt(usize);
        if (r) |_| break else |e| try t.expectEqual(error.OutOfMemory, e);
        try t.expectEqual([4]u8{ 5, 6, 7, 255 }, try pixel(&s, 10, 10));
    }
    try t.expect(fail_at > 5);
}

const Psd = struct {
    out: std.ArrayList(u8) = .empty,

    fn int(p: *Psd, comptime T: type, v: T) !void {
        var b: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &b, v, .big);
        try p.out.appendSlice(gpa, &b);
    }
    fn text(p: *Psd, s: []const u8) !void {
        try p.out.appendSlice(gpa, s);
    }
    fn begin(p: *Psd) !usize {
        try p.int(u32, 0);
        return p.out.items.len;
    }
    fn end(p: *Psd, at: usize) void {
        std.mem.writeInt(u32, p.out.items[at - 4 ..][0..4], @intCast(p.out.items.len - at), .big);
    }
    fn layer(p: *Psd, r: [4]i32, channels: []const [2]i32, key: []const u8, opacity: u8, mask: ?[4]i32, section: ?u32, extra: ?[]const u8) !void {
        for (r) |v| try p.int(i32, v);
        try p.int(u16, @intCast(channels.len));
        for (channels) |c| {
            try p.int(i16, @intCast(c[0]));
            try p.int(u32, @intCast(c[1]));
        }
        try p.text("8BIM");
        try p.text(key);
        try p.text(&.{ opacity, 0, 0, 0 });
        const e = try p.begin();
        const m = try p.begin();
        if (mask) |q| {
            for (q) |v| try p.int(i32, v);
            try p.text(&.{ 0, 0, 0, 0 });
        }
        p.end(m);
        try p.int(u32, 0);
        try p.text("\x03abc");
        if (section) |v| {
            try p.text("8BIMlsct");
            try p.int(u32, 4);
            try p.int(u32, v);
        }
        if (extra) |k| {
            try p.text("8BIM");
            try p.text(k);
            try p.int(u32, 0);
        }
        p.end(e);
    }
};

/// A 4 × 2 file: a group holding one masked 2 × 2 layer with run-length and raw channels.
fn samplePsd() !Psd {
    var p: Psd = .{};
    errdefer p.out.deinit(gpa);
    try p.text("8BPS\x00\x01\x00\x00\x00\x00\x00\x00");
    try p.int(u16, 3);
    try p.int(u32, 2);
    try p.int(u32, 4);
    try p.int(u16, 8);
    try p.int(u16, 3);
    try p.int(u32, 0);
    try p.int(u32, 0);
    const all = try p.begin();
    const info = try p.begin();
    try p.int(i16, 3);
    try p.layer(.{ 0, 0, 0, 0 }, &.{}, "norm", 255, null, 3, null);
    try p.layer(.{ 0, 1, 2, 3 }, &.{ .{ 0, 10 }, .{ 1, 6 }, .{ 2, 6 }, .{ -1, 6 }, .{ -2, 4 } }, "mul ", 128, .{ 0, 1, 2, 2 }, null, "TySh");
    try p.layer(.{ 0, 0, 0, 0 }, &.{}, "pass", 255, null, 1, null);
    try p.text("\x00\x01\x00\x02\x00\x02\xff\x0a\xff\x14"); // red: rows of 10 and 20
    try p.text("\x00\x00\x01\x02\x03\x04");
    try p.text("\x00\x00\x05\x06\x07\x08");
    try p.text("\x00\x00\xff\xff\xff\x00");
    try p.text("\x00\x00\xff\x40");
    p.end(info);
    p.end(all);
    return p;
}

test "layered PSD files open" {
    var p = try samplePsd();
    defer p.out.deinit(gpa);
    var w: psd.Warnings = .{};
    var d = try psd.load(gpa, p.out.items, &w);
    defer d.deinit(gpa);
    try t.expectEqual(2, d.nodes.items.len);
    const g = d.nodes.items[0];
    const n = d.nodes.items[1];
    try t.expectEqual(.group, g.kind);
    try t.expectEqual(g.id, n.parent);
    try t.expectEqual(.multiply, n.mode);
    try t.expectEqualStrings("abc", n.name);
    try t.expectEqual([4]u8{ 10, 1, 5, 255 }, n.pixels.rgba(1, 0));
    try t.expectEqual([4]u8{ 20, 4, 8, 0 }, n.pixels.rgba(2, 1));
    try t.expectEqual(0x40, n.mask.?.byte(1, 1));
    try t.expectEqual(0, n.mask.?.byte(3, 0));
    try t.expectEqual(2, w.len);
}

test "damaged PSD files are refused without crashing" {
    var p = try samplePsd();
    defer p.out.deinit(gpa);
    const b = p.out.items;
    for (0..b.len) |i| {
        var w: psd.Warnings = .{};
        if (psd.load(gpa, b[0..i], &w)) |_| return error.TestUnexpectedResult else |_| {}
    }
    var rng = std.Random.DefaultPrng.init(3);
    for (0..3000) |_| {
        const at = rng.random().uintLessThan(usize, b.len);
        const old = b[at];
        b[at] = rng.random().int(u8);
        defer b[at] = old;
        var w: psd.Warnings = .{};
        if (psd.load(gpa, b, &w)) |loaded| {
            var d = loaded;
            d.deinit(gpa);
        } else |_| {}
    }
}

test "file headers" {
    try t.expectError(error.Unsupported, probe.probe("hello"));
    try t.expectError(error.BadFile, probe.probe("\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"));
    try t.expectError(error.BadFile, probe.probe("\xff\xd8\xff\xe0\x00\x02"));
    const j = try probe.probe("\xff\xd8\xff\xc0\x00\x11\x08\x01\x02\x03\x04\x03\xff\xd9");
    try t.expectEqual(0x304, j.width);
    try t.expectEqual(0x102, j.height);
}
