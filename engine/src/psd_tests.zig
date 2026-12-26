//! PSD files with the blocks that make layers editable. What these tests expect was compared with files and
//! flattened images made by Photoshop.
const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const adjust = @import("adjust.zig");
const commands = @import("commands.zig");
const composite = @import("composite.zig");
const doc = @import("document.zig");
const jobs = @import("jobs.zig");
const probe = @import("probe.zig");
const psd = @import("psd.zig");
const Session = @import("session.zig").Session;

/// A value in a descriptor.
const Val = union(enum) {
    obj: struct { []const u8, []const Pair },
    list: []const Val,
    num: f64,
    px: f64,
    long: i32,
    text: []const u8,
    one: struct { []const u8, []const u8 },
    yes: bool,
    raw: []const u8,
};
const Pair = struct { []const u8, Val };

const Out = struct {
    b: std.ArrayList(u8) = .empty,

    fn int(o: *Out, comptime T: type, v: T) !void {
        try o.b.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(T, v)));
    }
    fn ints(o: *Out, comptime T: type, all: []const T) !void {
        for (all) |v| try o.int(T, v);
    }
    fn text(o: *Out, s: []const u8) !void {
        try o.b.appendSlice(gpa, s);
    }
    fn key(o: *Out, k: []const u8) !void {
        try o.int(u32, if (k.len == 4) 0 else @intCast(k.len));
        try o.text(k);
    }
    fn wide(o: *Out, s: []const u8) !void {
        try o.int(u32, @intCast(s.len + 1));
        for (s) |c| try o.int(u16, c);
        try o.int(u16, 0);
    }
    fn obj(o: *Out, class: []const u8, all: []const Pair) std.mem.Allocator.Error!void {
        try o.wide("");
        try o.key(class);
        try o.int(u32, @intCast(all.len));
        for (all) |p| {
            try o.key(p[0]);
            try o.value(p[1]);
        }
    }
    fn value(o: *Out, v: Val) std.mem.Allocator.Error!void {
        switch (v) {
            .obj => |x| {
                try o.text("Objc");
                try o.obj(x[0], x[1]);
            },
            .list => |x| {
                try o.text("VlLs");
                try o.int(u32, @intCast(x.len));
                for (x) |one| try o.value(one);
            },
            .num => |x| {
                try o.text("doub");
                try o.int(u64, @bitCast(x));
            },
            .px => |x| {
                try o.text("UntF#Pxl");
                try o.int(u64, @bitCast(x));
            },
            .long => |x| {
                try o.text("long");
                try o.int(i32, x);
            },
            .text => |x| {
                try o.text("TEXT");
                try o.wide(x);
            },
            .one => |x| {
                try o.text("enum");
                try o.key(x[0]);
                try o.key(x[1]);
            },
            .yes => |x| {
                try o.text("bool");
                try o.int(u8, @intFromBool(x));
            },
            .raw => |x| {
                try o.text("tdta");
                try o.int(u32, @intCast(x.len));
                try o.text(x);
            },
        }
    }
    /// A descriptor behind its version.
    fn settings(o: *Out, class: []const u8, all: []const Pair) !void {
        try o.int(u32, 16);
        try o.obj(class, all);
    }
    /// A path in shares of the image. Each node has the handle before it, itself and the handle after it.
    fn path(o: *Out, w: f64, h: f64, outlines: []const struct { i16, []const [6]f64 }) !void {
        try o.ints(u32, &.{ 3, 0 });
        try o.int(u16, 6);
        try o.b.appendNTimes(gpa, 0, 24);
        for (outlines) |l| {
            try o.int(u16, 0);
            try o.int(u16, @intCast(l[1].len));
            try o.int(i16, l[0]);
            try o.b.appendNTimes(gpa, 0, 20);
            for (l[1]) |n| {
                try o.int(u16, 1);
                for (0..3) |i| for ([2]f64{ n[i * 2 + 1] / h, n[i * 2] / w }) |v| try o.int(i32, @intFromFloat(@round(v * (1 << 24))));
            }
        }
    }
    fn deinit(o: *Out) void {
        o.b.deinit(gpa);
    }
};

const Block = struct { []const u8, []const u8 };
const Layer = struct {
    area: [4]i32 = .{ 0, 0, 0, 0 },
    /// Every pixel has this color.
    color: [4]u8 = .{ 0, 0, 0, 255 },
    key: *const [4]u8 = "norm",
    name: []const u8 = "Layer",
    clip: bool = false,
    blocks: []const Block = &.{},
    /// The whole mask section, and its channels.
    mask: []const u8 = "",
    masks: []const struct { i16, []const u8 } = &.{},
};

/// Bytes of a file with these layers, bottom to top.
fn file(w: u32, h: u32, large: bool, layers: []const Layer) ![]u8 {
    var o: Out = .{};
    errdefer o.deinit();
    const Len = struct {
        fn put(q: *Out, big: bool, n: usize) !void {
            if (big) try q.int(u64, n) else try q.int(u32, @intCast(n));
        }
        fn patch(q: *Out, big: bool, at: usize) void {
            const n = q.b.items.len - at;
            if (big) std.mem.writeInt(u64, q.b.items[at - 8 ..][0..8], n, .big) else std.mem.writeInt(u32, q.b.items[at - 4 ..][0..4], @intCast(n), .big);
        }
    };
    try o.text("8BPS");
    try o.int(u16, if (large) 2 else 1);
    try o.text("\x00" ** 6);
    try o.int(u16, 3);
    try o.ints(u32, &.{ h, w });
    try o.ints(u16, &.{ 8, 3 });
    try o.ints(u32, &.{ 0, 0 });
    try Len.put(&o, large, 0);
    const all = o.b.items.len;
    try Len.put(&o, large, 0);
    const info = o.b.items.len;
    try o.int(i16, @intCast(layers.len));
    for (layers) |l| {
        try o.ints(i32, &l.area);
        try o.int(u16, @intCast(4 + l.masks.len));
        const n: usize = @intCast((l.area[2] - l.area[0]) * (l.area[3] - l.area[1]));
        for ([4]i16{ -1, 0, 1, 2 }) |id| {
            try o.int(i16, id);
            try Len.put(&o, large, 2 + n);
        }
        for (l.masks) |m| {
            try o.int(i16, m[0]);
            try Len.put(&o, large, 2 + m[1].len);
        }
        try o.text("8BIM");
        try o.text(l.key);
        try o.ints(u8, &.{ 255, @intFromBool(l.clip), 0, 0 });
        try o.int(u32, 0);
        const extra = o.b.items.len;
        try o.int(u32, @intCast(l.mask.len));
        try o.text(l.mask);
        try o.int(u32, 0);
        try o.int(u8, @intCast(l.name.len));
        try o.text(l.name);
        while ((o.b.items.len - extra) % 4 != 0) try o.int(u8, 0);
        for (l.blocks) |b| {
            try o.text("8BIM");
            try o.text(b[0]);
            const odd = b[1].len % 2;
            try o.int(u32, @intCast(b[1].len + odd));
            try o.text(b[1]);
            if (odd == 1) try o.int(u8, 0);
        }
        std.mem.writeInt(u32, o.b.items[extra - 4 ..][0..4], @intCast(o.b.items.len - extra), .big);
    }
    for (layers) |l| {
        const n: usize = @intCast((l.area[2] - l.area[0]) * (l.area[3] - l.area[1]));
        for ([4]usize{ 3, 0, 1, 2 }) |c| {
            try o.int(u16, 0);
            try o.b.appendNTimes(gpa, l.color[c], n);
        }
        for (l.masks) |m| {
            try o.int(u16, 0);
            try o.text(m[1]);
        }
    }
    Len.patch(&o, large, info);
    Len.patch(&o, large, all);
    return o.b.toOwnedSlice(gpa);
}

fn open(b: []const u8, w: *psd.Warnings) !doc.Document {
    return psd.load(gpa, b, w);
}

fn look(d: *const doc.Document, x: i32, y: i32) ![4]u8 {
    var out: [4]u8 = undefined;
    try composite.render(gpa, d, .{ .x = x, .y = y, .w = 1, .h = 1 }, &out);
    return out;
}

fn expectColor(want: [3]u8, got: [4]u8, most: u8) !void {
    for (want, got[0..3]) |a, b| if (@max(a, b) - @min(a, b) > most) {
        std.debug.print("expected {any}, found {any}\n", .{ want, got });
        return error.TestExpectedEqual;
    };
}

fn run(s: *Session, comptime name: []const u8, params: anytype) !void {
    const text = try std.json.Stringify.valueAlloc(gpa, .{ .name = name, .params = params }, .{});
    defer gpa.free(text);
    try commands.run(s, text);
}

/// One layer of a color, below an adjustment with this block.
fn adjusted(color: [3]u8, blocks: []const Block) !doc.Document {
    const b = try file(4, 4, false, &.{ .{ .area = .{ 0, 0, 4, 4 }, .color = color ++ [1]u8{255} }, .{ .name = "Tone", .blocks = blocks } });
    defer gpa.free(b);
    var w: psd.Warnings = .{};
    return open(b, &w);
}

test "adjustments of PSD files can be edited and look the same" {
    // Levels: 29 records. The first is for all channels, and the others belong to red, green and blue.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.int(u16, 2);
        for (0..29) |i| try o.ints(u16, if (i == 0) &.{ 51, 204, 0, 255, 100 } else if (i == 1) &.{ 0, 255, 0, 204, 100 } else &.{ 0, 255, 0, 255, 100 });
        var d = try adjusted(.{ 255, 102, 20 }, &.{.{ "levl", o.b.items }});
        defer d.deinit(gpa);
        const a = d.nodes.items[1].adjustment.?.levels;
        try t.expectEqual(51, a.in_black);
        try t.expectEqual(204, a.channels[0].out_white);
        try expectColor(.{ 255, 85, 0 }, try look(&d, 1, 1), 1);
        try t.expectEqualStrings("Tone", d.nodes.items[1].name);
    }
    // Curves: points have the result first. A natural spline runs through them.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.int(u8, 0);
        try o.int(u16, 1);
        try o.int(u32, 1);
        try o.ints(u16, &.{ 3, 0, 0, 192, 128, 255, 255 });
        var d = try adjusted(.{ 64, 128, 0 }, &.{.{ "curv", o.b.items }});
        defer d.deinit(gpa);
        try t.expect(d.nodes.items[1].adjustment.? == .curves);
        // Straight lines would give 96. The spline adds 3/32 of the bend in the middle.
        try expectColor(.{ 108, 192, 0 }, try look(&d, 1, 1), 1);
    }
    // Hue: the ranges add to what is set for everything. Red is in the first one.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.int(u16, 2);
        try o.ints(u8, &.{ 0, 0 });
        try o.ints(i16, &.{ 0, 25, 0, 60, 0, 0 });
        for (0..6) |i| try o.ints(i16, if (i == 0) &.{ 315, 345, 15, 45, 60, 0, 0 } else &.{ 0, 1, 2, 3, 0, 0, 0 });
        for ([_][3]u8{ .{ 200, 0, 0 }, .{ 0, 0, 200 }, .{ 90, 90, 90 } }, [_][3]u8{ .{ 0, 200, 0 }, .{ 200, 0, 200 }, .{ 90, 90, 90 } }) |from, to| {
            var d = try adjusted(from, &.{.{ "hue2", o.b.items }});
            defer d.deinit(gpa);
            try expectColor(to, try look(&d, 1, 1), 2);
        }
    }
    // The older brightness and contrast is a line through 127.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.ints(i16, &.{ 20, 50, 127, 0 });
        var d = try adjusted(.{ 127, 87, 40 }, &.{.{ "brit", o.b.items }});
        defer d.deinit(gpa);
        try expectColor(.{ 167, 87, 0 }, try look(&d, 1, 1), 1);
    }
    // A mixture of one gray for all channels, which adds something.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.ints(i16, &.{ 1, 1, 50, 20, 10, 0, 10 });
        try o.b.appendNTimes(gpa, 0, 30);
        var d = try adjusted(.{ 200, 100, 50 }, &.{.{ "mixr", o.b.items }});
        defer d.deinit(gpa);
        try expectColor(.{ 151, 151, 151 }, try look(&d, 1, 1), 1);
    }
    // Black and white has six shares. Yellow lies between red and green, and has its own.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.settings("null", &.{ .{ "Rd  ", .{ .long = 40 } }, .{ "Yllw", .{ .long = 100 } }, .{ "Grn ", .{ .long = 40 } }, .{ "Cyn ", .{ .long = 60 } }, .{ "Bl  ", .{ .long = 20 } }, .{ "Mgnt", .{ .long = 80 } } });
        for ([_][3]u8{ .{ 200, 0, 0 }, .{ 200, 200, 0 }, .{ 255, 255, 255 } }, [_]u8{ 80, 200, 255 }) |from, to| {
            var d = try adjusted(from, &.{.{ "blwh", o.b.items }});
            defer d.deinit(gpa);
            try expectColor(@splat(to), try look(&d, 1, 1), 2);
        }
    }
    // A color table inside of the file, in its text form.
    {
        var o: Out = .{};
        defer o.deinit();
        try o.int(u16, 1);
        const cube = "LUT_3D_SIZE 2\n1 1 1\n0 1 1\n1 0 1\n0 0 1\n1 1 0\n0 1 0\n1 0 0\n0 0 0\n";
        try o.settings("null", &.{ .{ "lookupType", .{ .one = .{ "colorLookupType", "3DLUT" } } }, .{ "LUT3DFileData", .{ .raw = cube } } });
        var d = try adjusted(.{ 200, 0, 55 }, &.{.{ "clrL", o.b.items }});
        defer d.deinit(gpa);
        try expectColor(.{ 55, 255, 200 }, try look(&d, 1, 1), 1);
    }
}

test "adjustments keep their look in a PSD file" {
    const all = [_]adjust.Adjustment{
        .{ .levels = .{ .in_black = 20, .gamma = 1.4, .out_white = 240, .channels = .{ .{ .gamma = 0.7 }, .{ .in_white = 200 }, .{} } } },
        .{ .curves = .{ .all = adjust.Curve.of(&.{ .{ .x = 0, .y = 0 }, .{ .x = 70, .y = 40 }, .{ .x = 180, .y = 210 }, .{ .x = 255, .y = 255 } }).? } },
        // Too steep for a few points.
        .{ .curves = .{ .all = adjust.Curve.of(&.{ .{ .x = 0, .y = 255 }, .{ .x = 60, .y = 0 }, .{ .x = 64, .y = 250 }, .{ .x = 70, .y = 0 }, .{ .x = 255, .y = 200 } }).? } },
        .{ .hue_saturation = .{ .hue = 40, .saturation = 30 } },
        .{ .hue_saturation = .{ .hue = -90, .saturation = -40, .center = 120, .width = 60, .soft = 20 } },
        .{ .brightness_contrast = .{ .brightness = 30, .contrast = 20 } },
        .{ .brightness_contrast = .{ .brightness = -100, .contrast = -60 } },
        .{ .invert = .{} },
        .{ .threshold = .{ .level = 90 } },
        .{ .posterize = .{ .levels = 5 } },
        .{ .exposure = .{ .stops = 1.5, .offset = -0.05, .gamma = 1.2 } },
        .{ .vibrance = .{ .vibrance = 50, .saturation = -20 } },
        .{ .color_balance = .{ .low_red = 60, .mid_green = -40, .high_blue = 80 } },
        .{ .black_white = .{ .red = 30, .green = 50, .blue = 20 } },
        .{ .black_white = .{ .red = 250, .green = -100, .blue = -50 } },
        .{ .gradient_map = .{ .from = .{ 10, 0, 90 }, .to = .{ 255, 240, 200 } } },
        .{ .channel_mixer = .{ .red_green = 60, .red_red = 40, .blue_add = 20 } },
        .{ .temperature = .{ .warmth = 60, .tint = -30 } },
        .{ .photo_filter = .{ .color = .{ 236, 138, 0 }, .density = 60 } },
    };
    var kinds: std.EnumSet(std.meta.Tag(adjust.Adjustment)) = .initEmpty();
    for (all) |a| {
        kinds.insert(a);
        var s: Session = .{ .gpa = gpa };
        defer s.deinit();
        try run(&s, "document.create", .{ .width = 128, .height = 64, .background = .{ 200, 60, 60 } });
        try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 255, 0, 128 } }, .from = .{ 0, 0 }, .to = .{ 128, 0 }, .end = .{ 0, 200, 40 } });
        try run(&s, "layer.add", .{});
        try run(&s, "paint.gradient", .{ .brush = .{ .layer = 2, .color = .{ 0, 0, 200 } }, .from = .{ 0, 0 }, .to = .{ 0, 64 }, .end = .{ 255, 255, 255 }, .end_opacity = 0.2 });
        try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 100, .height = 64 });
        try run(&s, "layer.add_adjustment", .{ .settings = .{ .threshold = .{ .level = 90 } } });
        try run(&s, "layer.set", .{ .id = 3, .opacity = 0.8 });
        const d = s.docs.items[0].current();
        d.nodes.items[2].adjustment = a;
        var j = try jobs.Job.create(gpa, d, .psd, 1, null);
        defer j.destroy();
        const b = while (true) if (try j.step()) |f| break f;
        defer gpa.free(b);
        var w: psd.Warnings = .{};
        var again = try open(b, &w);
        defer again.deinit(gpa);
        try t.expectEqual(3, again.nodes.items.len);
        const n = again.nodes.items[2];
        try t.expectEqual(.adjustment, n.kind);
        try t.expect(n.mask != null);
        var worst: u8 = 0;
        const area = d.canvas();
        const x = try gpa.alloc(u8, 128 * 64 * 4);
        defer gpa.free(x);
        const y = try gpa.alloc(u8, 128 * 64 * 4);
        defer gpa.free(y);
        try composite.render(gpa, d, area, x);
        try composite.render(gpa, &again, area, y);
        for (x, y) |p, q| worst = @max(worst, @max(p, q) - @min(p, q));
        if (worst > 2) {
            std.debug.print("{s}: {d} steps\n", .{ @tagName(a), worst });
            return error.TestExpectedEqual;
        }
    }
    // Color tables have no settings, and are the only kind that is left out.
    try t.expectEqual(std.meta.fields(adjust.Adjustment).len - 1, kinds.count());
}

fn rgb(r: f64, g: f64, b: f64) Val {
    return .{ .obj = .{ "RGBC", &.{ .{ "Rd  ", .{ .num = r } }, .{ "Grn ", .{ .num = g } }, .{ "Bl  ", .{ .num = b } } } } };
}

fn red() Val {
    return comptime rgb(255, 0, 0);
}

fn corner(x: f64, y: f64) [6]f64 {
    return .{ x, y, x, y, x, y };
}

fn box(x: f64, y: f64, w: f64, h: f64) [4][6]f64 {
    return .{ corner(x, y), corner(x + w, y), corner(x + w, y + h), corner(x, y + h) };
}

test "shapes and fills of PSD files can be edited" {
    var fill: Out = .{};
    defer fill.deinit();
    try fill.settings("null", &.{.{ "Clr ", red() }});
    var line: Out = .{};
    defer line.deinit();
    try line.settings("strokeStyle", &.{
        .{ "strokeEnabled", .{ .yes = true } },
        .{ "fillEnabled", .{ .yes = true } },
        .{ "strokeStyleLineWidth", .{ .px = 4 } },
        .{ "strokeStyleLineAlignment", .{ .one = .{ "strokeStyleLineAlignment", "strokeStyleAlignInside" } } },
        .{ "strokeStyleContent", .{ .obj = .{ "solidColorLayer", &.{.{ "Clr ", comptime rgb(0, 0, 255) }} } } },
    });
    var path: Out = .{};
    defer path.deinit();
    try path.path(100, 50, &.{ .{ 1, &box(10, 10, 60, 30) }, .{ 2, &box(20, 20, 10, 10) } });
    // Newer files keep the fill of a shape in a block with another name.
    var newer: Out = .{};
    defer newer.deinit();
    try newer.text("SoCo");
    try newer.text(fill.b.items);
    for ([_][]const Block{
        &.{ .{ "SoCo", fill.b.items }, .{ "vmsk", path.b.items }, .{ "vstk", line.b.items } },
        &.{ .{ "vscg", newer.b.items }, .{ "vsms", path.b.items }, .{ "vstk", line.b.items } },
    }) |blocks| {
        const b = try file(100, 50, false, &.{ .{ .area = .{ 0, 0, 50, 100 }, .color = .{ 255, 255, 255, 255 } }, .{ .area = .{ 10, 10, 40, 70 }, .color = .{ 255, 0, 0, 255 }, .blocks = blocks } });
        defer gpa.free(b);
        var w: psd.Warnings = .{};
        var d = try open(b, &w);
        defer d.deinit(gpa);
        try t.expectEqual(0, w.len);
        const s = d.nodes.items[1].source.?.what.shape;
        try t.expectEqual([3]u16{ 255, 0, 0 }, s.fill.?);
        try t.expectEqual([3]u16{ 0, 0, 255 }, s.stroke.?);
        try t.expectEqual(4, s.stroke_width);
        try t.expectEqual(.inside, s.position);
        try t.expectEqual(2, s.outlines.len);
        try t.expectEqual(.subtract, s.outlines[1].op);
        try expectColor(.{ 255, 0, 0 }, try look(&d, 50, 25), 0);
        try expectColor(.{ 0, 0, 255 }, try look(&d, 12, 25), 0);
        try expectColor(.{ 255, 255, 255 }, try look(&d, 25, 25), 0);
        try expectColor(.{ 255, 255, 255 }, try look(&d, 5, 5), 0);
        try t.expect(d.nodes.items[1].mask == null);
    }
    // Without outlines, the color covers everything.
    {
        const b = try file(100, 50, false, &.{.{ .area = .{ 0, 0, 50, 100 }, .color = .{ 255, 0, 0, 255 }, .blocks = &.{.{ "SoCo", fill.b.items }} }});
        defer gpa.free(b);
        var w: psd.Warnings = .{};
        var d = try open(b, &w);
        defer d.deinit(gpa);
        try t.expectEqual([3]u16{ 255, 0, 0 }, d.nodes.items[0].source.?.what.cover.color);
    }
    // Outlines of a layer with pixels are a mask. When the first one is cut out, everything around it stays.
    {
        var hole: Out = .{};
        defer hole.deinit();
        try hole.path(100, 50, &.{.{ 2, &box(10, 10, 60, 30) }});
        const b = try file(100, 50, false, &.{.{ .area = .{ 0, 0, 50, 100 }, .color = .{ 0, 90, 0, 255 }, .blocks = &.{.{ "vmsk", hole.b.items }} }});
        defer gpa.free(b);
        var w: psd.Warnings = .{};
        var d = try open(b, &w);
        defer d.deinit(gpa);
        try t.expectEqual(0, (try look(&d, 30, 25))[3]);
        try t.expectEqual([4]u8{ 0, 90, 0, 255 }, try look(&d, 5, 25));
    }
}

const engine_data =
    \\<< /EngineDict << /Editor << /Text (\376\377
++ "\x00H\x00\xe9\x00l\x00l\x00o\x00\x0d" ++
    \\) >>
    \\/ParagraphRun << /RunArray [ << /ParagraphSheet << /Properties << /Justification 2 >> >> >> ] /RunLengthArray [ 6 ] >>
    \\/StyleRun << /RunArray [
    \\<< /StyleSheet << /StyleSheetData << /Font 0 /FontSize 10.0 /Tracking 100 /AutoLeading false /Leading 15.0 /FillColor << /Type 1 /Values [ 1.0 0.0 .5 1.0 ] >> >> >> >>
    \\<< /StyleSheet << /StyleSheetData << /Font 0 /FontSize 20.0 /FillColor << /Type 1 /Values [ 1.0 1.0 0.0 0.0 ] >> >> >> >>
    \\] /RunLengthArray [ 2 4 ] >> >>
    \\/ResourceDict << /FontSet [ << /Name (\376\377
++ "\x00G\x00o\x00n\x00e" ++
    \\) /Script 0 >> ] >> >>
;

fn typed(o: *Out) !void {
    // Escapes in the text above stand for the mark at its beginning.
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(gpa);
    var parts = std.mem.splitSequence(u8, engine_data, "\\376\\377");
    try data.appendSlice(gpa, parts.next().?);
    while (parts.next()) |p| {
        try data.appendSlice(gpa, "\xfe\xff");
        try data.appendSlice(gpa, p);
    }
    try o.int(u16, 1);
    for ([6]f64{ 2, 0, 0, 2, 30, 40 }) |v| try o.int(u64, @bitCast(v));
    try o.int(u16, 50);
    try o.settings("TxLr", &.{ .{ "Txt ", .{ .text = "Hello" } }, .{ "Ornt", .{ .one = .{ "Ornt", "Hrzn" } } }, .{ "EngineData", .{ .raw = data.items } } });
    try o.int(u16, 1);
    try o.settings("warp", &.{.{ "warpStyle", .{ .one = .{ "warpStyle", "warpNone" } } }});
    for (0..4) |_| try o.int(i32, 0);
}

test "text of PSD files can be edited" {
    var o: Out = .{};
    defer o.deinit();
    try typed(&o);
    const b = try file(100, 50, false, &.{.{ .area = .{ 10, 10, 20, 40 }, .color = .{ 0, 128, 255, 255 }, .blocks = &.{.{ "TySh", o.b.items }} }});
    defer gpa.free(b);
    var w: psd.Warnings = .{};
    var d = try open(b, &w);
    defer d.deinit(gpa);
    const s = d.nodes.items[0].source.?;
    const x = s.what.text;
    try t.expectEqualStrings("Héllo", x.text);
    try t.expectEqualStrings("Gone", x.font);
    // The size includes how much the layer was enlarged.
    try t.expectEqual(20, x.size);
    try t.expectEqual(2, x.spacing);
    try t.expectEqual(1.5, x.line_height);
    try t.expectEqual([3]u16{ 0, 128, 255 }, x.color);
    try t.expectEqual(.center, x.alignment);
    try t.expectEqual(1, x.styles.len);
    try t.expectEqual(2, x.styles[0].from);
    try t.expectEqual(5, x.styles[0].to);
    try t.expectEqual(40, x.styles[0].size.?);
    try t.expectEqual([3]u16{ 255, 0, 0 }, x.styles[0].color.?);
    // Lines stand on their origin in the file, and hang from it here.
    try t.expectEqual(30, s.matrix.e);
    try t.expectApproxEqAbs(40 - 18, s.matrix.f, 0.01);
    // The font is missing. The pixels from the file stay until the text changes, and a note says why.
    try t.expectEqual([4]u8{ 0, 128, 255, 255 }, try look(&d, 12, 12));
    try t.expectEqual(1, w.len);
}

fn effects(o: *Out, size: f64) !void {
    try o.int(u32, 0);
    try o.settings("null", &.{
        .{ "masterFXSwitch", .{ .yes = true } },
        .{ "DrSh", .{ .obj = .{ "DrSh", &.{ .{ "enab", .{ .yes = true } }, .{ "Md  ", .{ .one = .{ "BlnM", "Mltp" } } }, .{ "Clr ", red() }, .{ "Opct", .{ .num = 50 } }, .{ "uglg", .{ .yes = true } }, .{ "lagl", .{ .num = 120 } }, .{ "Dstn", .{ .px = 7 } }, .{ "blur", .{ .px = size } } } } } },
        .{ "IrGl", .{ .obj = .{ "IrGl", &.{ .{ "enab", .{ .yes = false } }, .{ "Clr ", red() } } } } },
        .{ "FrFX", .{ .obj = .{ "FrFX", &.{ .{ "enab", .{ .yes = true } }, .{ "Styl", .{ .one = .{ "FStl", "InsF" } } }, .{ "PntT", .{ .one = .{ "FrFl", "SClr" } } }, .{ "Md  ", .{ .one = .{ "BlnM", "Nrml" } } }, .{ "Opct", .{ .num = 100 } }, .{ "Sz  ", .{ .px = 3 } }, .{ "Clr ", comptime rgb(0, 255, 0) } } } } },
    });
}

test "effects of PSD files can be edited" {
    var o: Out = .{};
    defer o.deinit();
    try effects(&o, 9);
    const b = try file(60, 60, false, &.{.{ .area = .{ 10, 10, 40, 40 }, .color = .{ 0, 0, 255, 255 }, .blocks = &.{.{ "lfx2", o.b.items }} }});
    defer gpa.free(b);
    var w: psd.Warnings = .{};
    var d = try open(b, &w);
    defer d.deinit(gpa);
    try t.expectEqual(0, w.len);
    const s = d.nodes.items[0].style.?;
    try t.expectEqual(7, s.shadow.?.distance);
    try t.expectEqual(9, s.shadow.?.size);
    try t.expectEqual(0.5, s.shadow.?.opacity);
    try t.expectEqual(.multiply, s.shadow.?.mode);
    try t.expectEqual([3]u16{ 255, 0, 0 }, s.shadow.?.color);
    try t.expect(s.inner_glow == null);
    try t.expectEqual(.inside, s.stroke.?.position);
    try expectColor(.{ 0, 255, 0 }, try look(&d, 11, 20), 0);
    try expectColor(.{ 0, 0, 255 }, try look(&d, 25, 25), 0);
    // The shadow falls to the lower right.
    try t.expect((try look(&d, 42, 42))[3] > 40);
    try t.expect((try look(&d, 7, 7))[3] < 5);
}

test "groups of PSD files show what is below them when their own block says so" {
    var end: Out = .{};
    defer end.deinit();
    try end.int(u32, 3);
    var start: Out = .{};
    defer start.deinit();
    try start.int(u32, 1);
    try start.text("8BIMpass");
    const b = try file(4, 4, false, &.{
        .{ .area = .{ 0, 0, 4, 4 }, .color = .{ 100, 100, 100, 255 } },
        .{ .blocks = &.{.{ "lsct", end.b.items }} },
        .{ .area = .{ 0, 0, 4, 4 }, .color = .{ 50, 60, 70, 255 }, .key = "lddg" },
        // The record itself says normal.
        .{ .blocks = &.{.{ "lsct", start.b.items }} },
    });
    defer gpa.free(b);
    var w: psd.Warnings = .{};
    var d = try open(b, &w);
    defer d.deinit(gpa);
    try t.expect(d.nodes.items[1].through);
    try expectColor(.{ 150, 160, 170 }, try look(&d, 1, 1), 0);
}

test "masks of PSD files keep their density and soft edges" {
    var o: Out = .{};
    defer o.deinit();
    try o.ints(i32, &.{ 0, 0, 40, 40 });
    // Hides everything at the left; then half as dense, and with an edge of 4 pixels.
    try o.ints(u8, &.{ 0, 16, 3, 128 });
    try o.int(u64, @bitCast(@as(f64, 4)));
    var data: [1600]u8 = undefined;
    for (&data, 0..) |*v, i| v.* = if (i % 40 < 20) 0 else 255;
    const b = try file(40, 40, false, &.{.{ .area = .{ 0, 0, 40, 40 }, .color = .{ 9, 9, 9, 255 }, .mask = o.b.items, .masks = &.{.{ -2, &data }} }});
    defer gpa.free(b);
    var w: psd.Warnings = .{};
    var d = try open(b, &w);
    defer d.deinit(gpa);
    const m = &d.nodes.items[0].mask.?;
    try t.expectEqual(127, m.byte(1, 20));
    try t.expectEqual(255, m.byte(38, 20));
    try t.expectApproxEqAbs(191, @as(f32, @floatFromInt(m.byte(20, 20))), 8);
    try t.expect(m.byte(16, 20) > 135 and m.byte(24, 20) < 250);
}

test "PSB files open, and larger ones than the limit are refused" {
    var o: Out = .{};
    defer o.deinit();
    try effects(&o, 9);
    const layers = [_]Layer{ .{ .area = .{ 0, 0, 30, 30 }, .color = .{ 1, 2, 3, 255 } }, .{ .area = .{ 5, 5, 20, 20 }, .color = .{ 200, 100, 50, 255 }, .blocks = &.{.{ "lfx2", o.b.items }} } };
    const small = try file(30, 30, false, &layers);
    defer gpa.free(small);
    const b = try file(30, 30, true, &layers);
    defer gpa.free(b);
    try t.expectEqual(.psd, (try probe.probe(b)).format);
    var w: psd.Warnings = .{};
    var d = try open(b, &w);
    defer d.deinit(gpa);
    var e = try open(small, &w);
    defer e.deinit(gpa);
    try t.expect(d.nodes.items[1].style != null);
    for ([_][2]i32{ .{ 1, 1 }, .{ 6, 6 }, .{ 12, 12 }, .{ 23, 23 } }) |p| try t.expectEqual(try look(&e, p[0], p[1]), try look(&d, p[0], p[1]));
    // Twice as wide as the limit.
    std.mem.writeInt(u32, b[18..22], doc.max_side * 2, .big);
    try t.expectError(error.TooLarge, open(b, &w));
    std.mem.writeInt(u32, b[18..22], 30, .big);
    for (0..b.len) |i| {
        // The flattened image is not in these files, so only its absence is allowed.
        if (open(b[0..i], &w)) |x| {
            var y = x;
            y.deinit(gpa);
            return error.TestUnexpectedResult;
        } else |_| {}
    }
}

test "damaged settings in PSD files never crash" {
    var text: Out = .{};
    defer text.deinit();
    try typed(&text);
    var style: Out = .{};
    defer style.deinit();
    try effects(&style, 1);
    var path: Out = .{};
    defer path.deinit();
    try path.path(20, 20, &.{ .{ 1, &box(2, 2, 10, 10) }, .{ 0, &box(6, 6, 10, 10) } });
    var fill: Out = .{};
    defer fill.deinit();
    try fill.settings("null", &.{.{ "Clr ", red() }});
    var curve: Out = .{};
    defer curve.deinit();
    try curve.int(u8, 0);
    try curve.int(u16, 1);
    try curve.int(u32, 1);
    try curve.ints(u16, &.{ 3, 0, 0, 192, 128, 255, 255 });
    var hue: Out = .{};
    defer hue.deinit();
    // Not several ranges, which would need a large color table every time.
    try hue.ints(i16, &.{ 2, 0, 0, 25, 0, 10, 20, 0 });
    for (0..6) |_| try hue.ints(i16, &.{ 315, 345, 15, 45, 0, 0, 0 });
    const b = try file(20, 20, false, &.{
        .{ .area = .{ 0, 0, 4, 4 }, .blocks = &.{ .{ "TySh", text.b.items }, .{ "lfx2", style.b.items } } },
        .{ .area = .{ 0, 0, 4, 4 }, .blocks = &.{ .{ "SoCo", fill.b.items }, .{ "vmsk", path.b.items } } },
        .{ .blocks = &.{.{ "curv", curve.b.items }} },
        .{ .blocks = &.{.{ "hue2", hue.b.items }} },
    });
    defer gpa.free(b);
    var rng = std.Random.DefaultPrng.init(5);
    var opened: usize = 0;
    for (0..200) |_| {
        const at = 40 + rng.random().uintLessThan(usize, b.len - 40);
        const old = b[at];
        b[at] = rng.random().int(u8);
        defer b[at] = old;
        var w: psd.Warnings = .{};
        if (open(b, &w)) |x| {
            var d = x;
            opened += 1;
            d.deinit(gpa);
        } else |_| {}
    }
    // Damage in the settings costs only the settings.
    try t.expect(opened > 130);
}
