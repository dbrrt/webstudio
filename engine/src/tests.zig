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
const font = @import("font.zig");
const letters = @import("letters.zig");
const svg = @import("svg.zig");
const svg_write = @import("svg_write.zig");
const vector = @import("vector.zig");
const jobs = @import("jobs.zig");
const psd = @import("psd.zig");
const exif = @import("exif.zig");
const gif = @import("gif.zig");
const tiff = @import("tiff.zig");
const source = @import("source.zig");
const select = @import("select.zig");
const find = @import("find.zig");
const transform = @import("transform.zig");
const Session = @import("session.zig").Session;

test {
    _ = @import("abi.zig");
    _ = @import("psd_tests.zig");
    _ = @import("deep_tests.zig");
    _ = @import("file_tests.zig");
    _ = @import("inflate.zig");
    _ = @import("heap.zig");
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
    p.coarse(u8, .{ .x = -1, .y = 0 }, 1, &out);
    try t.expectEqual([4]u8{ 50, 25, 0, 64 }, out[128 * tile.size * 4 ..][0..4].*);
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, out[0..4].*);
    var m: tile.Plane = .{ .bpp = 1, .fill = 255 };
    defer m.deinit(gpa);
    const zeros: [16 * 16]u8 = @splat(0);
    try m.write(gpa, .{ .x = 256 * 15, .y = 0, .w = 16, .h = 16 }, &zeros);
    m.coarse(u8, .{ .x = 0, .y = 0 }, 4, out[0 .. tile.size * tile.size]);
    try t.expectEqual(0, out[240]);
    try t.expectEqual(255, out[241]);
    try t.expectEqual(255, out[0]);
}

test "blend modes" {
    const cases = .{
        .{ bl.Mode.normal, 0.8 },      .{ bl.Mode.multiply, 0.2 },      .{ bl.Mode.screen, 0.85 },
        .{ bl.Mode.overlay, 0.4 },     .{ bl.Mode.darken, 0.25 },       .{ bl.Mode.lighten, 0.8 },
        .{ bl.Mode.color_dodge, 1.0 }, .{ bl.Mode.color_burn, 0.0625 }, .{ bl.Mode.hard_light, 0.7 },
        .{ bl.Mode.add, 1.0 },         .{ bl.Mode.linear_burn, 0.05 },  .{ bl.Mode.soft_light, 0.4 },
        .{ bl.Mode.difference, 0.55 }, .{ bl.Mode.exclusion, 0.65 },    .{ bl.Mode.vivid_light, 0.625 },
        .{ bl.Mode.subtract, 0.0 },    .{ bl.Mode.divide, 0.3125 },     .{ bl.Mode.linear_light, 0.85 },
        .{ bl.Mode.pin_light, 0.6 },   .{ bl.Mode.hard_mix, 1.0 },
    };
    inline for (cases) |c| {
        const r = bl.blend(c[0], @splat(0.25), @splat(0.8));
        try t.expectApproxEqAbs(@as(f32, c[1]), r[0], 1e-5);
    }
    try t.expectEqual(bl.Rgb{ 0.1, 0.2, 0.9 }, bl.blend(.darker_color, .{ 0.1, 0.2, 0.9 }, .{ 0.3, 0.6, 0 }));
    try t.expectEqual(bl.Rgb{ 0.3, 0.6, 0 }, bl.blend(.lighter_color, .{ 0.1, 0.2, 0.9 }, .{ 0.3, 0.6, 0 }));
    const b: bl.Rgb = .{ 0.2, 0.5, 0.7 };
    const s: bl.Rgb = .{ 0.9, 0.3, 0.1 };
    for ([_]bl.Mode{ .hue, .saturation, .color }) |m| try t.expectApproxEqAbs(bl.lum(b), bl.lum(bl.blend(m, b, s)), 1e-4);
    try t.expectApproxEqAbs(bl.lum(s), bl.lum(bl.blend(.luminosity, b, s)), 1e-4);
}

test "a histogram counts every visible pixel once" {
    var s = try new(300, 20, null);
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 290, .height = 10 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 10, 20, 200 } });
    try run(&s, "select.none", .{});
    var c: composite.Counts = @splat(@splat(0));
    try composite.countIn(gpa, cur(&s), .{ .x = 0, .y = 0, .w = 256, .h = 20 }, &c);
    try composite.countIn(gpa, cur(&s), .{ .x = 256, .y = 0, .w = 44, .h = 20 }, &c);
    try t.expectEqual([3]u32{ 2900, 2900, 2900 }, .{ c[0][10], c[1][20], c[2][200] });
    // The lightness of the color: 0.3 * 10 + 0.59 * 20 + 0.11 * 200 = 36.8.
    try t.expectEqual(2900, c[3][37]);
    for (c) |channel| {
        var sum: u32 = 0;
        for (channel) |v| sum += v;
        try t.expectEqual(2900, sum);
    }
}

test "automatic levels use the whole range" {
    var s = try new(256, 40, null);
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 60, 80, 20 } }, .from = .{ 0, 0 }, .to = .{ 255, 0 }, .end = .{ 180, 140, 90 } });
    const before = try image(&s);
    defer gpa.free(before);
    // Each channel by itself, all by the same amount, and with an even middle.
    for ([_][]const u8{ "levels", "contrast", "color" }) |kind| {
        try run(&s, "layer.add_automatic", .{ .kind = kind });
        const a = try pixel(&s, 0, 20);
        const b = try pixel(&s, 255, 20);
        if (kind[2] == 'n') {
            try t.expectEqual(0, a[2]);
            try t.expectEqual(255, b[0]);
            try t.expect(a[0] > 40 and a[1] > a[0]);
        } else {
            try t.expectEqual([4]u8{ 0, 0, 0, 255 }, a);
            try t.expectEqual([4]u8{ 255, 255, 255, 255 }, b);
        }
        // Pixels stay, and the result can be edited.
        try t.expect(cur(&s).nodes.items[1].adjustment.? == .levels);
        try s.undo();
        const after = try image(&s);
        defer gpa.free(after);
        try t.expectEqualSlices(u8, before, after);
    }
    // A cast disappears from the average.
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 0, 0, 0 } }, .from = .{ 0, 0 }, .to = .{ 100, 0 }, .end = .{ 255, 255, 128 } });
    try run(&s, "layer.add_automatic", .{ .kind = "color" });
    var c: composite.Counts = @splat(@splat(0));
    try composite.countIn(gpa, cur(&s), cur(&s).canvas(), &c);
    var mean: [3]f64 = @splat(0);
    for (&mean, c[0..3]) |*m, *channel| for (channel, 0..) |n, v| {
        m.* += @as(f64, @floatFromInt(n * v)) / (256 * 40);
    };
    try t.expect(@abs(mean[0] - mean[2]) < 4 and @abs(mean[0] - mean[1]) < 4);
    // One color has no range to stretch.
    try run(&s, "layer.delete", .{ .id = cur(&s).active });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 90, 100, 110 } });
    try run(&s, "layer.add_automatic", .{ .kind = "levels" });
    try t.expectEqual([4]u8{ 90, 100, 110, 255 }, try pixel(&s, 5, 5));
    try run(&s, "layer.delete", .{ .id = cur(&s).active });
    try run(&s, "paint.fill", .{ .layer = 1, .erase = true });
    try t.expectError(error.Empty, run(&s, "layer.add_automatic", .{ .kind = "levels" }));
}

/// A table of `size` steps, made from a function of the input color.
fn cube(size: usize, comptime f: fn ([3]f32) [3]f32) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.print(gpa, "# made here\nTITLE \"Test\"\n\nLUT_3D_SIZE {d}\r\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n", .{size});
    const top: f32 = @floatFromInt(size - 1);
    for (0..size) |b| for (0..size) |g| for (0..size) |r| {
        const c = f(.{ @as(f32, @floatFromInt(r)) / top, @as(f32, @floatFromInt(g)) / top, @as(f32, @floatFromInt(b)) / top });
        try out.print(gpa, "{d:.6} {d:.6}\t{d:.6}\n", .{ c[0], c[1], c[2] });
    };
    return out.toOwnedSlice(gpa);
}

fn sameColor(c: [3]f32) [3]f32 {
    return c;
}
fn turnedColor(c: [3]f32) [3]f32 {
    return .{ c[2], c[0] / 2, 1 - c[1] };
}

test "color lookup tables" {
    var s = try new(64, 64, .{ 10, 20, 30 });
    defer s.deinit();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 90, .gray = false } });
    const before = try image(&s);
    defer gpa.free(before);
    const same = try cube(17, sameColor);
    defer gpa.free(same);
    try run(&s, "layer.add_lookup", .{ .name = "Same", .text = same });
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
    try run(&s, "layer.delete", .{ .id = 2 });

    const turned = try cube(2, turnedColor);
    defer gpa.free(turned);
    try run(&s, "layer.add_lookup", .{ .name = "Turned", .text = turned });
    const c = before[0..4];
    const got = try pixel(&s, 0, 0);
    for (got[0..3], [3]f32{ @floatFromInt(c[2]), @as(f32, @floatFromInt(c[0])) / 2, 255 - @as(f32, @floatFromInt(c[1])) }) |a, b| try t.expect(@abs(@as(f32, @floatFromInt(a)) - b) <= 0.6);
    // Files, copies and other settings.
    const look = try image(&s);
    defer gpa.free(look);
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    try run(&s, "layer.duplicate", .{ .id = cur(&s).active });
    try run(&s, "layer.delete", .{ .id = cur(&s).active });
    try t.expectError(error.InvalidParams, run(&s, "layer.set_adjustment", .{ .id = 3, .settings = .{ .invert = struct {}{} } }));
    try t.expectError(error.InvalidParams, run(&s, "layer.add_adjustment", .{ .settings = .{ .lookup = .{ .size = 2 } } }));
    try s.addDocument(try format.load(gpa, file), "again");
    const again = try image(&s);
    defer gpa.free(again);
    try t.expectEqualSlices(u8, look, again);
}

test "damaged lookup tables are refused" {
    var s = try new(4, 4, .{ 10, 20, 30 });
    defer s.deinit();
    const rows = "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n";
    for ([_]struct { []const u8, anyerror }{
        .{ "", error.BadFile },
        .{ "LUT_3D_SIZE 2\n" ++ rows, error.BadFile }, // one is missing
        .{ "LUT_3D_SIZE 2\n" ++ rows ++ "1 1 1\n1 1 1\n", error.BadFile },
        .{ "LUT_3D_SIZE 2\n" ++ rows ++ "1 1\n", error.BadFile },
        .{ "LUT_3D_SIZE 2\n" ++ rows ++ "1 1 nan\n", error.BadFile },
        .{ "LUT_3D_SIZE 2\n" ++ rows ++ "1 1 x\n", error.BadFile },
        .{ rows ++ "1 1 1\n", error.BadFile },
        .{ "LUT_3D_SIZE 1\n0 0 0\n", error.Unsupported },
        .{ "LUT_3D_SIZE 65\n", error.Unsupported },
        .{ "LUT_3D_SIZE 99999999999\n", error.BadFile },
        .{ "LUT_1D_SIZE 2\n0 0 0\n1 1 1\n", error.Unsupported },
        .{ "LUT_3D_SIZE 2\nDOMAIN_MIN 1 1 1\nDOMAIN_MAX 0 1 1\n" ++ rows ++ "1 1 1\n", error.BadFile },
    }) |c| try t.expectError(c[1], run(&s, "layer.add_lookup", .{ .name = "Bad", .text = c[0] }));
    try t.expectEqual(1, cur(&s).nodes.items.len);
}

/// Mean and spread of each channel of a layer as it looks on its own.
fn meanAndSpread(px: []const u8) [2][3]f64 {
    var mean: [3]f64 = @splat(0);
    var square: [3]f64 = @splat(0);
    const n: f64 = @floatFromInt(px.len / 4);
    for (px, 0..) |v, i| if (i % 4 != 3) {
        const x: f64 = @floatFromInt(v);
        mean[i % 4] += x / n;
        square[i % 4] += x * x / n;
    };
    var out: [3]f64 = undefined;
    for (&out, mean, square) |*o, m, q| o.* = @sqrt(q - m * m);
    return .{ mean, out };
}

test "matching the colors of another layer" {
    var s = try new(64, 64, .{ 150, 90, 120 });
    defer s.deinit();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 12, .gray = false, .seed = 3 } });
    const want = try image(&s);
    defer gpa.free(want);
    try run(&s, "layer.add", .{});
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 110, 130, 100 } });
    try run(&s, "filter.noise", .{ .layer = 2, .settings = .{ .amount = 20, .gray = false, .seed = 4 } });
    const pixels = try image(&s);
    defer gpa.free(pixels);
    try run(&s, "layer.match_colors", .{ .id = 2, .from = 1 });
    const got = try image(&s);
    defer gpa.free(got);
    for (meanAndSpread(got), meanAndSpread(want)) |a, b| for (a, b) |x, y| try t.expectApproxEqAbs(y, x, 0.6);
    // Only an adjustment on that layer, so its pixels and the other layer stay.
    try t.expectEqual(3, cur(&s).nodes.items.len);
    try t.expect(cur(&s).nodes.items[2].clip and cur(&s).nodes.items[2].adjustment.? == .curves);
    try run(&s, "layer.set", .{ .id = 3, .visible = false });
    const back = try image(&s);
    defer gpa.free(back);
    try t.expectEqualSlices(u8, pixels, back);
    // Colors without any spread take on the average.
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 9, 9, 9 } });
    try run(&s, "layer.match_colors", .{ .id = 2, .from = 1 });
    for ((try pixel(&s, 5, 5))[0..3], meanAndSpread(want)[0]) |a, b| try t.expectApproxEqAbs(b, @as(f64, @floatFromInt(a)), 1);
    try t.expectError(error.InvalidParams, run(&s, "layer.match_colors", .{ .id = 2, .from = 2 }));
    try t.expectError(error.NotPaintable, run(&s, "layer.match_colors", .{ .id = 2, .from = 3 }));
    try run(&s, "layer.add", .{});
    try t.expectError(error.Empty, run(&s, "layer.match_colors", .{ .id = 2, .from = cur(&s).active }));
    try run(&s, "layer.set", .{ .id = 2, .clip = true });
    try t.expectError(error.Clipped, run(&s, "layer.match_colors", .{ .id = 2, .from = 1 }));
}

/// A document that is black on the left and white on the right.
fn halves(w: i32, h: i32) !Session {
    var s = try new(w, h, .{ 255, 255, 255 });
    errdefer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = @divFloor(w, 2), .height = h });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 0, 0, 0 } });
    try run(&s, "select.none", .{});
    return s;
}

test "box blur is an even average, and surface blur keeps hard edges" {
    var s = try halves(40, 20);
    defer s.deinit();
    try run(&s, "filter.box_blur", .{ .layer = 1, .settings = .{ .radius = 2 } });
    // Five pixels count the same, so the edge becomes a straight ramp.
    for ([_]u8{ 0, 51, 102, 153, 204, 255 }, 17..) |v, x| try t.expectEqual([4]u8{ v, v, v, 255 }, try pixel(&s, @intCast(x), 10));
    try s.undo();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 8, .seed = 2 } });
    const noisy = try image(&s);
    defer gpa.free(noisy);
    try run(&s, "filter.surface_blur", .{ .layer = 1, .settings = .{ .radius = 5, .threshold = 40 } });
    const calm = try image(&s);
    defer gpa.free(calm);
    // The noise falls on both sides, and the step between them stays.
    try t.expect(roughness(calm, 40, 0, 19) < roughness(noisy, 40, 0, 19) / 2);
    try t.expect(roughness(calm, 40, 20, 39) < roughness(noisy, 40, 20, 39) / 2);
    try t.expect(calm[(10 * 40 + 19) * 4] < 15 and calm[(10 * 40 + 20) * 4] > 240);
}

/// The average difference between neighbours in the columns from `x0` to `x1`.
fn roughness(px: []const u8, w: usize, x0: usize, x1: usize) f64 {
    var sum: f64 = 0;
    var n: f64 = 0;
    for (0..px.len / 4 / w) |y| for (x0..x1) |x| {
        const i = (y * w + x) * 4;
        sum += @abs(@as(f64, @floatFromInt(px[i])) - @as(f64, @floatFromInt(px[i + 4])));
        n += 1;
    };
    return sum / n;
}

test "radial and zoom blur leave the center sharp" {
    for ([_][]const u8{ "spin", "zoom" }) |way| {
        var s = try new(61, 61, .{ 0, 0, 0 });
        defer s.deinit();
        // A cross of thin lines, and a dot in the middle.
        for ([_][4]i32{ .{ 30, 30, 1, 1 }, .{ 50, 30, 3, 1 }, .{ 30, 50, 1, 3 } }) |r| {
            try run(&s, "select.rectangle", .{ .x = r[0], .y = r[1], .width = r[2], .height = r[3] });
            try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 255, 255 } });
        }
        try run(&s, "select.none", .{});
        try run(&s, "filter.radial_blur", .{ .layer = 1, .settings = .{ .way = way, .amount = 30 } });
        try t.expect((try pixel(&s, 30, 30))[0] >= 250);
        // Far from it, a spin smears around, and a zoom smears outward.
        const along = (try pixel(&s, 51, 33))[0];
        const out = (try pixel(&s, 55, 30))[0];
        if (way[0] == 's') try t.expect(along > 20 and out == 0) else try t.expect(along == 0 and out > 20);
        // One color stays.
        try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 7, 130, 201 } });
        try run(&s, "filter.radial_blur", .{ .layer = 1, .settings = .{ .way = way, .amount = 100, .x = 10, .y = 90 } });
        for ([_][2]i32{ .{ 0, 0 }, .{ 60, 60 }, .{ 20, 41 } }) |q| try t.expectEqual([4]u8{ 7, 130, 201, 255 }, try pixel(&s, q[0], q[1]));
    }
}

test "lens blur turns a dot into a disc" {
    var s = try new(61, 61, .{ 0, 0, 0 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 30, .y = 30, .width = 1, .height = 1 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 255, 255 } });
    try run(&s, "select.none", .{});
    try run(&s, "filter.lens_blur", .{ .layer = 1, .settings = .{ .radius = 8, .glow = 0 } });
    const plain = (try pixel(&s, 30, 30))[0];
    try s.undo();
    try run(&s, "filter.lens_blur", .{ .layer = 1, .settings = .{ .radius = 8, .glow = 100 } });
    // As bright everywhere inside, and nothing outside.
    const inside = (try pixel(&s, 30, 30))[0];
    try t.expect(inside >= 20 and inside > plain * 5);
    for ([_][2]i32{ .{ 37, 30 }, .{ 30, 23 }, .{ 35, 35 }, .{ 25, 26 } }) |q| try t.expectEqual(inside, (try pixel(&s, q[0], q[1]))[0]);
    for ([_][2]i32{ .{ 39, 30 }, .{ 37, 37 }, .{ 30, 21 } }) |q| try t.expectEqual(0, (try pixel(&s, q[0], q[1]))[0]);
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 250, 130, 201 } });
    try run(&s, "filter.lens_blur", .{ .layer = 1, .settings = .{ .radius = 8, .glow = 100 } });
    for ([_][2]i32{ .{ 0, 0 }, .{ 60, 60 }, .{ 20, 41 } }) |q| try t.expectEqual([4]u8{ 250, 130, 201, 255 }, try pixel(&s, q[0], q[1]));
}

test "high pass keeps only edges" {
    var s = try halves(60, 20);
    defer s.deinit();
    try run(&s, "filter.high_pass", .{ .layer = 1, .settings = .{ .radius = 3 } });
    for ([_]i32{ 2, 57 }) |x| try t.expectEqual([4]u8{ 128, 128, 128, 255 }, try pixel(&s, x, 10));
    try t.expect((try pixel(&s, 29, 10))[0] < 60 and (try pixel(&s, 30, 10))[0] > 196);
}

test "reducing noise keeps edges, and color noise goes on its own" {
    var s = try halves(40, 20);
    defer s.deinit();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 8, .gray = false, .seed = 2 } });
    const noisy = try image(&s);
    defer gpa.free(noisy);
    try run(&s, "filter.reduce_noise", .{ .layer = 1, .settings = .{ .strength = 0, .color = 0 } });
    const same = try image(&s);
    defer gpa.free(same);
    for (noisy, same) |a, b| try t.expect(@abs(@as(i32, a) - b) <= 1);
    try run(&s, "filter.reduce_noise", .{ .layer = 1, .settings = .{ .strength = 60, .color = 100 } });
    const calm = try image(&s);
    defer gpa.free(calm);
    try t.expect(roughness(calm, 40, 0, 19) < roughness(noisy, 40, 0, 19) / 2);
    try t.expect(roughness(calm, 40, 20, 39) < roughness(noisy, 40, 20, 39) / 2);
    try t.expect(calm[(10 * 40 + 19) * 4] < 25 and calm[(10 * 40 + 20) * 4] > 230);
    var before: u32 = 0;
    var after: u32 = 0;
    for (0..800) |i| {
        before += @abs(@as(i32, noisy[i * 4]) - noisy[i * 4 + 1]);
        after += @abs(@as(i32, calm[i * 4]) - calm[i * 4 + 1]);
    }
    try t.expect(after < before / 2);
}

test "smart sharpening has no halo above its limit" {
    var s = try new(60, 20, .{ 180, 180, 180 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 30, .height = 20 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 80, 80, 80 } });
    try run(&s, "select.none", .{});
    try run(&s, "filter.gaussian_blur", .{ .layer = 1, .settings = .{ .radius = 1.5 } });
    const soft = try image(&s);
    defer gpa.free(soft);
    for ([_]u8{ 0, 10 }) |halo| {
        try run(&s, "filter.smart_sharpen", .{ .layer = 1, .settings = .{ .radius = 2, .amount = 300, .halo = halo } });
        const sharp = try image(&s);
        defer gpa.free(sharp);
        for (0..1200) |i| try t.expect(sharp[i * 4] >= 80 - halo and sharp[i * 4] <= 180 + halo);
        const at = (10 * 60 + 29) * 4;
        try t.expect(sharp[at + 4] - sharp[at] > (soft[at + 4] - soft[at]) + 10);
        try s.undo();
    }
}

test "a kernel of one's own" {
    var s = try new(20, 20, .{ 90, 120, 30 });
    defer s.deinit();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 50, .gray = false } });
    try run(&s, "layer.set", .{ .id = 1, .opacity = 0.99 });
    const before = try image(&s);
    defer gpa.free(before);
    var w: [25]f32 = @splat(0);
    w[12] = 1;
    try run(&s, "filter.kernel", .{ .layer = 1, .settings = .{ .weights = w } });
    const same = try image(&s);
    defer gpa.free(same);
    try t.expectEqualSlices(u8, before, same);
    // Shifts by two, and then adds and divides.
    w[12] = 0;
    w[14] = 3;
    const from = cur(&s).nodes.items[0].pixels.rgba(12, 9);
    try run(&s, "filter.kernel", .{ .layer = 1, .settings = .{ .weights = w, .divisor = 6, .add = 10 } });
    for (cur(&s).nodes.items[0].pixels.rgba(10, 9)[0..3], from[0..3]) |a, b| try t.expect(@abs(@as(f32, @floatFromInt(a)) - 10 - @as(f32, @floatFromInt(b)) / 2) <= 0.51);
    try t.expectError(error.InvalidParams, run(&s, "filter.kernel", .{ .layer = 1, .settings = .{ .weights = w, .divisor = 0 } }));
}

/// The largest difference between two images.
fn furthest(a: []const u8, b: []const u8) u32 {
    var worst: u32 = 0;
    for (a, b) |p, q| worst = @max(worst, @abs(@as(i32, p) - q));
    return worst;
}

test "clouds repeat exactly by seed, and fill empty layers" {
    var s = try new(90, 70, null);
    defer s.deinit();
    var last: ?[]u8 = null;
    defer if (last) |l| gpa.free(l);
    for ([_][]const u8{ "clouds", "ridges", "grain" }) |kind| {
        const settings = .{ .kind = kind, .size = 20, .seed = 7, .from = .{ 0, 0, 80 }, .to = .{ 255, 200, 90 } };
        try run(&s, "filter.texture", .{ .layer = 1, .settings = settings });
        const a = try image(&s);
        try s.undo();
        try run(&s, "filter.texture", .{ .layer = 1, .settings = settings });
        const b = try image(&s);
        defer gpa.free(b);
        try t.expectEqualSlices(u8, a, b);
        if (last) |l| {
            try t.expect(furthest(l, a) > 50);
            gpa.free(l);
        }
        last = a;
        var lo: u8 = 255;
        var hi: u8 = 0;
        for (0..90 * 70) |i| {
            lo = @min(lo, a[i * 4]);
            hi = @max(hi, a[i * 4]);
            try t.expect(a[i * 4 + 3] == 255 and a[i * 4 + 2] >= 80 and a[i * 4 + 2] <= 90);
        }
        try t.expect(hi - lo > 100);
        try s.undo();
    }
    // A moved layer gets the same picture, because it belongs to the document.
    const plain = .{ .size = 20, .seed = 7, .from = .{ 0, 0, 80 }, .to = .{ 255, 200, 90 }, .kind = "grain" };
    try run(&s, "layer.move", .{ .id = 1, .dx = 33, .dy = -20 });
    try run(&s, "filter.texture", .{ .layer = 1, .settings = plain });
    const moved = try image(&s);
    defer gpa.free(moved);
    try t.expectEqualSlices(u8, last.?, moved);
}

test "an offset wraps around, and a full turn is exact" {
    var s = try new(70, 50, .{ 90, 120, 30 });
    defer s.deinit();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 80, .gray = false } });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "filter.offset", .{ .layer = 1, .settings = .{ .x = 70, .y = -100 } });
    const turned = try image(&s);
    defer gpa.free(turned);
    try t.expectEqualSlices(u8, before, turned);
    try run(&s, "filter.offset", .{ .layer = 1, .settings = .{ .x = 10, .y = -5 } });
    for ([_][4]i32{ .{ 10, 0, 0, 5 }, .{ 0, 0, 60, 5 }, .{ 69, 49, 59, 4 } }) |q| {
        const i: usize = @intCast((q[3] * 70 + q[2]) * 4);
        try t.expectEqual(before[i..][0..4].*, try pixel(&s, q[0], q[1]));
    }
    // A small layer wraps at the edge of the canvas.
    var p = try new(40, 40, null);
    defer p.deinit();
    try run(&p, "select.rectangle", .{ .x = 30, .y = 0, .width = 10, .height = 10 });
    try run(&p, "paint.fill", .{ .layer = 1, .color = .{ 255, 0, 0 } });
    try run(&p, "select.none", .{});
    try run(&p, "filter.offset", .{ .layer = 1, .settings = .{ .x = 5, .y = 0 } });
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&p, 2, 5));
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&p, 37, 5));
    try t.expectEqual(0, (try pixel(&p, 20, 5))[3]);
}

test "bending filters change nothing at zero strength" {
    var s = try new(70, 50, .{ 90, 120, 30 });
    defer s.deinit();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 80, .gray = false } });
    const before = try image(&s);
    defer gpa.free(before);
    inline for (.{
        .{ "filter.twirl", .{ .angle = 0 }, .{ .angle = 120 } },
        .{ "filter.pinch", .{ .amount = 0 }, .{ .amount = 60 } },
        .{ "filter.pinch", .{ .amount = 0 }, .{ .amount = -60 } },
        .{ "filter.spherize", .{ .amount = 0 }, .{ .amount = 80 } },
        .{ "filter.spherize", .{ .amount = 0 }, .{ .amount = -80 } },
        .{ "filter.wave", .{ .height = 0 }, .{ .height = 6, .length = 20 } },
        .{ "filter.ripple", .{ .height = 0 }, .{ .height = 6, .length = 20 } },
        .{ "filter.lens", .{ .bend = 0, .vignette = 0 }, .{ .bend = 60 } },
        .{ "filter.lens", .{ .bend = 0, .vignette = 0 }, .{ .bend = -60 } },
        .{ "filter.lens", .{ .bend = 0, .vignette = 0 }, .{ .vignette = 60 } },
    }) |f| {
        try run(&s, f[0], .{ .layer = 1, .settings = f[1] });
        const same = try image(&s);
        defer gpa.free(same);
        try t.expectEqualSlices(u8, before, same);
        try s.undo();
        try run(&s, f[0], .{ .layer = 1, .settings = f[2] });
        const other = try image(&s);
        defer gpa.free(other);
        try t.expect(furthest(before, other) > 40);
        try s.undo();
    }
}

test "bending moves pixels where they should go" {
    var s = try new(101, 101, .{ 0, 0, 0 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 40, .y = 40, .width = 21, .height = 21 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 255, 255 } });
    try run(&s, "select.none", .{});
    // A square of 21 pixels shrinks or grows.
    inline for (.{ .{ "filter.pinch", .{ .amount = 70 }, true }, .{ "filter.pinch", .{ .amount = -70 }, false }, .{ "filter.spherize", .{ .amount = 100 }, false }, .{ "filter.spherize", .{ .amount = -100 }, true } }) |f| {
        try run(&s, f[0], .{ .layer = 1, .settings = f[1] });
        try t.expectEqual(255, (try pixel(&s, 50, 50))[0]);
        try t.expectEqual(@as(u8, if (f[2]) 0 else 255), (try pixel(&s, if (f[2]) 41 else 38, 50))[0]);
        try t.expectEqual(0, (try pixel(&s, 2, 50))[0]);
        try s.undo();
    }
    // Corners get darker, and the middle stays.
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 200, 200, 200 } });
    try run(&s, "filter.lens", .{ .layer = 1, .settings = .{ .vignette = 50 } });
    try t.expectEqual(200, (try pixel(&s, 50, 50))[0]);
    try t.expect((try pixel(&s, 0, 0))[0] < 110);
}

test "polar coordinates there and back" {
    var s = try new(200, 160, .{ 0, 0, 0 });
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 20, 60, 200 } }, .from = .{ 0, 0 }, .to = .{ 0, 160 }, .end = .{ 240, 160, 40 } });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "filter.polar", .{ .layer = 1, .settings = .{ .way = "wrap" } });
    // The top row is now the middle, and the bottom row the outside.
    try t.expect((try pixel(&s, 100, 80))[0] < 30 and (try pixel(&s, 1, 80))[0] > 225);
    try run(&s, "filter.polar", .{ .layer = 1, .settings = .{ .way = "unwrap" } });
    const after = try image(&s);
    defer gpa.free(after);
    try t.expect(furthest(before, after) <= 12);
}

test "halftones and dithering keep the mean lightness" {
    for ([_]u8{ 40, 100, 128, 200 }) |v| {
        var s = try new(120, 120, .{ v, v, v });
        defer s.deinit();
        inline for (.{ .{ "filter.halftone", .{ .size = 8, .angle = 30 } }, .{ "filter.dither", .{ .levels = 2 } }, .{ "filter.dither", .{ .levels = 4, .way = "noise" } } }) |f| {
            try run(&s, f[0], .{ .layer = 1, .settings = f[1] });
            const px = try image(&s);
            defer gpa.free(px);
            try t.expectApproxEqAbs(@as(f64, @floatFromInt(v)), meanAndSpread(px)[0][0], 4);
            try t.expect(meanAndSpread(px)[1][0] > 20);
            try s.undo();
        }
    }
    var s = try new(30, 30, .{ 0, 128, 255 });
    defer s.deinit();
    try run(&s, "filter.dither", .{ .layer = 1, .settings = .{ .levels = 3 } });
    for (0..900) |i| {
        const c = try pixel(&s, @intCast(i % 30), @intCast(i / 30));
        try t.expect(c[0] == 0 and (c[1] == 128 or c[1] == 255 or c[1] == 0) and c[2] == 255);
    }
}

test "oil and drawn edges leave flat areas alone" {
    inline for (.{ .{ "filter.oil", .{ .radius = 3 } }, .{ "filter.drawn_edges", .{ .radius = 2, .strength = 80 } } }) |f| {
        var s = try halves(60, 30);
        defer s.deinit();
        try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 30, .height = 30 });
        try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 180, 90, 33 } });
        try run(&s, "select.rectangle", .{ .x = 15, .y = 15, .width = 1, .height = 1 });
        try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 0, 200, 0 } });
        try run(&s, "select.none", .{});
        try run(&s, f[0], .{ .layer = 1, .settings = f[1] });
        try t.expectEqual([4]u8{ 180, 90, 33, 255 }, try pixel(&s, 5, 15));
        try t.expectEqual([4]u8{ 255, 255, 255, 255 }, try pixel(&s, 50, 15));
        // A single pixel goes, or an edge gets a dark line.
        if (f[0][7] == 'o') try t.expectEqual([4]u8{ 180, 90, 33, 255 }, try pixel(&s, 15, 15)) else try t.expect((try pixel(&s, 30, 5))[0] < 150);
    }
}

const Kept = @import("kept.zig").Kept;
const Filter = @import("filter.zig").Filter;

/// A document with noise in the middle of a transparent layer, away from the edges.
fn speckled(w: i32, h: i32) !Session {
    var s = try new(w, h, null);
    errdefer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 30, .y = 40, .width = w - 90, .height = h - 80 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 90, 140, 40 } });
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 60, .gray = false } });
    try run(&s, "select.none", .{});
    return s;
}

fn keep(s: *Session, filters: []const Kept) !void {
    try run(s, "layer.set_filters", .{ .id = 1, .filters = filters });
}

/// The stored pixels of the first layer.
fn stored(s: *Session) ![]u8 {
    const d = cur(s);
    const out = try gpa.alloc(u8, @intCast(d.w * d.h * 4));
    d.nodes.items[0].pixels.read(d.canvas(), out);
    return out;
}

/// What is on screen has to equal what comes out when everything is drawn from the start.
fn expectFresh(s: *Session) !void {
    const file = try format.save(gpa, cur(s), .raw);
    defer gpa.free(file);
    var d = try format.load(gpa, file);
    defer d.deinit(gpa);
    const n: usize = @intCast(d.w * d.h * 4);
    const a = try gpa.alloc(u8, n);
    defer gpa.free(a);
    const b = try gpa.alloc(u8, n);
    defer gpa.free(b);
    try composite.render(gpa, cur(s), d.canvas(), a);
    try composite.render(gpa, &d, d.canvas(), b);
    try t.expectEqualSlices(u8, b, a);
}

test "kept filters look like applied ones, and stored pixels never change" {
    inline for ([_]Filter{
        .{ .gaussian_blur = .{ .radius = 5 } },
        .{ .motion_blur = .{ .distance = 14, .angle = 30 } },
        .{ .median = .{ .radius = 2 } },
        .{ .smart_sharpen = .{ .radius = 0.3 } },
        .{ .find_edges = .{} },
        .{ .twirl = .{ .angle = 70 } },
        .{ .wave = .{ .height = 9 } },
        .{ .offset = .{ .x = 33, .y = 12 } },
        .{ .texture = .{ .size = 40, .from = .{ 9, 0, 0 } } },
        .{ .oil = .{} },
    }) |f| {
        var s = try speckled(300, 280);
        defer s.deinit();
        const before = try stored(&s);
        defer gpa.free(before);
        try run(&s, "filter." ++ @tagName(f), .{ .layer = 1, .settings = @field(f, @tagName(f)) });
        const applied = try image(&s);
        defer gpa.free(applied);
        try s.undo();
        try keep(&s, &.{.{ .filter = f }});
        const kept = try image(&s);
        defer gpa.free(kept);
        try t.expectEqualSlices(u8, applied, kept);
        const after = try stored(&s);
        defer gpa.free(after);
        try t.expectEqualSlices(u8, before, after);
        // Making them permanent keeps the look.
        try run(&s, "layer.apply_filters", .{ .id = 1 });
        const baked = try image(&s);
        defer gpa.free(baked);
        try t.expectEqualSlices(u8, applied, baked);
        try t.expectEqual(0, cur(&s).nodes.items[0].filters.len);
    }
}

test "the order of kept filters counts, and each can be turned off" {
    var s = try speckled(200, 200);
    defer s.deinit();
    const plain = try image(&s);
    defer gpa.free(plain);
    const a: Kept = .{ .filter = .{ .pixelate = .{ .size = 9 } } };
    const b: Kept = .{ .filter = .{ .gaussian_blur = .{ .radius = 6 } } };
    try keep(&s, &.{ a, b });
    const ab = try image(&s);
    defer gpa.free(ab);
    try keep(&s, &.{ b, a });
    const ba = try image(&s);
    defer gpa.free(ba);
    try t.expect(furthest(ab, ba) > 5);
    try expectFresh(&s);
    var off = a;
    off.on = false;
    try keep(&s, &.{ off, b });
    try expectFresh(&s);
    const only = try image(&s);
    defer gpa.free(only);
    try keep(&s, &.{b});
    const alone = try image(&s);
    defer gpa.free(alone);
    try t.expectEqualSlices(u8, only, alone);
    try keep(&s, &.{});
    const none = try image(&s);
    defer gpa.free(none);
    try t.expectEqualSlices(u8, plain, none);
    const many: [17]Kept = @splat(b);
    try t.expectError(error.TooManyFilters, keep(&s, &many));
    try keep(&s, many[0..15]);
    try run(&s, "layer.add_filter", .{ .id = 1, .filter = a.filter });
    try t.expectEqual(a, cur(&s).nodes.items[0].filters[15]);
    try t.expectError(error.TooManyFilters, run(&s, "layer.add_filter", .{ .id = 1, .filter = a.filter }));
    try t.expectError(error.InvalidParams, keep(&s, &.{.{ .filter = .{ .median = .{ .radius = 900 } } }}));
}

test "a filter mask limits kept filters, and starts from the selection" {
    var s = try speckled(300, 200);
    defer s.deinit();
    const plain = try image(&s);
    defer gpa.free(plain);
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 100, .height = 200 });
    const blur: Kept = .{ .filter = .{ .gaussian_blur = .{ .radius = 6 } } };
    try keep(&s, &.{blur});
    try run(&s, "select.none", .{});
    const half = try image(&s);
    defer gpa.free(half);
    try t.expectEqualSlices(u8, plain[150 * 4 ..][0 .. 100 * 4], half[150 * 4 ..][0 .. 100 * 4]);
    try t.expect(furthest(plain, half) > 10);
    // Painting on the mask.
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .target = "filter_mask", .color = .{ 255, 255, 255 }, .size = 40, .hardness = 1 }, .points = .{ .{ 180, 100, 1 }, .{ 200, 100, 1 } } });
    try expectFresh(&s);
    const more = try image(&s);
    defer gpa.free(more);
    try t.expect(furthest(half, more) > 10);
    try run(&s, "layer.delete_filter_mask", .{ .id = 1 });
    try expectFresh(&s);
    try t.expectError(error.NoMask, run(&s, "layer.delete_filter_mask", .{ .id = 1 }));
    try run(&s, "layer.add_filter_mask", .{ .id = 1 });
    try expectFresh(&s);
    try t.expectError(error.InvalidParams, run(&s, "layer.add_filter_mask", .{ .id = 1 }));
}

test "painting on a filtered layer draws only what changed, with the same result" {
    inline for ([_][]const Kept{
        &.{.{ .filter = .{ .gaussian_blur = .{ .radius = 4 } } }},
        &.{ .{ .filter = .{ .median = .{ .radius = 2 } } }, .{ .filter = .{ .motion_blur = .{ .distance = 12 } } }, .{ .filter = .{ .smart_sharpen = .{ .radius = 0.2 } } } },
        &.{ .{ .filter = .{ .pixelate = .{ .size = 13 } } }, .{ .filter = .{ .lens_blur = .{ .radius = 5 } } } },
        &.{ .{ .filter = .{ .twirl = .{} } }, .{ .filter = .{ .emboss = .{} } } },
        &.{ .{ .filter = .{ .wave = .{} } }, .{ .filter = .{ .drawn_edges = .{} } } },
        &.{.{ .filter = .{ .surface_blur = .{ .radius = 30 } } }},
    }) |filters| for ([_]bool{ false, true }) |full| {
        var s = if (full) try new(600, 300, .{ 90, 120, 200 }) else try speckled(600, 300);
        defer s.deinit();
        try keep(&s, filters);
        const drawn = cur(&s).nodes.items[0].result.?.plane().tiles.count();
        try s.beginStroke(.{ .layer = 1, .size = 14, .hardness = 0.5, .color = .{ 255, 0, 0 } });
        for ([_]f32{ 60, 75, 90, 110 }) |x| {
            try s.strokePoint(x, 80, 1);
            const d = try s.visible();
            var px: [4]u8 = undefined;
            try composite.render(gpa, d, .{ .x = @intFromFloat(x), .y = 80, .w = 1, .h = 1 }, &px);
        }
        try s.endStroke();
        try t.expect(drawn > 0);
        try expectFresh(&s);
        try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .erase = true, .size = 30 }, .points = .{ .{ 590, 10, 1 }, .{ 540, 290, 1 }, .{ 31, 41, 1 } } });
        try expectFresh(&s);
        try s.undo();
        try expectFresh(&s);
    };
    // Tiles that a dab does not reach stay as they are.
    var s = try new(1200, 600, .{ 90, 120, 200 });
    defer s.deinit();
    try keep(&s, &.{.{ .filter = .{ .gaussian_blur = .{ .radius = 4 } } }});
    const far = cur(&s).nodes.items[0].result.?.plane().tiles.get(.{ .x = 3, .y = 1 }).?.gen;
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1 }, .points = .{.{ 100, 100, 1 }} });
    try t.expectEqual(far, cur(&s).nodes.items[0].result.?.plane().tiles.get(.{ .x = 3, .y = 1 }).?.gen);
}

test "kept filters follow the layer, its styles, and copies of it" {
    var s = try speckled(300, 280);
    defer s.deinit();
    try keep(&s, &.{ .{ .filter = .{ .gaussian_blur = .{ .radius = 5 } } }, .{ .filter = .{ .halftone = .{} } } });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "layer.move", .{ .id = 1, .dx = 11, .dy = -7 });
    try expectFresh(&s);
    for ([_][2]i32{ .{ 100, 100 }, .{ 29, 60 } }) |q| {
        const i: usize = @intCast((q[1] * 300 + q[0]) * 4);
        try t.expectEqual(before[i..][0..4].*, try pixel(&s, q[0] + 11, q[1] - 7));
    }
    try run(&s, "layer.set_style", .{ .id = 1, .style = .{ .shadow = .{ .size = 6 }, .overlay = .{ .opacity = 0.5 } } });
    try expectFresh(&s);
    try run(&s, "layer.duplicate", .{ .id = 1 });
    try run(&s, "document.resize_image", .{ .width = 150, .height = 140 });
    try expectFresh(&s);
    try run(&s, "document.resize_canvas", .{ .width = 90, .height = 60 });
    try expectFresh(&s);
    const seen = try image(&s);
    defer gpa.free(seen);
    try run(&s, "document.flatten", .{});
    const flat = try image(&s);
    defer gpa.free(flat);
    try t.expect(furthest(seen, flat) <= 1);
}

test "kept filters are saved, and damaged ones are refused" {
    var s = try speckled(300, 280);
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 50, .y = 50, .width = 80, .height = 90 });
    try keep(&s, &.{ .{ .filter = .{ .texture = .{ .kind = .grain, .from = .{ 1, 2, 3 }, .to = .{ 65, 66, 67 } } } }, .{ .filter = .{ .kernel = .{ .divisor = 2 } }, .on = false }, .{ .filter = .{ .median = .{} } } });
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    var d = try format.load(gpa, file);
    defer d.deinit(gpa);
    const a = &cur(&s).nodes.items[0];
    const b = &d.nodes.items[0];
    try t.expectEqual(3, b.filters.len);
    for (a.filters, b.filters) |x, y| try t.expect(std.meta.eql(x, y));
    try t.expect(b.filter_mask != null and b.result != null);
    try expectFresh(&s);
    d.nodes.items[0].filters[0].filter.texture.size = -4;
    const bad = try format.save(gpa, &d, .compressed);
    defer gpa.free(bad);
    try t.expectError(error.BadFile, format.load(gpa, bad));
}

/// Strokes with these settings on a white document, as an image.
fn stroked(w: i32, h: i32, brush: anytype, points: []const [3]f32) ![]u8 {
    var s = try new(w, h, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "paint.stroke", .{ .brush = brush, .points = points });
    return image(&s);
}

/// The smallest area that holds everything darker than the middle.
fn darkArea(px: []const u8, w: usize) ?tile.Rect {
    var lo: [2]usize = @splat(1 << 20);
    var hi: [2]usize = @splat(0);
    for (0..px.len / 4) |i| if (px[i * 4] < 128) {
        lo = .{ @min(lo[0], i % w), @min(lo[1], i / w) };
        hi = .{ @max(hi[0], i % w + 1), @max(hi[1], i / w + 1) };
    };
    if (hi[0] == 0) return null;
    return .{ .x = @intCast(lo[0]), .y = @intCast(lo[1]), .w = @intCast(hi[0] - lo[0]), .h = @intCast(hi[1] - lo[1]) };
}

fn darkCount(px: []const u8) usize {
    var n: usize = 0;
    for (0..px.len / 4) |i| n += @intFromBool(px[i * 4] < 128);
    return n;
}

test "a flat tip is flat, and turns" {
    const middle = [_][3]f32{.{ 50, 50, 1 }};
    const flat = try stroked(100, 100, .{ .layer = 1, .size = 60, .hardness = 1, .roundness = 0.2 }, &middle);
    defer gpa.free(flat);
    const a = darkArea(flat, 100).?;
    try t.expect(a.w >= 58 and a.w <= 62 and a.h >= 11 and a.h <= 14);
    const up = try stroked(100, 100, .{ .layer = 1, .size = 60, .hardness = 1, .roundness = 0.2, .angle = 90 }, &middle);
    defer gpa.free(up);
    const b = darkArea(up, 100).?;
    try t.expect(b.h >= 58 and b.h <= 62 and b.w >= 11 and b.w <= 14);
    // Angles turn counterclockwise, so this one rises to the right.
    const slope = try stroked(100, 100, .{ .layer = 1, .size = 60, .hardness = 1, .roundness = 0.2, .angle = 45 }, &middle);
    defer gpa.free(slope);
    try t.expect(slope[(35 * 100 + 65) * 4] < 50 and slope[(35 * 100 + 35) * 4] > 200);
}

test "wide spacing leaves gaps" {
    const px = try stroked(200, 40, .{ .layer = 1, .size = 10, .hardness = 1, .spacing = 2 }, &.{ .{ 20, 20, 1 }, .{ 180, 20, 1 } });
    defer gpa.free(px);
    var changes: usize = 0;
    for (1..200) |x| changes += @intFromBool((px[(20 * 200 + x) * 4] < 128) != (px[(20 * 200 + x - 1) * 4] < 128));
    try t.expectEqual(18, changes);
    var s = try new(20, 20, null);
    defer s.deinit();
    inline for (.{ .{ .spacing = 0 }, .{ .roundness = 0 }, .{ .angle = 999 }, .{ .scatter = -1 }, .{ .vary = 2 }, .{ .flow = 0 }, .{ .smooth = 2 }, .{ .tip = 77 } }) |b| {
        const Brush = @import("paint.zig").Brush;
        var brush: Brush = .{ .layer = 1 };
        inline for (std.meta.fields(@TypeOf(b))) |f| @field(brush, f.name) = @field(b, f.name);
        try t.expectError(error.InvalidParams, run(&s, "paint.stroke", .{ .brush = brush, .points = .{.{ 1, 1, 1 }} }));
    }
}

test "scatter and size variation repeat exactly by seed" {
    const line = [_][3]f32{ .{ 30, 60, 1 }, .{ 270, 60, 1 } };
    const a = try stroked(300, 120, .{ .layer = 1, .size = 14, .spacing = 0.7, .scatter = 2, .vary = 0.8, .seed = 5 }, &line);
    defer gpa.free(a);
    // The same path in more points leaves the same marks.
    const b = try stroked(300, 120, .{ .layer = 1, .size = 14, .spacing = 0.7, .scatter = 2, .vary = 0.8, .seed = 5 }, &line);
    defer gpa.free(b);
    try t.expectEqualSlices(u8, a, b);
    const c = try stroked(300, 120, .{ .layer = 1, .size = 14, .spacing = 0.7, .scatter = 2, .vary = 0.8, .seed = 6 }, &line);
    defer gpa.free(c);
    try t.expect(!std.mem.eql(u8, a, c));
    try t.expect(darkArea(a, 300).?.h > 30);
}

test "a stamp equals the selection it was made from" {
    var s = try new(64, 48, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 0, 0, 0 } }, .from = .{ 0, 0 }, .to = .{ 64, 48 }, .end = .{ 255, 255, 255 } });
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 40 } });
    const from = try image(&s);
    defer gpa.free(from);
    const tips = @import("tips.zig");
    defer tips.clear(gpa);
    try run(&s, "select.rectangle", .{ .x = 10, .y = 8, .width = 41, .height = 30 });
    const id = try tips.fromDocument(gpa, .tip, cur(&s));
    try t.expectEqual(id, try tips.fromDocument(gpa, .tip, cur(&s)));
    const px = try stroked(64, 48, .{ .layer = 1, .size = 41, .tip = id }, &.{.{ 30.5, 23, 1 }});
    defer gpa.free(px);
    for (0..48) |y| for (0..64) |x| {
        const i = (y * 64 + x) * 4;
        const inside = x >= 10 and x < 51 and y >= 8 and y < 38;
        try t.expectApproxEqAbs(@as(f32, @floatFromInt(if (inside) from[i] else 255)), @as(f32, @floatFromInt(px[i])), 1);
    };
    // Half as large, and turned, it covers a quarter of that.
    const half = try stroked(64, 48, .{ .layer = 1, .size = 20.5, .tip = id, .angle = 90 }, &.{.{ 30, 23, 1 }});
    defer gpa.free(half);
    var a: f64 = 0;
    var b: f64 = 0;
    for (0..64 * 48) |i| {
        a += 255 - @as(f64, @floatFromInt(px[i * 4]));
        b += 255 - @as(f64, @floatFromInt(half[i * 4]));
    }
    try t.expectApproxEqRel(a / 4, b, 0.05);
    try run(&s, "document.create", .{ .width = 5, .height = 5 });
    try t.expectError(error.Empty, tips.fromDocument(gpa, .tip, cur(&s)));
}

test "flow builds up, and opacity stays the limit" {
    const line = [_][3]f32{ .{ 20, 20, 1 }, .{ 80, 20, 1 } };
    const once = try stroked(100, 40, .{ .layer = 1, .size = 20, .hardness = 1, .flow = 0.05, .opacity = 0.5 }, &line);
    defer gpa.free(once);
    const back = try stroked(100, 40, .{ .layer = 1, .size = 20, .hardness = 1, .flow = 0.05, .opacity = 0.5 }, &(line ++ line ++ line ++ line ++ line));
    defer gpa.free(back);
    const i = (20 * 100 + 50) * 4;
    try t.expect(once[i] > 150 and once[i] < 230 and back[i] < once[i]);
    for (back) |v| try t.expect(v >= 127);
    // Held still, an airbrush keeps going.
    const still = [_][3]f32{.{ 50, 20, 1 }} ** 200;
    const spray = try stroked(100, 40, .{ .layer = 1, .size = 20, .hardness = 1, .flow = 0.05, .opacity = 0.5, .airbrush = true }, &still);
    defer gpa.free(spray);
    try t.expect(spray[i] >= 127 and spray[i] <= 128);
    const brush = try stroked(100, 40, .{ .layer = 1, .size = 20, .hardness = 1, .flow = 0.05, .opacity = 0.5 }, &still);
    defer gpa.free(brush);
    try t.expect(brush[i] > 240);
}

test "a smoothed stroke is calmer and ends at the pointer" {
    var points: [41][3]f32 = undefined;
    for (&points, 0..) |*p, i| p.* = .{ 20 + @as(f32, @floatFromInt(i)) * 4, if (i == 40) 50 else if (i % 2 == 0) 35 else 65, 1 };
    const raw = try stroked(200, 100, .{ .layer = 1, .size = 4, .hardness = 1 }, &points);
    defer gpa.free(raw);
    const calm = try stroked(200, 100, .{ .layer = 1, .size = 4, .hardness = 1, .smooth = 0.8 }, &points);
    defer gpa.free(calm);
    // The way there swings less, and the last point is reached.
    var swing: [2]i32 = .{ 0, 0 };
    for ([2][]const u8{ raw, calm }, 0..) |px, k| {
        var lo: i32 = 100;
        var hi: i32 = 0;
        for (0..100) |y| for (90..110) |x| if (px[(y * 200 + x) * 4] < 128) {
            lo = @min(lo, @as(i32, @intCast(y)));
            hi = @max(hi, @as(i32, @intCast(y)));
        };
        swing[k] = hi - lo;
        try t.expect(px[(50 * 200 + 180) * 4] < 60);
    }
    try t.expect(swing[1] * 2 < swing[0]);
}

test "both halves of a symmetric stroke are equal" {
    const w = 121;
    const h = 90;
    const path = [_][3]f32{ .{ 13.3, 20.7, 1 }, .{ 44.1, 61.9, 0.6 }, .{ 70.2, 30.3, 1 } };
    const brush = .{ .layer = 1, .size = 17, .hardness = 0.4, .roundness = 0.4, .angle = 25, .scatter = 0.5, .vary = 0.5, .seed = 3, .pressure_size = true };
    const Case = struct { mirror: []const u8, x: bool, y: bool };
    for ([_]Case{ .{ .mirror = "across", .x = true, .y = false }, .{ .mirror = "down", .x = false, .y = true }, .{ .mirror = "both", .x = true, .y = true } }) |c| {
        const px = try stroked(w, h, .{ .layer = brush.layer, .size = brush.size, .hardness = brush.hardness, .roundness = brush.roundness, .angle = brush.angle, .scatter = brush.scatter, .vary = brush.vary, .seed = brush.seed, .pressure_size = true, .mirror = c.mirror, .center = .{ 60.5, 45 } }, &path);
        defer gpa.free(px);
        try t.expect(darkCount(px) > 100);
        for (0..h) |y| for (0..w) |x| {
            const v = px[(y * w + x) * 4];
            if (c.x) try t.expectEqual(v, px[(y * w + w - 1 - x) * 4]);
            if (c.y) try t.expectEqual(v, px[((h - 1 - y) * w + x) * 4]);
        };
    }
    // Hard pixels of every size, also for points exactly between two of them.
    for ([_]f32{ 1, 4, 5 }) |size| {
        const hard = try stroked(100, 60, .{ .layer = 1, .size = size, .pencil = true, .mirror = "both", .center = .{ 50, 30 } }, &.{ .{ 10, 10, 1 }, .{ 25.5, 18, 1 }, .{ 31, 22.5, 1 } });
        defer gpa.free(hard);
        for (0..60) |y| for (0..100) |x| {
            try t.expectEqual(hard[(y * 100 + x) * 4], hard[(y * 100 + 99 - x) * 4]);
            try t.expectEqual(hard[(y * 100 + x) * 4], hard[((59 - y) * 100 + x) * 4]);
        };
    }
    // Four turns around the middle of a square.
    const px = try stroked(100, 100, .{ .layer = 1, .size = 9, .mirror = "turn", .turns = 4, .center = .{ 50, 50 } }, &path);
    defer gpa.free(px);
    for (0..100) |y| for (0..100) |x|
        try t.expectApproxEqAbs(@as(f32, @floatFromInt(px[(y * 100 + x) * 4])), @as(f32, @floatFromInt(px[(x * 100 + 99 - y) * 4])), 2);
}

test "a pencil has no soft edge, and one pixel is one pixel" {
    const path = [_][3]f32{ .{ 10.2, 12.9, 1 }, .{ 80.6, 44.1, 0.3 } };
    for ([_]f32{ 1, 2, 7, 20 }) |size| {
        const px = try stroked(100, 60, .{ .layer = 1, .size = size, .hardness = 0, .pencil = true }, &path);
        defer gpa.free(px);
        for (0..100 * 60) |i| try t.expect(px[i * 4] == 0 or px[i * 4] == 255);
        const single = try stroked(100, 60, .{ .layer = 1, .size = size, .pencil = true }, path[0..1]);
        defer gpa.free(single);
        const a = darkArea(single, 100).?;
        try t.expectEqual(@as(i32, @intFromFloat(size)), a.w);
        try t.expectEqual(a.w, a.h);
        if (size == 1) try t.expect(a.x == 10 and a.y == 12 and darkCount(px) >= 70 and darkCount(px) <= 110);
    }
}

test "smudging leaves flat color alone, and drags edges along" {
    var s = try halves(120, 60);
    defer s.deinit();
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 93, 171, 14 }, .opacity = 0.5 });
    const before = try image(&s);
    defer gpa.free(before);
    const brush = .{ .layer = 1, .effect = "smudge", .size = 20, .hardness = 0.5, .opacity = 0.8 };
    try run(&s, "paint.stroke", .{ .brush = brush, .points = .{ .{ 12, 30, 1 }, .{ 40, 34, 1 } } });
    const flat = try image(&s);
    defer gpa.free(flat);
    try t.expectEqualSlices(u8, before, flat);
    // The left half is dark, and is pulled into the light one.
    try run(&s, "paint.stroke", .{ .brush = brush, .points = .{ .{ 45, 30, 1 }, .{ 90, 30, 1 } } });
    try t.expect((try pixel(&s, 70, 30))[0] + 20 < before[(30 * 120 + 70) * 4]);
    try t.expectEqual(before[(5 * 120 + 70) * 4 ..][0..4].*, try pixel(&s, 70, 5));
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 50, .height = 60 });
    const kept_ = try image(&s);
    defer gpa.free(kept_);
    try run(&s, "paint.stroke", .{ .brush = brush, .points = .{ .{ 45, 10, 1 }, .{ 90, 10, 1 } } });
    try t.expectEqual(kept_[(10 * 120 + 70) * 4 ..][0..4].*, try pixel(&s, 70, 10));
}

test "replacing a color keeps the lightness" {
    var s = try new(100, 40, .{ 0, 0, 0 });
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 40, 40, 90 } }, .from = .{ 0, 0 }, .to = .{ 100, 0 }, .end = .{ 210, 190, 160 } });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .effect = "recolor", .size = 60, .hardness = 1, .color = .{ 220, 30, 60 } }, .points = .{ .{ 0, 20, 1 }, .{ 100, 20, 1 } } });
    for (10..90) |x| {
        const a = before[(20 * 100 + x) * 4 ..][0..3].*;
        const b = try pixel(&s, @intCast(x), 20);
        var light: [2]f32 = @splat(0);
        for ([_]f32{ 0.3, 0.59, 0.11 }, 0..) |k, i| {
            light[0] += k * @as(f32, @floatFromInt(a[i]));
            light[1] += k * @as(f32, @floatFromInt(b[i]));
        }
        try t.expectApproxEqAbs(light[0], light[1], 1.5);
        try t.expect(b[0] > b[1] + 20);
    }
}

test "the history brush brings an earlier state back exactly" {
    var s = try speckled(200, 160);
    defer s.deinit();
    const before = try image(&s);
    defer gpa.free(before);
    const o = try s.open();
    const past = o.entries.items[o.pos].serial;
    try run(&s, "layer.move", .{ .id = 1, .dx = 7, .dy = -4 });
    try run(&s, "layer.move", .{ .id = 1, .dx = -7, .dy = 4 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 1, 2, 3 } });
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .effect = "history", .past = past, .size = 50, .hardness = 1 }, .points = .{ .{ 60, 80, 1 }, .{ 100, 80, 1 } } });
    const after = try image(&s);
    defer gpa.free(after);
    for (60..100) |y| for (60..100) |x| try t.expectEqual(before[(y * 200 + x) * 4 ..][0..4].*, after[(y * 200 + x) * 4 ..][0..4].*);
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, after[0..4].*);
    // The oldest state had an empty layer.
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .effect = "history", .size = 50, .hardness = 1 }, .points = .{.{ 80, 80, 1 }} });
    try t.expectEqual(0, (try pixel(&s, 80, 80))[3]);
    try t.expectError(error.NotThen, run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .effect = "history", .past = 9999 }, .points = .{.{ 80, 80, 1 }} }));
    try run(&s, "layer.add", .{});
    try t.expectError(error.NotThen, run(&s, "paint.stroke", .{ .brush = .{ .layer = 2, .effect = "history" }, .points = .{.{ 80, 80, 1 }} }));
}

test "patterns repeat without a seam, in strokes and fills" {
    const tips = @import("tips.zig");
    defer tips.clear(gpa);
    var s = try speckled(200, 160);
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 40, .y = 50, .width = 23, .height = 17 });
    const id = try tips.fromDocument(gpa, .pattern, cur(&s));
    try run(&s, "select.none", .{});
    const from = try image(&s);
    defer gpa.free(from);
    try run(&s, "layer.add", .{});
    try run(&s, "paint.fill", .{ .layer = 2, .effect = "pattern", .pattern = id });
    const px = try image(&s);
    defer gpa.free(px);
    for (0..160) |y| for (0..200) |x|
        try t.expectEqual(from[((50 + y % 17) * 200 + 40 + x % 23) * 4 ..][0..4].*, px[(y * 200 + x) * 4 ..][0..4].*);
    // A stroke that crosses tiles of the document shows the same pattern.
    try run(&s, "layer.add", .{});
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 3, .effect = "pattern", .pattern = id, .size = 30, .hardness = 1 }, .points = .{ .{ 10, 10, 1 }, .{ 190, 150, 1 } } });
    const same = try image(&s);
    defer gpa.free(same);
    try t.expectEqualSlices(u8, px, same);
    try run(&s, "layer.set", .{ .id = 2, .visible = false });
    try run(&s, "layer.set", .{ .id = 1, .visible = false });
    try t.expectEqual(px[(80 * 200 + 100) * 4 ..][0..4].*, try pixel(&s, 100, 80));
    try t.expectError(error.InvalidParams, run(&s, "paint.fill", .{ .layer = 3, .effect = "pattern", .pattern = 5 }));
}

test "erasing a color leaves other colors" {
    var s = try new(90, 40, .{ 240, 240, 250 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 30, .y = 0, .width = 30, .height = 40 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 180, 40, 30 } });
    try run(&s, "select.none", .{});
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .effect = "remove", .color = .{ 236, 243, 250 }, .tolerance = 20, .size = 40, .hardness = 1 }, .points = .{ .{ 0, 20, 1 }, .{ 90, 20, 1 } } });
    try t.expectEqual(0, (try pixel(&s, 10, 20))[3]);
    try t.expectEqual(0, (try pixel(&s, 75, 20))[3]);
    try t.expectEqual([4]u8{ 180, 40, 30, 255 }, try pixel(&s, 45, 20));
    // A click takes away one connected area.
    var p = try new(90, 40, .{ 240, 240, 250 });
    defer p.deinit();
    try run(&p, "select.rectangle", .{ .x = 30, .y = 0, .width = 30, .height = 40 });
    try run(&p, "paint.fill", .{ .layer = 1, .color = .{ 180, 40, 30 } });
    try run(&p, "select.none", .{});
    try run(&p, "paint.bucket", .{ .brush = .{ .layer = 1, .erase = true }, .x = 5, .y = 5 });
    try t.expectEqual(0, (try pixel(&p, 10, 20))[3]);
    try t.expectEqual(255, (try pixel(&p, 45, 20))[3]);
    try t.expectEqual(255, (try pixel(&p, 75, 20))[3]);
}

fn chosen(s: *Session) ![]u8 {
    return select.dense(gpa, cur(s));
}

/// The part of the area in both, out of the area in either.
fn overlap(a: []const u8, b: []const u8) f64 {
    var both: f64 = 0;
    var either: f64 = 0;
    for (a, b) |x, y| {
        both += @floatFromInt(@min(x, y));
        either += @floatFromInt(@max(x, y));
    }
    return both / either;
}

test "a hue is selected without its neighbors and grays" {
    var s = try new(120, 20, .{ 255, 255, 255 });
    defer s.deinit();
    for ([_][3]u8{ .{ 220, 30, 30 }, .{ 120, 20, 20 }, .{ 230, 200, 20 }, .{ 20, 60, 220 }, .{ 128, 128, 128 } }, 0..) |c, i| {
        try run(&s, "select.rectangle", .{ .x = 20 * i, .y = 0, .width = 20, .height = 20 });
        try run(&s, "paint.fill", .{ .layer = 1, .color = c });
    }
    try run(&s, "select.hue", .{ .hue = 2, .width = 30, .softness = 10 });
    const got = try chosen(&s);
    defer gpa.free(got);
    for ([_]u8{ 255, 255, 0, 0, 0, 0 }, 0..) |v, i| try t.expectEqual(v, got[10 * 120 + 20 * i + 10]);
    try t.expectError(error.InvalidParams, run(&s, "select.hue", .{ .hue = 400, .width = 30 }));
}

test "a selection by lightness has smooth ends" {
    var s = try new(256, 4, .{ 0, 0, 0 });
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 0, 0, 0 } }, .from = .{ 0, 0 }, .to = .{ 256, 0 }, .end = .{ 255, 255, 255 } });
    try run(&s, "select.lightness", .{ .from = 60, .to = 100, .softness = 20 });
    const got = try chosen(&s);
    defer gpa.free(got);
    try t.expectEqual(0, got[90]);
    try t.expectEqual(255, got[160]);
    try t.expectEqual(255, got[255]);
    for (1..256) |x| {
        try t.expect(got[x] >= got[x - 1]);
        try t.expect(got[x] - got[x - 1] <= 10);
    }
}

test "saved selections come back, move with the image, and stay in files" {
    var s = try new(100, 80, .{ 255, 255, 255 });
    defer s.deinit();
    try t.expectError(error.NoSelection, run(&s, "select.save", .{ .name = "Eye" }));
    try run(&s, "select.ellipse", .{ .x = 10, .y = 20, .width = 30, .height = 15 });
    const want = try chosen(&s);
    defer gpa.free(want);
    try run(&s, "select.save", .{ .name = "Eye" });
    try run(&s, "select.all", .{});
    try run(&s, "select.load", .{ .name = "Eye" });
    const got = try chosen(&s);
    defer gpa.free(got);
    try t.expectEqualSlices(u8, want, got);
    try run(&s, "select.none", .{});
    try run(&s, "document.crop", .{ .x = 5, .y = 10, .width = 60, .height = 50 });
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var d = try format.load(gpa, bytes);
    defer d.deinit(gpa);
    try t.expectEqual(1, d.saved.items.len);
    try t.expectEqualStrings("Eye", d.saved.items[0].name);
    var px: [60 * 50]u8 = undefined;
    d.saved.items[0].plane.read(d.canvas(), &px);
    for (0..50) |y| for (0..60) |x| try t.expectEqual(want[(y + 10) * 100 + x + 5], px[y * 60 + x]);
    // The same name replaces, and others are refused.
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 5, .height = 5 });
    try run(&s, "select.save", .{ .name = "Eye" });
    try t.expectEqual(1, cur(&s).saved.items.len);
    try t.expectError(error.NoSuchSelection, run(&s, "select.load", .{ .name = "Nose" }));
    try run(&s, "select.delete_saved", .{ .name = "Eye" });
    try t.expectEqual(0, cur(&s).saved.items.len);
}

test "moving and transforming a selection leaves the pixels" {
    var s = try speckled(200, 160);
    defer s.deinit();
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "select.ellipse", .{ .x = 20, .y = 30, .width = 41, .height = 21 });
    const from = try chosen(&s);
    defer gpa.free(from);
    try run(&s, "select.move", .{ .dx = 33, .dy = -12 });
    const to = try chosen(&s);
    defer gpa.free(to);
    for (0..140) |y| for (0..160) |x| try t.expectEqual(from[(y + 12) * 200 + x], to[y * 200 + x + 33]);
    // Beyond the edge and back again.
    try run(&s, "select.move", .{ .dx = -150, .dy = 0 });
    try run(&s, "select.move", .{ .dx = 150, .dy = 0 });
    const back = try chosen(&s);
    defer gpa.free(back);
    try t.expectEqualSlices(u8, to, back);
    try run(&s, "select.rectangle", .{ .x = 50, .y = 60, .width = 40, .height = 20 });
    try run(&s, "select.transform", .{ .scale_x = 2, .scale_y = 1, .rotate = 90 });
    const r = transform.content(&cur(&s).selection.?).?;
    try t.expectEqual(tile.Rect{ .x = 60, .y = 30, .w = 20, .h = 80 }, r);
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
}

test "smoothing removes specks and keeps straight edges" {
    var s = try new(100, 100, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 50, .height = 100 });
    const want = try chosen(&s);
    defer gpa.free(want);
    for ([_][2]i32{ .{ 70, 20 }, .{ 80, 60 } }) |p| try run(&s, "select.rectangle", .{ .x = p[0], .y = p[1], .width = 3, .height = 3, .combine = "add" });
    for ([_][2]i32{ .{ 20, 20 }, .{ 30, 70 } }) |p| try run(&s, "select.rectangle", .{ .x = p[0], .y = p[1], .width = 3, .height = 3, .combine = "subtract" });
    try run(&s, "select.smooth", .{ .radius = 4 });
    const got = try chosen(&s);
    defer gpa.free(got);
    for (want, got, 0..) |a, b, i| if (i % 100 < 48 or i % 100 > 51) try t.expectEqual(a, b);
}

test "a subject is found, or its absence is admitted" {
    var s = try new(300, 200, .{ 60, 120, 200 });
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 60, 120, 200 } }, .from = .{ 0, 0 }, .to = .{ 300, 0 }, .end = .{ 90, 150, 220 } });
    try run(&s, "select.none", .{});
    try t.expectError(error.NoSubject, run(&s, "select.subject", .{ .combine = "replace" }));
    try run(&s, "select.ellipse", .{ .x = 90, .y = 50, .width = 100, .height = 110 });
    const want = try chosen(&s);
    defer gpa.free(want);
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 210, 90, 60 } });
    try run(&s, "select.none", .{});
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 5, .seed = 4 } });
    try run(&s, "select.subject", .{ .combine = "replace" });
    const got = try chosen(&s);
    defer gpa.free(got);
    try t.expect(overlap(want, got) > 0.96);
    // Noise alone has no subject.
    var n = try new(300, 200, .{ 128, 128, 128 });
    defer n.deinit();
    try run(&n, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 80, .gray = false, .seed = 9 } });
    try t.expectError(error.NoSubject, run(&n, "select.subject", .{ .combine = "replace" }));
}

test "refining an edge finds hair" {
    const w = 160;
    const h = 100;
    const front = [3]f32{ 90, 50, 30 };
    const behind = [3]f32{ 170, 200, 230 };
    var truth: [w * h]f32 = undefined;
    var px: [w * h * 4]u8 = undefined;
    for (0..h) |y| for (0..w) |x| {
        // A solid body with strands that get thinner to the right.
        const strand = 0.5 + 0.5 * @sin(@as(f32, @floatFromInt(y)) * 1.1);
        const out: f32 = if (x < 70) 1 else if (x < 90) strand * (1 - @as(f32, @floatFromInt(x - 70)) / 20) else 0;
        truth[y * w + x] = out;
        for (0..3) |k| px[(y * w + x) * 4 + k] = @intFromFloat(@round(front[k] * out + behind[k] * (1 - out)));
        px[(y * w + x) * 4 + 3] = 255;
    };
    var s = try new(w, h, null);
    defer s.deinit();
    try cur(&s).nodes.items[0].pixels.write(gpa, .{ .x = 0, .y = 0, .w = w, .h = h }, &px);
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 78, .height = h });
    const far = struct {
        fn f(a: []const f32, b: []const u8) f32 {
            var sum: f32 = 0;
            for (a, b) |x, y| sum += @abs(x - @as(f32, @floatFromInt(y)) / 255);
            return sum;
        }
    }.f;
    const hard = try chosen(&s);
    defer gpa.free(hard);
    try run(&s, "select.refine", .{ .radius = 14 });
    const soft = try chosen(&s);
    defer gpa.free(soft);
    try t.expect(far(&truth, soft) < far(&truth, hard) / 5);
}

test "a traced line follows a hard edge within one pixel" {
    var s = try new(300, 300, .{ 240, 240, 240 });
    defer s.deinit();
    try run(&s, "select.ellipse", .{ .x = 50, .y = 50, .width = 200, .height = 200 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 40, 80, 60 } });
    try run(&s, "select.none", .{});
    // Both ends are a few pixels off the edge, and snap to it.
    const first = try find.trace(gpa, cur(&s), .{ 253, 152 }, .{ 253, 152 }, 8);
    defer gpa.free(first);
    const path = try find.trace(gpa, cur(&s), first[first.len - 1], .{ 147, 46 }, 8);
    defer gpa.free(path);
    try t.expect(path.len > 20);
    for (path) |p| try t.expectApproxEqAbs(100, std.math.hypot(p[0] - 150, p[1] - 150), 1);
    // It takes the short way around.
    for (path) |p| try t.expect(p[0] > 145 and p[1] < 155);
}

test "a quick selection stops at an edge" {
    var s = try new(200, 100, .{ 230, 230, 220 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 60, .y = 10, .width = 80, .height = 70 });
    const want = try chosen(&s);
    defer gpa.free(want);
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 180, 50, 40 } }, .from = .{ 60, 0 }, .to = .{ 140, 0 }, .end = .{ 195, 65, 40 } });
    try run(&s, "select.none", .{});
    // The brush reaches over the edge, but its middle does not.
    try run(&s, "select.quick", .{ .points = .{ .{ 66, 30 }, .{ 90, 40 } }, .size = 30, .tolerance = 24 });
    const got = try chosen(&s);
    defer gpa.free(got);
    try t.expectEqualSlices(u8, want, got);
    try run(&s, "select.quick", .{ .points = .{.{ 90, 40 }}, .size = 30, .combine = "subtract" });
    const none = try chosen(&s);
    defer gpa.free(none);
    try t.expect(std.mem.allEqual(u8, none, 0));
}

test "painting on the selection is the selection" {
    var s = try speckled(120, 90);
    defer s.deinit();
    const before = try image(&s);
    defer gpa.free(before);
    const points = .{ .{ 30, 30, 1 }, .{ 80, 60, 1 } };
    try run(&s, "layer.move", .{ .id = 1, .dx = 9, .dy = 5 });
    try run(&s, "layer.move", .{ .id = 1, .dx = -9, .dy = -5 });
    try run(&s, "select.empty", .{});
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .target = "selection", .color = .{ 255, 255, 255 }, .size = 25, .hardness = 0.5, .opacity = 0.8 }, .points = points });
    const got = try chosen(&s);
    defer gpa.free(got);
    const same = try image(&s);
    defer gpa.free(same);
    try t.expectEqualSlices(u8, before, same);
    // The same stroke on an empty layer has the same coverage.
    var other = try new(120, 90, null);
    defer other.deinit();
    try run(&other, "paint.stroke", .{ .brush = .{ .layer = 1, .size = 25, .hardness = 0.5, .opacity = 0.8 }, .points = points });
    const px = try image(&other);
    defer gpa.free(px);
    for (got, 0..) |v, i| try t.expectEqual(px[i * 4 + 3], v);
    // A part that is selected already does not limit it, and the eraser takes away.
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .target = "selection", .erase = true, .size = 200, .hardness = 1 }, .points = points });
    const none = try chosen(&s);
    defer gpa.free(none);
    try t.expect(std.mem.allEqual(u8, none, 0));
    try t.expectError(error.InvalidParams, run(&s, "filter.box_blur", .{ .layer = 1, .target = "selection" }));
}

/// Three boxes on layers 2 to 4, at (10, 10), (50, 30) and (120, 71), with sides 20, 30 and 11.
fn boxes() !Session {
    var s = try new(200, 100, .{ 255, 255, 255 });
    errdefer s.deinit();
    for ([_][3]i32{ .{ 10, 10, 20 }, .{ 50, 30, 30 }, .{ 120, 71, 11 } }, 2..) |b, id| {
        try run(&s, "layer.add", .{});
        try run(&s, "select.rectangle", .{ .x = b[0], .y = b[1], .width = b[2], .height = b[2] });
        try run(&s, "paint.fill", .{ .layer = id, .color = .{ 200, 20, 20 } });
        try run(&s, "select.none", .{});
    }
    return s;
}

fn placed(s: *Session, id: u32) tile.Rect {
    return transform.extent(cur(s), id).?;
}

test "several layers move, change and go together, in one step" {
    var s = try boxes();
    defer s.deinit();
    try run(&s, "layer.group", .{ .id = 4 });
    // The group and the layer inside it move once.
    try run(&s, "layer.move", .{ .id = 5, .dx = 5, .dy = 7, .also = .{ 4, 2 } });
    try t.expectEqual(tile.Rect{ .x = 125, .y = 78, .w = 11, .h = 11 }, placed(&s, 4));
    try t.expectEqual(tile.Rect{ .x = 15, .y = 17, .w = 20, .h = 20 }, placed(&s, 2));
    try t.expectEqual(50, placed(&s, 3).x);
    const o = try s.open();
    const pos = o.pos;
    try run(&s, "batch", .{ .steps = .{ .{ .name = "layer.set", .params = .{ .id = 2, .opacity = 0.5 } }, .{ .name = "layer.delete", .params = .{ .id = 3 } }, .{ .name = "layer.delete", .params = .{ .id = 5 } } } });
    try t.expectEqual(pos + 1, o.pos);
    try t.expectEqual(2, cur(&s).nodes.items.len);
    try s.undo();
    try t.expectEqual(5, cur(&s).nodes.items.len);
    // One step that fails leaves everything as it was.
    try t.expectError(error.NoSuchLayer, run(&s, "batch", .{ .steps = .{ .{ .name = "layer.delete", .params = .{ .id = 3 } }, .{ .name = "layer.delete", .params = .{ .id = 99 } } } }));
    try t.expectEqual(5, cur(&s).nodes.items.len);
    for ([_][]const u8{ "history.undo", "paint.fill", "batch" }) |name| try t.expectError(error.InvalidParams, run(&s, "batch", .{ .steps = .{.{ .name = name, .params = .{ .layer = 1, .steps = .{} } }} }));
    // Grouping keeps the order.
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "layer.group", .{ .id = 5, .also = .{2} });
    const g = cur(&s).active;
    try t.expectEqual(g, (try cur(&s).node(2)).parent);
    try t.expectEqual(g, (try cur(&s).node(5)).parent);
    try t.expect(try cur(&s).index(2) < try cur(&s).index(5));
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
}

test "aligning and distributing is exact" {
    var s = try boxes();
    defer s.deinit();
    const all = .{ 2, 3, 4 };
    const at = struct {
        fn f(q: *Session, x: bool) [3]i32 {
            var out: [3]i32 = undefined;
            for (&out, 2..) |*o, id| o.* = if (x) placed(q, @intCast(id)).x else placed(q, @intCast(id)).y;
            return out;
        }
    }.f;
    for ([_]struct { []const u8, []const u8, bool, [3]i32 }{
        .{ "left", "layers", true, .{ 10, 10, 10 } }, .{ "right", "layers", true, .{ 111, 101, 120 } }, .{ "center", "layers", true, .{ 60, 55, 65 } },
        .{ "left", "canvas", true, .{ 0, 0, 0 } },    .{ "right", "canvas", true, .{ 180, 170, 189 } }, .{ "center", "canvas", true, .{ 90, 85, 94 } },
        .{ "top", "layers", false, .{ 10, 10, 10 } }, .{ "bottom", "layers", false, .{ 62, 52, 71 } },  .{ "middle", "canvas", false, .{ 40, 35, 44 } },
    }) |c| {
        try run(&s, "layer.align", .{ .ids = all, .edge = c[0], .to = c[1] });
        try t.expectEqual(c[3], at(&s, c[2]));
        try s.undo();
    }
    try run(&s, "select.rectangle", .{ .x = 30, .y = 0, .width = 100, .height = 50 });
    try run(&s, "layer.align", .{ .ids = .{2}, .edge = "right", .to = "selection" });
    try t.expectEqual(110, placed(&s, 2).x);
    try s.undo();
    // The gaps become equal, and the outer layers stay.
    try run(&s, "layer.distribute", .{ .ids = all, .axis = "horizontal" });
    try t.expectEqual([3]i32{ 10, 60, 120 }, at(&s, true));
    try run(&s, "layer.distribute", .{ .ids = all, .axis = "vertical" });
    try t.expectEqual([3]i32{ 10, 35, 71 }, at(&s, false));
    try t.expectError(error.InvalidParams, run(&s, "layer.distribute", .{ .ids = .{ 2, 3 }, .axis = "vertical" }));
}

test "linked layers move together" {
    var s = try boxes();
    defer s.deinit();
    try run(&s, "layer.link", .{ .ids = .{ 2, 4 } });
    try run(&s, "layer.move", .{ .id = 2, .dx = 3, .dy = 0, .also = .{4} });
    try t.expectEqual(13, placed(&s, 2).x);
    try t.expectEqual(123, placed(&s, 4).x);
    try t.expectEqual(50, placed(&s, 3).x);
    try run(&s, "layer.transform", .{ .id = 4, .scale_x = 1, .scale_y = 1, .rotate = 180 });
    // Both turn around the middle of both.
    try t.expectEqual(tile.Rect{ .x = 114, .y = 62, .w = 20, .h = 20 }, placed(&s, 2));
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var d = try format.load(gpa, bytes);
    defer d.deinit(gpa);
    try t.expect((try d.node(2)).link != 0 and (try d.node(2)).link == (try d.node(4)).link);
    try run(&s, "layer.unlink", .{ .ids = .{2} });
    try run(&s, "layer.move", .{ .id = 2, .dx = 1, .dy = 0 });
    try t.expectEqual(13, placed(&s, 4).x);
    try t.expectError(error.InvalidParams, run(&s, "layer.link", .{ .ids = .{2} }));
}

test "each lock refuses only its own" {
    var s = try boxes();
    defer s.deinit();
    const brush = .{ .layer = 2, .color = .{ 0, 200, 0 }, .size = 30, .hardness = 1 };
    const points = .{.{ 25, 25, 1 }};
    const move = .{ .id = 2, .dx = 1, .dy = 0 };
    try run(&s, "layer.set", .{ .id = 2, .lock_pixels = true });
    try t.expectError(error.PixelsLocked, run(&s, "paint.stroke", .{ .brush = brush, .points = points }));
    try t.expectError(error.PixelsLocked, run(&s, "filter.box_blur", .{ .layer = 2 }));
    try run(&s, "layer.move", move);
    try run(&s, "layer.set", .{ .id = 2, .lock_pixels = false, .lock_position = true });
    try t.expectError(error.PositionLocked, run(&s, "layer.move", move));
    try t.expectError(error.PositionLocked, run(&s, "layer.move", .{ .id = 3, .dx = 1, .dy = 0, .also = .{2} }));
    try t.expectError(error.PositionLocked, run(&s, "layer.transform", .{ .id = 2, .rotate = 90 }));
    try t.expectError(error.PositionLocked, run(&s, "layer.align", .{ .ids = .{2}, .edge = "left", .to = "canvas" }));
    try run(&s, "paint.stroke", .{ .brush = brush, .points = points });
    try s.undo();
    try run(&s, "layer.set", .{ .id = 2, .lock_position = false, .lock_alpha = true });
    try run(&s, "layer.move", move);
    const n = try cur(&s).node(2);
    const old = try n.pixels.clone(gpa);
    var before = old;
    defer before.deinit(gpa);
    const same = struct {
        fn f(q: *Session, a: *const tile.Plane) !void {
            const b = &(try cur(q).node(2)).pixels;
            for (0..60) |y| for (0..80) |x| try t.expectEqual(a.rgba(@intCast(x), @intCast(y))[3], b.rgba(@intCast(x), @intCast(y))[3]);
        }
    }.f;
    try run(&s, "paint.stroke", .{ .brush = brush, .points = points });
    try t.expectEqual([4]u8{ 0, 200, 0, 255 }, try pixel(&s, 25, 25));
    try same(&s, &before);
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 1, 2, 3 } });
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, try pixel(&s, 25, 25));
    try same(&s, &before);
    try run(&s, "filter.gaussian_blur", .{ .layer = 2, .settings = .{ .radius = 6 } });
    try same(&s, &before);
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 2, .effect = "smudge", .size = 20 }, .points = .{ .{ 20, 20, 1 }, .{ 60, 20, 1 } } });
    try same(&s, &before);
    try t.expectError(error.AlphaLocked, run(&s, "paint.stroke", .{ .brush = .{ .layer = 2, .erase = true }, .points = points }));
    try t.expectError(error.AlphaLocked, run(&s, "layer.clear", .{ .id = 2 }));
}

test "labels and versions are kept in files" {
    var s = try boxes();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 2, .label = "red" });
    const first = try image(&s);
    defer gpa.free(first);
    try run(&s, "version.save", .{ .name = "A" });
    try run(&s, "layer.set", .{ .id = 2, .visible = false });
    try run(&s, "layer.set", .{ .id = 3, .opacity = 0.4, .mode = "multiply" });
    try run(&s, "layer.move", .{ .id = 4, .dx = -30, .dy = 5 });
    try run(&s, "layer.set_style", .{ .id = 4, .style = .{ .overlay = .{ .color = .{ 0, 0, 250 }, .opacity = 1 } } });
    const second = try image(&s);
    defer gpa.free(second);
    try run(&s, "version.save", .{ .name = "B" });
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    const loaded = try format.load(gpa, bytes);
    try s.addDocument(loaded, "Copy");
    try t.expectEqual(.red, (try cur(&s).node(2)).label);
    for ([_][]const u8{ "A", "B", "A" }) |name| {
        try run(&s, "version.apply", .{ .name = name });
        const got = try image(&s);
        defer gpa.free(got);
        try t.expectEqualSlices(u8, if (name[0] == 'A') first else second, got);
    }
    // Versions follow the canvas, and skip layers that are gone.
    try run(&s, "document.crop", .{ .x = 5, .y = 5, .width = 150, .height = 90 });
    try run(&s, "layer.delete", .{ .id = 3 });
    try run(&s, "version.apply", .{ .name = "B" });
    try t.expectEqual(120 - 30 - 5, placed(&s, 4).x);
    // Turned pixels have no earlier position to go back to.
    try run(&s, "layer.transform", .{ .id = 4, .rotate = 90 });
    const at = placed(&s, 4);
    try run(&s, "version.apply", .{ .name = "A" });
    try t.expectEqual(at, placed(&s, 4));
    try run(&s, "version.delete", .{ .name = "A" });
    try t.expectError(error.NoSuchVersion, run(&s, "version.apply", .{ .name = "A" }));
}

test "fill layers cover the canvas, stay editable and store no pixels" {
    var s = try new(600, 400, .{ 255, 255, 255 });
    defer s.deinit();
    const ramp = .{ .kind = "gradient", .color = .{ 250, 10, 0 }, .end = .{ 0, 20, 240 }, .end_opacity = 0.5, .from = .{ 30, 40 }, .to = .{ 500, 300 } };
    try run(&s, "layer.add_fill", .{ .fill = ramp });
    const g = cur(&s).active;
    const made = try image(&s);
    defer gpa.free(made);
    // The same as painting it.
    try run(&s, "layer.set", .{ .id = g, .visible = false });
    try run(&s, "layer.add", .{});
    const flat = cur(&s).active;
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = flat, .color = .{ 250, 10, 0 } }, .end = .{ 0, 20, 240 }, .end_opacity = 0.5, .from = .{ 30, 40 }, .to = .{ 500, 300 } });
    const painted = try image(&s);
    defer gpa.free(painted);
    try t.expectEqualSlices(u8, painted, made);
    try run(&s, "layer.delete", .{ .id = flat });
    try run(&s, "layer.set", .{ .id = g, .visible = true });
    // Files hold the description only.
    const bytes = try format.save(gpa, cur(&s), .raw);
    defer gpa.free(bytes);
    const with = bytes.len;
    try run(&s, "layer.delete", .{ .id = g });
    const plain = try format.save(gpa, cur(&s), .raw);
    defer gpa.free(plain);
    try t.expect(with < plain.len + 1500);
    try s.undo();
    try s.addDocument(try format.load(gpa, bytes), "Copy");
    const again = try image(&s);
    defer gpa.free(again);
    try t.expectEqualSlices(u8, made, again);
    // It still covers everything after moves and changes of the canvas, and the gradient goes along.
    try run(&s, "layer.move", .{ .id = g, .dx = 50, .dy = -20 });
    try t.expectEqual(try pixelIn(made, 600, 200, 100), try pixel(&s, 250, 80));
    try run(&s, "document.resize_canvas", .{ .width = 900, .height = 700 });
    try t.expectEqual(tile.Rect{ .x = 0, .y = 0, .w = 900, .h = 700 }, placed(&s, g));
    try t.expectEqual(try pixelIn(made, 600, 200, 100), try pixel(&s, 250 + 150, 80 + 150));
    try run(&s, "document.flip", .{ .axis = "horizontal" });
    try t.expectEqual(try pixelIn(made, 600, 200, 100), try pixel(&s, 899 - 400, 230));
    // One color takes hardly any memory, whatever the size.
    try run(&s, "layer.set_fill", .{ .id = g, .fill = .{ .color = .{ 9, 8, 7 } } });
    try t.expectEqual([4]u8{ 9, 8, 7, 255 }, try pixel(&s, 899, 699));
    var kinds = std.AutoHashMap(u32, void).init(gpa);
    defer kinds.deinit();
    var it = (try cur(&s).node(g)).pixels.tiles.valueIterator();
    while (it.next()) |v| try kinds.put(v.*.gen, {});
    try t.expect(kinds.count() <= 4);
    try t.expectError(error.Generated, run(&s, "paint.fill", .{ .layer = g, .color = .{ 1, 2, 3 } }));
    try run(&s, "layer.rasterize", .{ .id = g });
    try run(&s, "paint.fill", .{ .layer = g, .color = .{ 1, 2, 3 } });
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, try pixel(&s, 5, 5));
}

fn pixelIn(px: []const u8, w: usize, x: usize, y: usize) ![4]u8 {
    return px[(y * w + x) * 4 ..][0..4].*;
}

test "pattern layers keep their pattern, and a selection becomes the mask" {
    var s = try new(300, 200, .{ 255, 255, 255 });
    defer s.deinit();
    const tips = @import("tips.zig");
    defer tips.clear(gpa);
    var data: [5 * 3 * 4]u8 = undefined;
    for (0..15) |i| data[i * 4 ..][0..4].* = .{ @intCast(i * 16), 100, @intCast(255 - i * 9), 255 };
    const id = try tips.add(gpa, 5, 3, &data);
    try run(&s, "layer.add_fill", .{ .fill = .{ .kind = "pattern" }, .pattern = id });
    const g = cur(&s).active;
    for ([_][2]i32{ .{ 0, 0 }, .{ 4, 2 }, .{ 5, 3 }, .{ 299, 199 }, .{ 256, 128 } }) |q|
        try t.expectEqual(data[@intCast((@mod(q[1], 3) * 5 + @mod(q[0], 5)) * 4)..][0..4].*, try pixel(&s, q[0], q[1]));
    const before = try image(&s);
    defer gpa.free(before);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    // The file does not need the pattern to be known.
    tips.clear(gpa);
    try s.addDocument(try format.load(gpa, bytes), "Copy");
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
    // Other settings keep it, and the right angles stay exact.
    try run(&s, "layer.transform", .{ .id = g, .rotate = 180 });
    try t.expectEqual(try pixelIn(before, 300, 299 - 20, 199 - 30), try pixel(&s, 20, 30));
    try t.expectError(error.InvalidParams, run(&s, "layer.set_fill", .{ .id = g, .fill = .{ .kind = "pattern" }, .pattern = 12345 }));
    try t.expectError(error.InvalidParams, run(&s, "layer.add_fill", .{ .fill = .{ .kind = "pattern" } }));
    try run(&s, "select.rectangle", .{ .x = 10, .y = 10, .width = 20, .height = 20 });
    try run(&s, "layer.add_fill", .{ .fill = .{ .color = .{ 1, 2, 3 } } });
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, try pixel(&s, 15, 15));
    try t.expect(!std.meta.eql([4]u8{ 1, 2, 3, 255 }, try pixel(&s, 50, 15)));
    try run(&s, "layer.set_fill", .{ .id = g, .fill = .{ .color = .{ 4, 5, 6 } } });
    try t.expectEqual(null, (try cur(&s).node(g)).table);
}

test "a transform can move as well, in the same step" {
    var s = try boxes();
    defer s.deinit();
    try run(&s, "layer.transform", .{ .id = 3, .scale_x = 1.5, .scale_y = 0.8, .rotate = 30 });
    try run(&s, "layer.move", .{ .id = 3, .dx = 12, .dy = -5 });
    const apart = try image(&s);
    defer gpa.free(apart);
    try s.undo();
    try s.undo();
    try run(&s, "layer.transform", .{ .id = 3, .scale_x = 1.5, .scale_y = 0.8, .rotate = 30, .dx = 12, .dy = -5 });
    const once = try image(&s);
    defer gpa.free(once);
    try t.expectEqualSlices(u8, apart, once);
}

test "distorting puts the corners exactly where they were asked" {
    const reshape = @import("reshape.zig");
    const to = [4][2]f64{ .{ 60, 12 }, .{ 131, 20 }, .{ 140, 88 }, .{ 48, 70 } };
    const from: tile.Rect = .{ .x = 50, .y = 30, .w = 30, .h = 30 };
    const m = try reshape.Quad.init(from, to);
    for ([4][2]f64{ .{ 50, 30 }, .{ 80, 30 }, .{ 80, 60 }, .{ 50, 60 } }, to) |a, b| {
        const q = m.back(b[0], b[1]).?;
        for (0..2) |i| try t.expectApproxEqAbs(a[i], q[i], 1e-9);
    }
    var s = try boxes();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 1, .visible = false });
    try run(&s, "layer.distort", .{ .id = 3, .corners = to });
    // Straight edges between the corners: solid a little inside, and nothing a little outside.
    const mid = [2]f64{ 94.75, 47.5 };
    for (to, 0..) |c, i| {
        const next = to[(i + 1) % 4];
        for ([_]f64{ 0.04, 0.5, 0.96 }) |k| {
            const e = [2]f64{ c[0] + (next[0] - c[0]) * k, c[1] + (next[1] - c[1]) * k };
            const len = @sqrt((mid[0] - e[0]) * (mid[0] - e[0]) + (mid[1] - e[1]) * (mid[1] - e[1]));
            const in = [2]f64{ (mid[0] - e[0]) / len * 2.5, (mid[1] - e[1]) / len * 2.5 };
            try t.expectEqual([4]u8{ 200, 20, 20, 255 }, try pixel(&s, @intFromFloat(@floor(e[0] + in[0])), @intFromFloat(@floor(e[1] + in[1]))));
            const out = (try cur(&s).node(3)).pixels.rgba(@intFromFloat(@floor(e[0] - in[0])), @intFromFloat(@floor(e[1] - in[1])));
            try t.expectEqual(0, out[3]);
        }
    }
    try s.undo();
    // Moving all four by whole pixels changes no pixel.
    try run(&s, "layer.move", .{ .id = 3, .dx = 7, .dy = 9 });
    const moved = try image(&s);
    defer gpa.free(moved);
    try s.undo();
    try run(&s, "layer.distort", .{ .id = 3, .corners = .{ .{ 57, 39 }, .{ 87, 39 }, .{ 87, 69 }, .{ 57, 69 } } });
    const same = try image(&s);
    defer gpa.free(same);
    try t.expectEqualSlices(u8, moved, same);
    try t.expectError(error.InvalidParams, run(&s, "layer.distort", .{ .id = 3, .corners = .{ .{ 0, 0 }, .{ 50, 0 }, .{ 10, 10 }, .{ 0, 50 } } }));
    try run(&s, "layer.add_shape", .{ .shape = .{ .width = 30, .height = 30, .fill = .{ 1, 2, 3 } } });
    try t.expectError(error.Generated, run(&s, "layer.distort", .{ .id = cur(&s).active, .corners = to }));
}

test "an even mesh changes nothing, and a point takes its surroundings along" {
    var s = try boxes();
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 63, .y = 43, .width = 4, .height = 4 });
    try run(&s, "paint.fill", .{ .layer = 3, .color = .{ 0, 0, 250 } });
    try run(&s, "select.none", .{});
    try run(&s, "layer.set", .{ .id = 1, .visible = false });
    const before = try image(&s);
    defer gpa.free(before);
    // The box is 30 pixels wide and high, from (50, 30).
    var points: [9][2]f64 = undefined;
    for (&points, 0..) |*p, i| p.* = .{ 50 + 15 * @as(f64, @floatFromInt(i % 3)), 30 + 15 * @as(f64, @floatFromInt(i / 3)) };
    try run(&s, "layer.warp", .{ .id = 3, .columns = 2, .rows = 2, .points = points });
    const even = try image(&s);
    defer gpa.free(even);
    try t.expectEqualSlices(u8, before, even);
    points[4] = .{ 70, 41 };
    try run(&s, "layer.warp", .{ .id = 3, .columns = 2, .rows = 2, .points = points });
    const c = try pixel(&s, 70, 41);
    try t.expect(c[2] > 200 and c[0] < 50 and c[3] == 255);
    // The edge stays, and no seams open between the parts of the mesh.
    try t.expectEqual(tile.Rect{ .x = 50, .y = 30, .w = 30, .h = 30 }, placed(&s, 3));
    for (0..30) |y| for (0..30) |x| try t.expectEqual(255, (try pixel(&s, @intCast(50 + x), @intCast(30 + y)))[3]);
    try t.expectError(error.InvalidParams, run(&s, "layer.warp", .{ .id = 3, .columns = 2, .rows = 1, .points = points }));
}

test "content-aware scaling keeps a marked area" {
    var s = try new(140, 90, null);
    defer s.deinit();
    try run(&s, "layer.add", .{});
    const id = cur(&s).active;
    const n = try cur(&s).node(id);
    var prng = std.Random.DefaultPrng.init(4);
    var px: [120 * 60 * 4]u8 = undefined;
    for (0..60) |y| for (0..120) |x| {
        const inside = x >= 50 and x < 80 and y >= 15 and y < 45;
        // The background has more detail than what is marked, so only the mark can keep it.
        const v: u8 = if (inside) @intCast(100 + (x + y) % 3) else prng.random().int(u8);
        px[(y * 120 + x) * 4 ..][0..4].* = .{ v, if (inside) 250 else 0, v, 255 };
    };
    try n.pixels.write(gpa, .{ .x = 0, .y = 0, .w = 120, .h = 60 }, &px);
    try run(&s, "select.rectangle", .{ .x = 50, .y = 15, .width = 30, .height = 30 });
    for ([_][2]i32{ .{ 85, 60 }, .{ 120, 40 }, .{ 135, 75 }, .{ 90, 50 }, .{ 120, 60 } }) |size| {
        try run(&s, "layer.scale_content", .{ .id = id, .width = size[0], .height = size[1] });
        try t.expectEqual(tile.Rect{ .x = 0, .y = 0, .w = size[0], .h = size[1] }, placed(&s, id));
        const out = &(try cur(&s).node(id)).pixels;
        var green: usize = 0;
        var at: [2]i32 = .{ 1000, 1000 };
        for (0..@intCast(size[1])) |y| for (0..@intCast(size[0])) |x| {
            const c = out.rgba(@intCast(x), @intCast(y));
            try t.expectEqual(255, c[3]);
            if (c[1] != 250) continue;
            green += 1;
            at = .{ @min(at[0], @as(i32, @intCast(x))), @min(at[1], @as(i32, @intCast(y))) };
        };
        try t.expectEqual(900, green);
        for (0..30) |y| for (0..30) |x|
            try t.expectEqual(@as(u8, @intCast(100 + (x + y + 65) % 3)), out.rgba(at[0] + @as(i32, @intCast(x)), at[1] + @as(i32, @intCast(y)))[0]);
        try s.undo();
    }
    try t.expectError(error.InvalidParams, run(&s, "layer.scale_content", .{ .id = id, .width = 0, .height = 60 }));
}

/// A box with sides of 60 on layer 2 at (30, 20), over a colored background.
fn styled(style_: anytype) !Session {
    var s = try new(140, 110, .{ 90, 160, 200 });
    errdefer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "select.rectangle", .{ .x = 30, .y = 20, .width = 60, .height = 60 });
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 120, 130, 140 } });
    try run(&s, "select.none", .{});
    try run(&s, "layer.set_style", .{ .id = 2, .style = style_ });
    return s;
}

test "inner shadow, inner glow and bevel stay inside the pixels, and leave flat areas alone" {
    inline for (.{
        .{ .inner_shadow = .{ .distance = 4, .size = 8, .opacity = 1 } },
        .{ .inner_glow = .{ .size = 10, .opacity = 1, .color = .{ 255, 0, 0 } } },
        .{ .bevel = .{ .size = 8, .soft = 0, .angle = 135 } },
        .{ .bevel = .{ .size = 8, .soft = 4, .angle = 135 } },
    }, 0..) |look, kind| {
        var s = try styled(look);
        defer s.deinit();
        for (0..110) |y| for (0..140) |x| {
            const inside = x >= 30 and x < 90 and y >= 20 and y < 80;
            if (!inside) try t.expectEqual([4]u8{ 90, 160, 200, 255 }, try pixel(&s, @intCast(x), @intCast(y)));
        };
        try t.expectEqual([4]u8{ 120, 130, 140, 255 }, try pixel(&s, 60, 50));
        const a = try pixel(&s, 32, 22);
        const b = try pixel(&s, 87, 77);
        switch (kind) {
            // The light comes from the upper left, so the shadow falls from there.
            0 => try t.expect(a[0] < 60 and b[0] > a[0]),
            1 => try t.expect(a[0] > 150 and b[0] > 150 and a[2] < 120),
            else => try t.expect(a[0] > 140 and b[0] < 100),
        }
        // The stored pixels are as before.
        try t.expectEqual([4]u8{ 120, 130, 140, 255 }, (try cur(&s).node(2)).pixels.rgba(32, 22));
    }
}

test "an outline has its exact width inside, centered and outside" {
    inline for (.{ .{ "inside", 0, 6 }, .{ "center", 3, 3 }, .{ "outside", 6, 0 } }) |c| {
        var s = try styled(.{ .stroke = .{ .color = .{ 255, 0, 0 }, .width = 6, .position = c[0] } });
        defer s.deinit();
        for (0..140) |x| {
            const at: i32 = @intCast(x);
            const left = at >= 30 - c[1] and at < 30 + c[2];
            const right = at >= 90 - c[2] and at < 90 + c[1];
            const want: [4]u8 = if (left or right) .{ 255, 0, 0, 255 } else if (at >= 30 and at < 90) .{ 120, 130, 140, 255 } else .{ 90, 160, 200, 255 };
            try t.expectEqual(want, try pixel(&s, at, 50));
        }
    }
}

test "gradient and pattern overlays follow the layer, and the pattern is in the file" {
    const tips = @import("tips.zig");
    defer tips.clear(gpa);
    var s = try styled(.{ .gradient = .{ .color = .{ 250, 0, 0 }, .end = .{ 0, 0, 250 }, .angle = 0 } });
    defer s.deinit();
    const left = try pixel(&s, 30, 50);
    try t.expect(left[0] > 245 and left[2] < 5);
    try t.expect((try pixel(&s, 89, 50))[2] > 245);
    const mid = try pixel(&s, 50, 40);
    try run(&s, "layer.move", .{ .id = 2, .dx = 17, .dy = 9 });
    try t.expectEqual(mid, try pixel(&s, 67, 49));
    // It is stretched over what the layer holds.
    try run(&s, "select.rectangle", .{ .x = 107, .y = 40, .width = 20, .height = 10 });
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 0, 0, 0 } });
    try t.expect((try pixel(&s, 106, 45))[2] < 230);
    var data: [4 * 3 * 4]u8 = undefined;
    for (0..12) |i| data[i * 4 ..][0..4].* = .{ @intCast(i * 20), 50, 9, 255 };
    const id = try tips.add(gpa, 4, 3, &data);
    try run(&s, "layer.set_style", .{ .id = 2, .style = .{ .pattern = .{ .id = id } } });
    const before = try image(&s);
    defer gpa.free(before);
    try t.expect(before[(60 * 140 + 60) * 4 + 1] == 50 and before[(60 * 140 + 60) * 4 + 2] == 9);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    tips.clear(gpa);
    try s.addDocument(try format.load(gpa, bytes), "Copy");
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
    // Another setting keeps the pattern, and an unknown one is refused.
    try run(&s, "layer.set_style", .{ .id = 2, .style = .{ .pattern = .{ .id = id, .opacity = 0.5 } } });
    try t.expectError(error.NoSuchPattern, run(&s, "layer.set_style", .{ .id = 2, .style = .{ .pattern = .{ .id = 77 } } }));
}

test "effects blend with what is below, each in its own mode" {
    var s = try styled(.{ .shadow = .{ .color = .{ 128, 128, 128 }, .opacity = 1, .size = 0, .distance = 12, .angle = 180, .mode = "multiply" }, .stroke = .{ .color = .{ 100, 100, 100 }, .width = 4, .mode = "screen" }, .overlay = .{ .color = .{ 255, 0, 0 }, .opacity = 1, .mode = "multiply" } });
    defer s.deinit();
    // The shadow falls to the right of the box, and the outline lies over it.
    for ([_]struct { [2]i32, [3]f32 }{
        .{ .{ 98, 50 }, .{ 45.2, 80.3, 100.4 } },
        .{ .{ 28, 50 }, .{ 154.7, 197.3, 221.6 } },
        .{ .{ 60, 50 }, .{ 120, 0, 0 } },
    }) |c| {
        const p = try pixel(&s, c[0][0], c[0][1]);
        for (0..3) |i| try t.expectApproxEqAbs(c[1][i], @as(f32, @floatFromInt(p[i])), 1.01);
    }
}

test "every effect is the same after strokes as when drawn anew, and styles are copied" {
    const tips = @import("tips.zig");
    defer tips.clear(gpa);
    const id = try tips.add(gpa, 1, 2, &.{ 9, 99, 199, 255, 200, 100, 0, 128 });
    var s = try styled(.{
        .shadow = .{ .mode = "multiply" },
        .glow = .{ .size = 20 },
        .stroke = .{ .position = "center", .mode = "screen" },
        .inner_shadow = .{ .size = 8 },
        .inner_glow = .{ .size = 12 },
        .bevel = .{ .soft = 3 },
        .overlay = .{ .opacity = 0.3 },
        .gradient = .{ .opacity = 0.4, .angle = 50, .mode = "overlay" },
        .pattern = .{ .id = id, .opacity = 0.5 },
    });
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 2, .fill = 0.7 });
    const brush = .{ .layer = 2, .color = .{ 250, 250, 0 }, .size = 18, .hardness = 0.4 };
    try run(&s, "paint.stroke", .{ .brush = brush, .points = .{ .{ 50, 40, 1 }, .{ 70, 60, 1 } } });
    try run(&s, "paint.stroke", .{ .brush = brush, .points = .{ .{ 85, 70, 1 }, .{ 110, 90, 1 } } });
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 2, .erase = true, .size = 14 }, .points = .{.{ 40, 30, 1 }} });
    const step = try image(&s);
    defer gpa.free(step);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    try s.addDocument(try format.load(gpa, bytes), "Copy");
    const anew = try image(&s);
    defer gpa.free(anew);
    try t.expectEqualSlices(u8, step, anew);
    try run(&s, "layer.add", .{});
    try run(&s, "layer.copy_style", .{ .from = 2, .ids = .{3} });
    const from = try cur(&s).node(2);
    const to = try cur(&s).node(3);
    try t.expect(std.meta.eql(from.style, to.style) and from.fill == to.fill);
    try t.expectEqual(from.texture.?.rgba(0, 1), to.texture.?.rgba(0, 1));
}

/// Two overlapping boxes, 2 and 3, in group 4 at 20 to 80, over a white background.
fn groupedBoxes() !Session {
    var s = try new(300, 280, .{ 255, 255, 255 });
    errdefer s.deinit();
    for ([_][2]i32{ .{ 20, 20 }, .{ 50, 50 } }, [_][3]u8{ .{ 200, 0, 0 }, .{ 0, 0, 200 } }) |at, color|
        try run(&s, "layer.add_shape", .{ .x = at[0], .y = at[1], .shape = .{ .kind = "rectangle", .width = 30, .height = 30, .fill = color } });
    try run(&s, "layer.move", .{ .id = 3, .dx = -10, .dy = -10 });
    try run(&s, "layer.group", .{ .id = 2, .also = .{3} });
    return s;
}

test "effects on a group follow the shape of everything in it" {
    var s = try groupedBoxes();
    defer s.deinit();
    const plain = try image(&s);
    defer gpa.free(plain);
    try run(&s, "layer.set_style", .{ .id = 4, .style = .{ .stroke = .{ .width = 4, .color = .{ 0, 255, 0 } } } });
    // Outside the shape of both, but not where one box ends inside the other.
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 18, 30));
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 72, 60));
    try t.expectEqual([4]u8{ 200, 0, 0, 255 }, try pixel(&s, 38, 30));
    try t.expectEqual([4]u8{ 0, 0, 200, 255 }, try pixel(&s, 41, 45));
    try t.expectEqual([4]u8{ 255, 255, 255, 255 }, try pixel(&s, 100, 100));

    // They follow a layer that moves, one that is hidden, and the group itself.
    try run(&s, "layer.move", .{ .id = 3, .dx = 100, .dy = 100 });
    try t.expectEqual([4]u8{ 255, 255, 255, 255 }, try pixel(&s, 72, 60));
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 172, 160));
    try run(&s, "layer.set", .{ .id = 3, .visible = false });
    try t.expectEqual([4]u8{ 255, 255, 255, 255 }, try pixel(&s, 172, 160));
    try run(&s, "layer.move", .{ .id = 4, .dx = 5, .dy = 0 });
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 23, 30));
    try t.expectEqual([4]u8{ 255, 255, 255, 255 }, try pixel(&s, 18, 30));

    for (0..3) |_| try s.undo();
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 72, 60));
    try run(&s, "layer.set_style", .{ .id = 4, .style = null });
    const again = try image(&s);
    defer gpa.free(again);
    try t.expectEqualSlices(u8, plain, again);
    try t.expectError(error.InvalidParams, run(&s, "layer.set", .{ .id = 4, .fill = 0.5 }));
}

test "effects on nested groups keep up with strokes, and are the same after loading" {
    var s = try groupedBoxes();
    defer s.deinit();
    try run(&s, "layer.set_style", .{ .id = 4, .style = .{ .stroke = .{ .width = 3 }, .bevel = .{ .size = 5 }, .overlay = .{ .opacity = 0.4 } } });
    try run(&s, "layer.set", .{ .id = 4, .fill = 0.6 });
    try run(&s, "layer.group", .{ .id = 4 });
    try run(&s, "layer.set_style", .{ .id = 5, .style = .{ .shadow = .{ .size = 6, .mode = "multiply" }, .inner_glow = .{ .size = 6 } } });
    try run(&s, "layer.activate", .{ .id = 2 });
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .in_white = 200 } } });
    try run(&s, "layer.activate", .{ .id = 3 });
    try run(&s, "layer.add", .{});
    const top = cur(&s).active;
    try t.expect(cur(&s).inside(top, 4));
    try s.beginStroke(.{ .layer = top, .color = .{ 250, 250, 0 }, .size = 12, .hardness = 0.5 });
    for ([_]f32{ 60, 80, 100, 120 }) |x| {
        try s.strokePoint(x, 60, 1);
        // What is seen during a stroke has the effects of both groups.
        const d = try s.visible();
        try t.expect((try d.node(4)).shown().rgba(@intFromFloat(x), 60)[3] == 255);
        try t.expect((try d.node(5)).shown().rgba(@intFromFloat(x), 60)[3] > 150);
    }
    try s.endStroke();
    const step = try image(&s);
    defer gpa.free(step);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    try s.addDocument(try format.load(gpa, bytes), "Copy");
    const anew = try image(&s);
    defer gpa.free(anew);
    try t.expectEqualSlices(u8, step, anew);
    // Merging the group keeps the look within rounding.
    try run(&s, "layer.merge", .{ .id = 5 });
    const merged = try image(&s);
    defer gpa.free(merged);
    for (step, merged) |a, b| try t.expect(@abs(@as(i32, a) - b) <= 2);
}

test "a bevel on a soft shape has slopes at its edge and no dots inside" {
    var s = try new(300, 200, null);
    defer s.deinit();
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .color = .{ 128, 128, 128 }, .size = 90, .hardness = 0 }, .points = .{ .{ 60, 100, 1 }, .{ 240, 100, 1 } } });
    try run(&s, "layer.set_style", .{ .id = 1, .style = .{ .bevel = .{ .size = 8, .angle = 90 } } });
    const n = try cur(&s).node(1);
    var last = n.face().rgba(100, 100)[0];
    // Along the middle, nothing changes. Across it, the upper edge is lit and the lower one shaded.
    for (100..200) |x| {
        const now = n.face().rgba(@intCast(x), 100)[0];
        try t.expect(@abs(@as(i32, now) - last) <= 2);
        last = now;
    }
    var lit: u8 = 0;
    var shaded: u8 = 255;
    for (50..150) |y| {
        const c = n.face().rgba(150, @intCast(y));
        if (c[3] < 100) continue;
        if (y < 100) lit = @max(lit, c[0]) else shaded = @min(shaded, c[0]);
    }
    try t.expect(lit > 150 and shaded < 100);
}

/// How much a layer covers, in whole pixels.
fn coveredBy(s: *Session, id: u32) !f64 {
    var sum: f64 = 0;
    var it = (try cur(s).node(id)).pixels.tiles.valueIterator();
    while (it.next()) |p| for (std.mem.bytesAsSlice([4]u8, p.*.data)) |c| {
        sum += @floatFromInt(c[3]);
    };
    return sum / 255;
}

fn addBox(s: *Session, x: f32, y: f32, size: f32) !void {
    try run(s, "layer.add_shape", .{ .x = x, .y = y, .shape = .{ .kind = "rectangle", .width = size, .height = size, .fill = .{ 200, 30, 40 } } });
}

test "curved paths have exact edges, and are the same after loading" {
    var s = try new(200, 200, null);
    defer s.deinit();
    // A box that ends inside pixels.
    const box = .{.{ .nodes = .{ .{ 10.25, 20.5, 0, 0, 0, 0 }, .{ 30.5, 20.5, 0, 0, 0, 0 }, .{ 30.5, 40, 0, 0, 0, 0 }, .{ 10.25, 40, 0, 0, 0, 0 } } }};
    try run(&s, "layer.add_shape", .{ .shape = .{ .kind = "path", .outlines = box, .fill = .{ 0, 0, 0 } } });
    const n = try cur(&s).node(2);
    try t.expectEqual(255, n.pixels.rgba(20, 30)[3]);
    try t.expectEqual(191, n.pixels.rgba(10, 30)[3]);
    try t.expectEqual(128, n.pixels.rgba(20, 20)[3]);
    try t.expectEqual(96, n.pixels.rgba(10, 20)[3]);
    try t.expectEqual(0, n.pixels.rgba(20, 40)[3]);
    // A circle from four curves, and the same with a hole that turns the other way.
    const k = 50 * 0.5522847;
    const round = .{ .nodes = .{ .{ 150, 100, 0, -k, 0, k }, .{ 100, 150, k, 0, -k, 0 }, .{ 50, 100, 0, k, 0, -k }, .{ 100, 50, -k, 0, k, 0 } } };
    try run(&s, "layer.set_shape", .{ .id = 2, .shape = .{ .kind = "path", .outlines = .{round}, .fill = .{ 0, 0, 0 } } });
    try t.expectApproxEqAbs(std.math.pi * 2500.0, try coveredBy(&s, 2), 8);
    const hole = .{ .op = "same", .nodes = .{ .{ 90, 90, 0, 0, 0, 0 }, .{ 90, 110, 0, 0, 0, 0 }, .{ 110, 110, 0, 0, 0, 0 }, .{ 110, 90, 0, 0, 0, 0 } } };
    try run(&s, "layer.set_shape", .{ .id = 2, .shape = .{ .kind = "path", .outlines = .{ round, hole }, .fill = .{ 0, 0, 0 } } });
    try t.expectEqual(0, n.pixels.rgba(100, 100)[3]);
    try t.expectApproxEqAbs(std.math.pi * 2500.0 - 400, try coveredBy(&s, 2), 8);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var back = try format.load(gpa, bytes);
    defer back.deinit(gpa);
    const o = (try back.node(2)).source.?.what.shape;
    try t.expectEqual(2, o.outlines.len);
    try t.expectEqual([6]f32{ 110, 90, 0, 0, 0, 0 }, o.outlines[1].nodes[3]);
    try t.expectError(error.InvalidParams, run(&s, "layer.set_shape", .{ .id = 2, .shape = .{ .kind = "path", .fill = .{ 0, 0, 0 } } }));
    try t.expectError(error.InvalidParams, run(&s, "layer.set_shape", .{ .id = 2, .shape = .{ .kind = "path", .outlines = .{.{ .nodes = .{.{ 1e9, 0, 0, 0, 0, 0 }} }} } }));
}

test "shapes are joined, cut and intersected without losing their curves" {
    var s = try new(200, 200, null);
    defer s.deinit();
    for ([_]struct { []const u8, f64 }{ .{ "add", 2800 }, .{ "subtract", 1200 }, .{ "intersect", 400 }, .{ "exclude", 2400 } }) |c| {
        const serial = cur(&s).nodes.items.len;
        try addBox(&s, 20, 20, 40);
        const first = cur(&s).active;
        try addBox(&s, 40, 40, 40);
        const second = cur(&s).active;
        try run(&s, "shape.combine", .{ .id = first, .also = .{second}, .op = c[0] });
        try t.expectEqual(serial + 1, cur(&s).nodes.items.len);
        try t.expectEqual(first, cur(&s).active);
        try t.expectApproxEqAbs(c[1], try coveredBy(&s, first), 0.01);
        try t.expectEqual(2, (try cur(&s).node(first)).source.?.what.shape.outlines.len);
    }
    // The outline goes around the result, and not along the edges inside it.
    const first = cur(&s).nodes.items[1].id;
    var shape = (try cur(&s).node(first)).source.?.what.shape;
    shape.stroke = .{ 0, 255, 0 };
    shape.stroke_width = 2;
    shape.position = .center;
    try run(&s, "layer.set_shape", .{ .id = first, .shape = shape });
    const n = try cur(&s).node(first);
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, n.pixels.rgba(30, 20));
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, n.pixels.rgba(60, 30));
    try t.expectEqual([4]u8{ 200, 30, 40, 255 }, n.pixels.rgba(60, 50));
    try t.expectEqual([4]u8{ 200, 30, 40, 255 }, n.pixels.rgba(40, 50));
    // A result can be combined again, also where it was moved and scaled.
    const cut = cur(&s).nodes.items[2].id;
    try run(&s, "layer.move", .{ .id = cut, .dx = 100, .dy = 0 });
    try addBox(&s, 110, 10, 80);
    const around = cur(&s).active;
    try run(&s, "shape.combine", .{ .id = around, .also = .{cut}, .op = "subtract" });
    try t.expectApproxEqAbs(6400 - 1200, try coveredBy(&s, around), 0.5);
    try t.expectError(error.InvalidParams, run(&s, "shape.combine", .{ .id = around, .also = .{1}, .op = "add" }));
}

test "polygons, stars and arrows have the right points" {
    var s = try new(300, 200, null);
    defer s.deinit();
    const black = .{ 0, 0, 0 };
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 10, .shape = .{ .kind = "polygon", .sides = 6, .width = 100, .height = 100, .fill = black } });
    try t.expectApproxEqAbs(3.0 * @sqrt(3.0) / 2.0 * 2500.0, try coveredBy(&s, 2), 2);
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 10, .shape = .{ .kind = "star", .sides = 5, .inner = 0.5, .width = 100, .height = 100, .fill = black } });
    try t.expectApproxEqAbs(5.0 * 2500.0 * 0.5 * @sin(std.math.pi / 5.0), try coveredBy(&s, 3), 2);
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 100, .shape = .{ .kind = "arrow", .width = 100, .height = 0, .stroke = black, .stroke_width = 10, .head = 3 } });
    try t.expectApproxEqAbs(70 * 10 + 30 * 30 / 2, try coveredBy(&s, 4), 1);
    try run(&s, "layer.add_shape", .{ .x = 150, .y = 20, .shape = .{ .kind = "ellipse", .width = 90, .height = 60, .fill = black } });
    for ([_]usize{ 6, 10, 7, 4 }, 2..) |count, id| {
        const before = try coveredBy(&s, @intCast(id));
        try run(&s, "shape.to_path", .{ .id = id });
        const o = (try cur(&s).node(@intCast(id))).source.?.what.shape;
        try t.expectEqual(count, o.outlines[0].nodes.len);
        try t.expectApproxEqAbs(before, try coveredBy(&s, @intCast(id)), before / 500);
    }
    try t.expectError(error.InvalidParams, run(&s, "layer.add_shape", .{ .shape = .{ .kind = "polygon", .sides = 2, .width = 9, .height = 9 } }));
}

test "dashes, line ends and corners have known sizes" {
    var s = try new(300, 200, null);
    defer s.deinit();
    const line = struct {
        fn f(e: *Session, dash: [2]f32, cap: []const u8) !f64 {
            try run(e, "layer.add_shape", .{ .x = 50, .y = 50, .shape = .{ .kind = "line", .width = 100, .height = 0, .stroke = .{ 0, 0, 0 }, .stroke_width = 4, .dash = dash, .cap = cap } });
            return coveredBy(e, cur(e).active);
        }
    }.f;
    // Seven dashes of 10 with gaps of 5.
    try t.expectApproxEqAbs(400, try line(&s, .{ 0, 0 }, "butt"), 0.1);
    try t.expectApproxEqAbs(280, try line(&s, .{ 10, 5 }, "butt"), 0.1);
    try t.expectApproxEqAbs(7 * 14 * 4, try line(&s, .{ 10, 5 }, "square"), 0.1);
    try t.expectApproxEqAbs(7 * (40 + std.math.pi * 4.0), try line(&s, .{ 10, 5 }, "round"), 1.5);
    const corner = struct {
        fn f(e: *Session, join: []const u8) !f64 {
            const nodes = .{ .{ 20, 60, 0, 0, 0, 0 }, .{ 60, 60, 0, 0, 0, 0 }, .{ 60, 20, 0, 0, 0, 0 } };
            try run(e, "layer.add_shape", .{ .shape = .{ .kind = "path", .outlines = .{.{ .closed = false, .nodes = nodes }}, .stroke = .{ 0, 0, 0 }, .stroke_width = 20, .join = join } });
            return coveredBy(e, cur(e).active);
        }
    }.f;
    // Two arms of 40 by 20 that share a quarter, and the corner outside.
    const arms = 1600 - 100;
    try t.expectApproxEqAbs(arms + 100, try corner(&s, "miter"), 0.1);
    try t.expectApproxEqAbs(arms + 50, try corner(&s, "bevel"), 0.5);
    try t.expectApproxEqAbs(arms + std.math.pi * 25.0, try corner(&s, "round"), 1);
    // The position is exact: 40 by 40 with a line of 4 around, on or in the edge.
    for ([_][]const u8{ "outside", "center", "inside" }, [_]f64{ 48 * 48, 44 * 44, 40 * 40 }) |position, size| {
        const nodes = .{ .{ 100, 100, 0, 0, 0, 0 }, .{ 140, 100, 0, 0, 0, 0 }, .{ 140, 140, 0, 0, 0, 0 }, .{ 100, 140, 0, 0, 0, 0 } };
        try run(&s, "layer.add_shape", .{ .shape = .{ .kind = "path", .outlines = .{.{ .nodes = nodes }}, .fill = .{ 9, 9, 9 }, .stroke = .{ 0, 0, 0 }, .stroke_width = 4, .position = position } });
        try t.expectApproxEqAbs(size, try coveredBy(&s, cur(&s).active), 0.1);
    }
}

test "a gradient fill follows the shape" {
    var s = try new(300, 200, null);
    defer s.deinit();
    try run(&s, "layer.add_shape", .{ .x = 20, .y = 20, .shape = .{ .kind = "rectangle", .width = 100, .height = 50, .fill = .{ 0, 0, 0 }, .fade = .{ .end = .{ 200, 100, 0 }, .angle = 0 } } });
    const n = try cur(&s).node(2);
    const ends = [2][4]u8{ n.pixels.rgba(20, 40), n.pixels.rgba(119, 40) };
    try t.expect(ends[0][0] <= 1 and ends[0][3] == 255);
    try t.expect(ends[1][0] >= 199 and ends[1][1] >= 99);
    try t.expectApproxEqAbs(100, @as(f32, @floatFromInt(n.pixels.rgba(70, 40)[0])), 1);
    try run(&s, "layer.transform", .{ .id = 2, .scale_x = 2, .scale_y = 2 });
    const r = @import("transform.zig").content(&(try cur(&s).node(2)).pixels).?;
    try t.expectEqual(200, r.w);
    const m = try cur(&s).node(2);
    try t.expectApproxEqAbs(100, @as(f32, @floatFromInt(m.pixels.rgba(r.x + 100, r.y + 50)[0])), 1);
    try t.expect(m.pixels.rgba(r.x + 199, r.y + 50)[0] >= 199);
}

test "dashed lines and arrows can run in every direction" {
    var s = try new(100, 100, null);
    defer s.deinit();
    for ([_][2]f32{ .{ 40, 40 }, .{ -40, 40 }, .{ 40, -40 }, .{ -40, -40 }, .{ 0, -40 }, .{ -40, 0 } }) |to| for ([_][]const u8{ "line", "arrow" }) |kind| {
        try run(&s, "layer.add_shape", .{ .x = 50, .y = 50, .shape = .{ .kind = kind, .width = to[0], .height = to[1], .stroke = .{ 255, 0, 0 }, .stroke_width = 6, .dash = .{ 30, 5 }, .cap = "round" } });
        try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, @intFromFloat(50 + to[0] / 4), @intFromFloat(50 + to[1] / 4)));
        try run(&s, "history.undo", .{});
    };
}

test "no seam shows between a fill and its outline" {
    var s = try new(60, 60, null);
    defer s.deinit();
    // Edges through the middle of pixels. In red over red, the outline must not be seen.
    const red = .{ 200, 0, 0 };
    for ([_][]const u8{ "inside", "outside" }) |position| for ([_][]const u8{ "rectangle", "path" }) |kind| {
        const box = .{.{ .op = "add", .nodes = .{ .{ 0, 0, 0, 0, 0, 0 }, .{ 30, 0, 0, 0, 0, 0 }, .{ 30, 30, 0, 0, 0, 0 }, .{ 0, 30, 0, 0, 0, 0 } } }};
        if (std.mem.eql(u8, kind, "path")) {
            try run(&s, "layer.add_shape", .{ .x = 10.5, .y = 10.5, .shape = .{ .kind = kind, .outlines = box, .fill = red, .stroke = red, .stroke_width = 6, .position = position } });
        } else try run(&s, "layer.add_shape", .{ .x = 10.5, .y = 10.5, .shape = .{ .kind = kind, .width = 30, .height = 30, .fill = red, .stroke = red, .stroke_width = 6, .position = position } });
        const outer: i32 = if (std.mem.eql(u8, position, "inside")) 10 else 4;
        const half = try pixel(&s, outer, 25);
        try t.expect(half[3] >= 127 and half[3] <= 129);
        for (@intCast(outer + 1)..40) |x| try t.expectEqual([4]u8{ 200, 0, 0, 255 }, try pixel(&s, @intCast(x), 25));
        try run(&s, "history.undo", .{});
    };
}

test "guides move with the image and stay in files" {
    var s = try new(100, 80, .{ 255, 255, 255 });
    defer s.deinit();
    const Guide = doc.Guide;
    try run(&s, "guides.set", .{ .guides = &[_]Guide{ .{ .axis = .x, .at = 30 }, .{ .axis = .y, .at = 20 } } });
    try t.expectEqualSlices(Guide, &.{ .{ .axis = .x, .at = 30 }, .{ .axis = .y, .at = 20 } }, cur(&s).guides.items);
    try run(&s, "document.crop", .{ .x = 5, .y = 10, .width = 60, .height = 50 });
    try t.expectEqualSlices(Guide, &.{ .{ .axis = .x, .at = 25 }, .{ .axis = .y, .at = 10 } }, cur(&s).guides.items);
    // A quarter turn to the right: what was at the top is on the right.
    try run(&s, "document.rotate", .{ .turns = 1 });
    try t.expectEqualSlices(Guide, &.{ .{ .axis = .y, .at = 25 }, .{ .axis = .x, .at = 40 } }, cur(&s).guides.items);
    try run(&s, "document.flip", .{ .axis = "horizontal" });
    try t.expectEqual(10, cur(&s).guides.items[1].at);
    try run(&s, "document.resize_image", .{ .width = 100, .height = 120 });
    try t.expectEqualSlices(Guide, &.{ .{ .axis = .y, .at = 50 }, .{ .axis = .x, .at = 20 } }, cur(&s).guides.items);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var d = try format.load(gpa, bytes);
    defer d.deinit(gpa);
    try t.expectEqualSlices(Guide, cur(&s).guides.items, d.guides.items);
    var j = try jobs.Job.create(gpa, cur(&s), .psd, 1, null);
    defer j.destroy();
    const other = while (true) if (try j.step()) |f| break f;
    defer gpa.free(other);
    var w: psd.Warnings = .{};
    var p = try psd.load(gpa, other, &w);
    defer p.deinit(gpa);
    try t.expectEqual(0, w.len);
    try t.expectEqualSlices(Guide, cur(&s).guides.items, p.guides.items);
    // Too many, and places far outside, are refused.
    const many: [doc.max_guides + 1]Guide = @splat(.{ .axis = .x, .at = 1 });
    try t.expectError(error.InvalidParams, run(&s, "guides.set", .{ .guides = &many }));
    try t.expectError(error.InvalidParams, run(&s, "guides.set", .{ .guides = &[_]Guide{.{ .axis = .x, .at = 1 << 22 }} }));
    try s.undo();
    try t.expectEqual(25, cur(&s).guides.items[0].at);
}

fn exported(d: *const doc.Document, kind: jobs.Kind, o: jobs.Options, size: *[2]i32) ![]u8 {
    var j = try jobs.Job.start(gpa, d, kind, o);
    defer j.destroy();
    while (true) if (try j.step()) |f| {
        size.* = .{ j.w, j.h };
        return f;
    };
}

test "a layer or an area is exported on its own" {
    var s = try new(100, 80, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 20, .shape = .{ .kind = "rectangle", .width = 30, .height = 20, .fill = [3]u8{ 200, 0, 0 } } });
    try run(&s, "layer.group", .{ .id = 2 });
    try run(&s, "layer.add_shape", .{ .x = 60, .y = 50, .shape = .{ .kind = "rectangle", .width = 10, .height = 8, .fill = [3]u8{ 0, 0, 200 } } });
    var size: [2]i32 = undefined;
    // The rest of the image is see-through.
    const whole = try exported(cur(&s), .rgba, .{ .layer = 2 }, &size);
    defer gpa.free(whole);
    try t.expectEqual([2]i32{ 100, 80 }, size);
    try t.expectEqualSlices(u8, &.{ 200, 0, 0, 255 }, whole[(25 * 100 + 15) * 4 ..][0..4]);
    try t.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, whole[(52 * 100 + 62) * 4 ..][0..4]);
    try t.expectEqual(0, whole[3]);
    // A hidden layer can be exported as well, cut to what it shows.
    try run(&s, "layer.set", .{ .id = 2, .visible = false });
    const cut = try exported(cur(&s), .rgba, .{ .layer = 2, .trim = true }, &size);
    defer gpa.free(cut);
    try t.expectEqual([2]i32{ 30, 20 }, size);
    for (0..30 * 20) |i| try t.expectEqualSlices(u8, &.{ 200, 0, 0, 255 }, cut[i * 4 ..][0..4]);
    const double = try exported(cur(&s), .rgba, .{ .layer = 2, .trim = true, .scale = 2 }, &size);
    defer gpa.free(double);
    try t.expectEqual([2]i32{ 60, 40 }, size);
    try t.expectEqualSlices(u8, &.{ 200, 0, 0, 255 }, double[(20 * 60 + 30) * 4 ..][0..4]);
    // An area of the image, which can go past its edge.
    const part = try exported(cur(&s), .rgba, .{ .area = .{ .x = 65, .y = 55, .width = 40, .height = 5 } }, &size);
    defer gpa.free(part);
    try t.expectEqual([2]i32{ 40, 5 }, size);
    try t.expectEqualSlices(u8, &.{ 0, 0, 200, 255 }, part[0..4]);
    try t.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, part[5 * 4 ..][0..4]);
    try t.expectEqual(0, part[36 * 4 + 3]);
    // Nothing is left of an empty layer.
    try run(&s, "layer.add", .{});
    try t.expectError(error.NothingShown, exported(cur(&s), .rgba, .{ .layer = cur(&s).active, .trim = true }, &size));
    try t.expectError(error.NoSuchLayer, exported(cur(&s), .png, .{ .layer = 99 }, &size));
    try t.expectError(error.InvalidParams, exported(cur(&s), .png, .{ .area = .{ .x = 0, .y = 0, .width = 0, .height = 5 } }, &size));
    // The document did not change.
    try t.expect(!(try cur(&s).node(2)).visible and cur(&s).w == 100);
}

test "slices move with the image and stay in files" {
    var s = try new(100, 80, .{ 255, 255, 255 });
    defer s.deinit();
    const Slice = doc.Slice;
    const two = [_]Slice{ .{ .name = "Top", .x = 10, .y = 5, .width = 30, .height = 20 }, .{ .name = "Knopf ä", .x = 0, .y = 60, .width = 100, .height = 20 } };
    try run(&s, "slices.set", .{ .slices = &two });
    try run(&s, "document.crop", .{ .x = 5, .y = 5, .width = 90, .height = 70 });
    try run(&s, "document.rotate", .{ .turns = 1 });
    // What was at the left is at the top, counted from the right.
    const got = cur(&s).slices.items;
    try t.expectEqualDeep(Slice{ .name = "Top", .x = 50, .y = 5, .width = 20, .height = 30 }, got[0]);
    try t.expectEqualDeep(Slice{ .name = "Knopf ä", .x = -5, .y = -5, .width = 20, .height = 100 }, got[1]);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var d = try format.load(gpa, bytes);
    defer d.deinit(gpa);
    try t.expectEqualDeep(got, d.slices.items);
    for ([_]Slice{ .{ .name = "", .x = 0, .y = 0, .width = 1, .height = 1 }, .{ .name = "a", .x = 0, .y = 0, .width = 0, .height = 1 }, .{ .name = "a", .x = 1 << 22, .y = 0, .width = 1, .height = 1 } }) |bad|
        try t.expectError(error.InvalidParams, run(&s, "slices.set", .{ .slices = &[_]Slice{bad} }));
    try t.expectEqual(2, cur(&s).slices.items.len);
    try run(&s, "slices.set", .{ .slices = &[_]Slice{} });
    try s.undo();
    try t.expectEqualStrings("Top", cur(&s).slices.items[0].name);
}

test "TIFF files from another program" {
    // Made with ImageMagick, together with the pixels that it reads from each of them.
    inline for (.{ "none", "lzw", "zip", "packbits", "tiles", "planes", "big_endian", "gray", "palette", "mono", "deep", "alpha", "turned", "cmyk" }) |name| {
        const file = @embedFile("samples/" ++ name ++ ".tif");
        const want = @embedFile("samples/" ++ name ++ ".rgba");
        const info = try probe.probe(file);
        try t.expectEqual(.tiff, info.format);
        var p = try tiff.read(gpa, file);
        defer p.deinit(gpa);
        try t.expectEqual([2]u32{ info.width, info.height }, .{ @as(u32, @intCast(p.w)), @as(u32, @intCast(p.h)) });
        var worst: u32 = 0;
        const px = if (p.wide.len == 0) p.px else narrow: {
            const all = try gpa.alloc(u8, p.wide.len);
            for (all, p.wide) |*o, v| o.* = tile.narrow(v);
            break :narrow all;
        };
        defer if (p.wide.len > 0) gpa.free(px);
        for (want, px) |a, b| worst = @max(worst, @abs(@as(i32, a) - b));
        errdefer std.debug.print("{s} differs by {}\n", .{ name, worst });
        // CMYK has no exact conversion, and the other program cuts palette colors of 16 bits off instead of rounding.
        const close = std.mem.eql(u8, name, "cmyk") or std.mem.eql(u8, name, "palette");
        try t.expect(px.len == want.len and worst <= @as(u32, if (close) 1 else 0));
    }
}

test "TIFF round trip" {
    for ([_]?[3]u8{ .{ 250, 240, 10 }, null }) |back| {
        var s = try new(300, 170, back);
        defer s.deinit();
        try run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .color = [3]u8{ 200, 40, 90 }, .size = 80, .hardness = 0 }, .points = [_][3]f32{ .{ 20, 30, 1 }, .{ 280, 150, 1 } } });
        const before = try image(&s);
        defer gpa.free(before);
        var size: [2]i32 = undefined;
        const file = try exported(cur(&s), .tiff, .{}, &size);
        defer gpa.free(file);
        var p = try tiff.read(gpa, file);
        defer p.deinit(gpa);
        try t.expectEqual([2]i32{ 300, 170 }, .{ p.w, p.h });
        try t.expectEqualSlices(u8, before, p.px);
        try t.expect(!tiff.more(file));
    }
}

test "damaged TIFF files are refused without crashing" {
    var random: std.Random.DefaultPrng = .init(9);
    const r = random.random();
    inline for (.{ "lzw", "zip", "packbits", "tiles", "planes", "palette", "mono", "deep", "turned" }) |name| {
        const file = @embedFile("samples/" ++ name ++ ".tif");
        const buf = try gpa.dupe(u8, file);
        defer gpa.free(buf);
        for (0..60) |k| {
            @memcpy(buf, file);
            for (0..1 + k % 4) |_| buf[r.uintLessThan(usize, buf.len)] = r.int(u8);
            const cut = buf[0..if (k % 3 == 0) r.uintLessThan(usize, buf.len) else buf.len];
            if (tiff.read(gpa, cut)) |read| {
                var p = read;
                p.deinit(gpa);
            } else |e| try t.expect(e == error.BadFile or e == error.Unsupported or e == error.TooLarge);
        }
        for (0..8) |n| try t.expectError(error.BadFile, tiff.read(gpa, file[0..n]));
    }
}

test "GIF files from another program" {
    // Made with ImageMagick, together with every frame as it is shown.
    inline for (.{ "frames", "interlaced", "small_areas" }, .{ 4, 1, 3 }) |name, count| {
        const file = @embedFile("samples/" ++ name ++ ".gif");
        const want = @embedFile("samples/" ++ name ++ ".rgba");
        try t.expectEqual(.gif, (try probe.probe(file)).format);
        var r = try gif.Reader.init(gpa, file);
        defer r.deinit();
        var n: usize = 0;
        while (try r.next()) : (n += 1) {
            errdefer std.debug.print("{s}, frame {}\n", .{ name, n + 1 });
            const w = want[n * r.px.len ..][0..r.px.len];
            for (0..r.w * r.h) |i| {
                try t.expectEqual(w[i * 4 + 3], r.px[i * 4 + 3]);
                if (w[i * 4 + 3] > 0) try t.expectEqualSlices(u8, w[i * 4 ..][0..3], r.px[i * 4 ..][0..3]);
            }
        }
        try t.expectEqual(count, n);
    }
    var d = try gif.load(gpa, @embedFile("samples/frames.gif"));
    defer d.deinit(gpa);
    try t.expectEqual(4, d.nodes.items.len);
    for (d.nodes.items, [_]u32{ 70, 250, 1000, 120 }, 0..) |*n, ms, i| {
        try t.expectEqual(ms, n.delay);
        try t.expectEqual(i == 0, n.visible);
    }
    try t.expectEqualStrings("Frame 2", d.nodes.items[1].name);
}

test "frames are exported with their times" {
    var s = try new(90, 70, null);
    defer s.deinit();
    // One layer under all frames, and three with a time.
    for ([_][3]u8{ .{ 200, 10, 10 }, .{ 250, 0, 0 }, .{ 0, 250, 0 }, .{ 0, 0, 250 } }, 0..) |c, i| {
        const k: f64 = @floatFromInt(i);
        try run(&s, "layer.add_shape", .{ .x = 20 * k, .y = 10, .shape = .{ .kind = "rectangle", .width = 20, .height = 20, .fill = c } });
        if (i > 0) try run(&s, "layer.set", .{ .id = cur(&s).active, .delay = @as(u32, @intCast(i * 130)) });
    }
    try run(&s, "layer.set", .{ .id = cur(&s).active, .visible = false });
    var size: [2]i32 = undefined;
    const file = try exported(cur(&s), .gif, .{ .frames = true }, &size);
    defer gpa.free(file);
    var r = try gif.Reader.init(gpa, file);
    defer r.deinit();
    for (1..4) |i| {
        try t.expect(try r.next());
        try t.expectEqual(i * 130, r.delay);
        for (0..4) |k| {
            const shown = k == 0 or k == i;
            try t.expectEqual(@as(u8, if (shown) 255 else 0), r.px[(20 * 90 + 20 * k + 10) * 4 + 3]);
        }
        try t.expectEqual(250, r.px[(20 * 90 + 20 * i + 10) * 4 + i - 1]);
    }
    try t.expect(!try r.next());
    // The times stay in files.
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var d = try format.load(gpa, bytes);
    defer d.deinit(gpa);
    try t.expectEqual(390, d.nodes.items[d.nodes.items.len - 1].delay);
    // Without times, every visible layer is a frame, together with what is clipped to it.
    for (cur(&s).nodes.items) |n| try run(&s, "layer.set", .{ .id = n.id, .delay = @as(u32, 0) });
    try run(&s, "layer.set", .{ .id = 3, .clip = true });
    const plain = try exported(cur(&s), .gif, .{ .frames = true, .delay = 40, .scale = 0.5 }, &size);
    defer gpa.free(plain);
    try t.expectEqual([2]i32{ 45, 35 }, size);
    var again = try gif.Reader.init(gpa, plain);
    defer again.deinit();
    var n: usize = 0;
    while (try again.next()) : (n += 1) try t.expectEqual(40, again.delay);
    // The empty layer at the bottom, and two others.
    try t.expectEqual(3, n);
    try t.expectError(error.InvalidParams, exported(cur(&s), .gif, .{ .frames = true, .trim = true }, &size));
    try t.expectError(error.InvalidParams, exported(cur(&s), .png, .{ .frames = true }, &size));
    try t.expectError(error.InvalidParams, run(&s, "layer.set", .{ .id = 1, .delay = @as(u32, 700_000) }));
}

test "GIF colors" {
    // Few colors stay as they are, in codes of every width.
    var random: std.Random.DefaultPrng = .init(4);
    const r = random.random();
    const w = 211;
    const h = 130;
    const px = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(px);
    for (0..w * h) |i| {
        const v = r.uintLessThan(u8, 255);
        px[i * 4 ..][0..4].* = if (v == 7) .{ 0, 0, 0, 0 } else .{ v, 255 - v, v / 2, 255 };
    }
    // Runs make long texts.
    @memset(px[0 .. w * 40 * 4], 200);
    for (0..w * 40) |i| px[i * 4 + 3] = 255;
    for ([_]bool{ true, false }) |many| {
        if (many) for (0..w * h) |i| {
            const x = i % w;
            const y = i / w;
            px[i * 4 ..][0..4].* = .{ @intCast(x), @intCast(y), @intCast((x + y) / 2), 255 };
        };
        defer for (0..w * h) |i| {
            const v = r.uintLessThan(u8, 200);
            px[i * 4 ..][0..4].* = .{ v, 3, v, 255 };
        };
        for ([_]bool{ true, false }) |dither| {
            var g = try gif.Writer.init(gpa, w, h, 1, true, dither);
            defer g.deinit();
            try g.begin(px, 0);
            while (try g.rows(px, 9)) {}
            const file = try g.finish();
            defer gpa.free(file);
            var back = try gif.Reader.init(gpa, file);
            defer back.deinit();
            try t.expect(try back.next());
            if (!many) {
                try t.expectEqualSlices(u8, px, back.px);
                continue;
            }
            var sum: u64 = 0;
            for (px, back.px) |a, b| sum += @abs(@as(i32, a) - b);
            // On average, colors move by a few steps out of 255.
            try t.expect(sum < px.len * 5);
        }
    }
}

test "damaged GIF files are refused without crashing" {
    var random: std.Random.DefaultPrng = .init(5);
    const r = random.random();
    inline for (.{ "frames", "interlaced", "small_areas" }) |name| {
        const file = @embedFile("samples/" ++ name ++ ".gif");
        const buf = try gpa.dupe(u8, file);
        defer gpa.free(buf);
        for (0..150) |k| {
            @memcpy(buf, file);
            // The size at the start stays, because a huge picture only takes long.
            for (0..1 + k % 4) |_| buf[10 + r.uintLessThan(usize, buf.len - 10)] = r.int(u8);
            const cut = buf[0..if (k % 3 == 0) r.uintLessThan(usize, buf.len) else buf.len];
            if (gif.load(gpa, cut)) |d| {
                var own = d;
                own.deinit(gpa);
            } else |e| try t.expect(e == error.BadFile or e == error.TooLarge);
        }
    }
}

/// Photo information as a camera writes it: maker, orientation, exposure with the size, location and a preview.
fn photoInfo(b: *std.ArrayList(u8), order: std.builtin.Endian) !void {
    const w = struct {
        b: *std.ArrayList(u8),
        order: std.builtin.Endian,
        fn int(o: @This(), comptime T: type, v: T) !void {
            var x: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &x, v, o.order);
            try o.b.appendSlice(gpa, &x);
        }
        fn entry(o: @This(), tag: u16, kind: u16, count: u32, v: u32) !void {
            try o.int(u16, tag);
            try o.int(u16, kind);
            try o.int(u32, count);
            if (kind == 3) {
                try o.int(u16, @intCast(v));
                try o.int(u16, 0);
            } else try o.int(u32, v);
        }
    }{ .b = b, .order = order };
    try b.appendSlice(gpa, if (order == .little) "II" else "MM");
    try w.int(u16, 42);
    try w.int(u32, 8);
    // The main directory, 8 to 62.
    try w.int(u16, 4);
    try w.entry(0x10f, 2, 8, 62);
    try w.entry(0x112, 3, 1, 6);
    try w.entry(0x8825, 4, 1, 70);
    try w.entry(0x8769, 4, 1, 112);
    try w.int(u32, 142);
    try b.appendSlice(gpa, "Kamera1\x00");
    // The location, 70 to 88, with its value to 112.
    try w.int(u16, 1);
    try w.entry(2, 5, 3, 88);
    try w.int(u32, 0);
    try b.appendSlice(gpa, "47 degrees 33 minutes 9s");
    // The exposure, 112 to 142.
    try w.int(u16, 2);
    try w.entry(0xa002, 4, 1, 4000);
    try w.entry(0xa003, 3, 1, 3000);
    try w.int(u32, 0);
    // The preview, 142 to 172.
    try w.int(u16, 2);
    try w.entry(0x201, 4, 1, 172);
    try w.entry(0x202, 4, 1, 7);
    try w.int(u32, 0);
    try b.appendSlice(gpa, "PREVIEW");
}

test "photo information is kept without the location" {
    for ([_]std.builtin.Endian{ .little, .big }) |order| {
        var info: std.ArrayList(u8) = .empty;
        defer info.deinit(gpa);
        try photoInfo(&info, order);
        try t.expectEqual(179, info.items.len);
        try t.expect(exif.valid(info.items) and exif.located(info.items));
        const without = try exif.clean(gpa, info.items, false, 640, 480);
        defer gpa.free(without);
        try t.expect(!exif.located(without) and exif.valid(without));
        try t.expectEqual(null, std.mem.indexOf(u8, without, "degrees"));
        try t.expectEqual(null, std.mem.indexOf(u8, without, "PREVIEW"));
        try t.expect(std.mem.indexOf(u8, without, "Kamera1") != null);
        try t.expectEqual(3, std.mem.readInt(u16, without[8..10], order));
        // Upright, and with the new size. The list ends after three entries.
        try t.expectEqual(1, std.mem.readInt(u16, without[30..32], order));
        try t.expectEqual(112, std.mem.readInt(u32, without[42..46], order));
        try t.expectEqual(0, std.mem.readInt(u32, without[46..50], order));
        try t.expectEqual(640, std.mem.readInt(u32, without[122..126], order));
        try t.expectEqual(480, std.mem.readInt(u16, without[134..136], order));
        const with = try exif.clean(gpa, info.items, true, 640, 480);
        defer gpa.free(with);
        try t.expect(exif.located(with) and std.mem.indexOf(u8, with, "degrees") != null and std.mem.indexOf(u8, with, "PREVIEW") == null);
        inline for (.{ "plain.png", "plain.jpg", "plain.webp", "lossless.webp" }) |name| {
            const file = @embedFile("samples/" ++ name);
            const before = try probe.probe(file);
            const out = try exif.insert(gpa, file, without);
            defer gpa.free(out);
            try t.expectEqual(before, try probe.probe(out));
            try t.expectEqualSlices(u8, without, exif.find(out).?);
        }
    }
    try t.expectError(error.Unsupported, exif.insert(gpa, "GIF89a", "x"));
}

test "damaged photo information does no harm" {
    var random: std.Random.DefaultPrng = .init(11);
    const r = random.random();
    var info: std.ArrayList(u8) = .empty;
    defer info.deinit(gpa);
    try photoInfo(&info, .little);
    const buf = try gpa.dupe(u8, info.items);
    defer gpa.free(buf);
    for (0..4000) |k| {
        @memcpy(buf, info.items);
        for (0..1 + k % 5) |_| buf[r.uintLessThan(usize, buf.len)] = if (k % 2 == 0) r.int(u8) else r.uintLessThan(u8, 180);
        const cut = buf[0..if (k % 3 == 0) r.uintLessThan(usize, buf.len) else buf.len];
        if (!exif.valid(cut)) {
            try t.expectError(error.BadFile, exif.clean(gpa, cut, false, 5, 5));
            continue;
        }
        const out = try exif.clean(gpa, cut, false, 5, 5);
        defer gpa.free(out);
        try t.expect(!exif.located(out));
    }
    inline for (.{ "plain.png", "plain.jpg", "plain.webp" }) |name| {
        const file = @embedFile("samples/" ++ name);
        for (0..file.len) |n| try t.expectEqual(null, exif.find(file[0..n]));
    }
}

test "photo information stays in documents" {
    var info: std.ArrayList(u8) = .empty;
    defer info.deinit(gpa);
    try photoInfo(&info, .big);
    var s = try new(10, 10, .{ 255, 255, 255 });
    defer s.deinit();
    @constCast(cur(&s)).info = try gpa.dupe(u8, info.items);
    try run(&s, "layer.add", .{});
    try t.expectEqualSlices(u8, info.items, cur(&s).info);
    const bytes = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(bytes);
    var d = try format.load(gpa, bytes);
    defer d.deinit(gpa);
    try t.expectEqualSlices(u8, info.items, d.info);
}

test "AVIF files are recognized" {
    const file = "\x00\x00\x00\x18ftypavif\x00\x00\x00\x00avifmif1\x00\x00\x00\x30meta\x00\x00\x00\x00\x00\x00\x00\x24iprp\x00\x00\x00\x1cipco\x00\x00\x00\x14ispe\x00\x00\x00\x00\x00\x00\x01\x40\x00\x00\x00\xf0";
    try t.expectEqual(probe.Info{ .format = .avif, .width = 320, .height = 240 }, try probe.probe(file));
    for (12..file.len) |n| try t.expectError(error.BadFile, probe.probe(file[0..n]));
}

test "a layer is exported with what is clipped to it" {
    var s = try new(60, 40, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 10, .shape = .{ .kind = "rectangle", .width = 20, .height = 20, .fill = [3]u8{ 200, 0, 0 } } });
    try run(&s, "layer.add_shape", .{ .x = 20, .y = 0, .shape = .{ .kind = "rectangle", .width = 40, .height = 40, .fill = [3]u8{ 0, 200, 0 } } });
    try run(&s, "layer.set", .{ .id = 3, .clip = true });
    var size: [2]i32 = undefined;
    const px = try exported(cur(&s), .rgba, .{ .layer = 2, .trim = true }, &size);
    defer gpa.free(px);
    try t.expectEqual([2]i32{ 20, 20 }, size);
    try t.expectEqualSlices(u8, &.{ 200, 0, 0, 255 }, px[0..4]);
    try t.expectEqualSlices(u8, &.{ 0, 200, 0, 255 }, px[15 * 4 ..][0..4]);
}

test "pixels become a file" {
    var px: [30 * 20 * 4]u8 = undefined;
    for (&px, 0..) |*v, i| v.* = if (i % 4 == 3 and i % 5 > 0) 255 else @truncate(i * 7);
    const j = try jobs.Job.of(gpa, &px, 30, 20, .tiff);
    defer j.destroy();
    const file = while (true) if (try j.step()) |f| break f;
    defer gpa.free(file);
    var p = try tiff.read(gpa, file);
    defer p.deinit(gpa);
    try t.expectEqualSlices(u8, &px, p.px);
    try t.expectError(error.InvalidParams, jobs.Job.of(gpa, &px, 30, 21, .png));
    try t.expectError(error.InvalidParams, jobs.Job.of(gpa, &px, 30, 20, .psd));
}

test "a slice from the selection" {
    var s = try new(60, 40, .{ 255, 255, 255 });
    defer s.deinit();
    try t.expectError(error.NoSelection, run(&s, "slices.add_selection", .{ .name = "A" }));
    try run(&s, "select.rectangle", .{ .x = 10, .y = 5, .width = 20, .height = 10 });
    try run(&s, "slices.add_selection", .{ .name = "A" });
    try t.expectEqualDeep(doc.Slice{ .name = "A", .x = 10, .y = 5, .width = 20, .height = 10 }, cur(&s).slices.items[0]);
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
    for (identity[0], 0..) |v, i| try t.expectEqual(i, v);
    const l = (adj.Adjustment{ .levels = .{ .in_black = 50, .in_white = 200 } }).table();
    try t.expectEqual([3]u8{ 0, 128, 255 }, .{ l[0][50], l[1][125], l[2][200] });
    var c: adj.Curve = .{ .len = 3 };
    c.points[0..3].* = .{ .{ .x = 0, .y = 0 }, .{ .x = 128, .y = 200 }, .{ .x = 255, .y = 255 } };
    const k = (adj.Adjustment{ .curves = .{ .all = c } }).table()[0];
    try t.expectEqual(200, k[128]);
    for (1..256) |i| try t.expect(k[i] >= k[i - 1]);
    const h: adj.Adjustment = .{ .hue_saturation = .{ .hue = 120 } };
    const g = h.apply(&(adj.Adjustment{ .levels = .{} }).fine(), .{ 1, 0, 0 });
    try t.expectApproxEqAbs(1, g[1], 1e-5);
    try t.expectApproxEqAbs(0, g[0], 1e-5);

    var s = try new(4, 4, .{ 100, 100, 100 });
    defer s.deinit();
    const before = cur(&s).nodes.items[0].pixels.tiles.get(.{ .x = 0, .y = 0 }).?.data.ptr;
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .in_white = 200 } } });
    try t.expectEqual([4]u8{ 128, 128, 128, 255 }, try pixel(&s, 0, 0));
    try t.expectEqual(before, cur(&s).nodes.items[0].pixels.tiles.get(.{ .x = 0, .y = 0 }).?.data.ptr);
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

test "crop to the selection" {
    var s = try new(20, 20, .{ 1, 2, 3 });
    defer s.deinit();
    try t.expectError(error.NoSelection, run(&s, "document.crop_to_selection", .{}));
    try run(&s, "select.rectangle", .{ .x = 5, .y = 6, .width = 7, .height = 8 });
    try run(&s, "document.crop_to_selection", .{});
    try t.expectEqual([2]i32{ 7, 8 }, .{ cur(&s).w, cur(&s).h });
    try t.expectEqual(-5, cur(&s).nodes.items[0].x);
    try t.expectEqual(null, cur(&s).selection);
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

test "documents can change places" {
    var s: Session = .{ .gpa = gpa };
    defer s.deinit();
    try run(&s, "document.create", .{ .width = 8, .height = 8, .name = "A" });
    try run(&s, "document.create", .{ .width = 8, .height = 8, .name = "B" });
    try run(&s, "document.create", .{ .width = 8, .height = 8, .name = "C" });
    const a = s.docs.items[0].id;
    const b = s.docs.items[1].id;
    const c = s.docs.items[2].id;
    try t.expectEqual(c, s.docs.items[s.active].id);
    try run(&s, "document.order", .{ .id = a, .to = 2 });
    try t.expectEqualSlices(u32, &.{ b, c, a }, &.{ s.docs.items[0].id, s.docs.items[1].id, s.docs.items[2].id });
    try t.expectEqual(c, s.docs.items[s.active].id);
    try run(&s, "document.order", .{ .id = a, .to = 0 });
    try t.expectEqualSlices(u32, &.{ a, b, c }, &.{ s.docs.items[0].id, s.docs.items[1].id, s.docs.items[2].id });
    try t.expectEqual(c, s.docs.items[s.active].id);
    try run(&s, "document.activate", .{ .id = a });
    try run(&s, "document.order", .{ .id = a, .to = 1 });
    try t.expectEqual(a, s.docs.items[s.active].id);
    try t.expectError(error.NoDocument, run(&s, "document.order", .{ .id = a, .to = 9 }));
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
    // Only about the text; the group passes through.
    try t.expectEqual(1, w.len);
    try t.expect(g.through);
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

fn finishJob(j: *jobs.Job, steps: ?*usize) ![]u8 {
    var last: f64 = 0;
    while (true) {
        if (steps) |n| n.* += 1;
        if (try j.step()) |out| return out;
        const p = j.progress();
        try t.expect(p >= last and p <= 1);
        last = p;
    }
}

test "jobs work on a snapshot in short steps" {
    var s = try rich();
    defer s.deinit();
    const before = try image(&s);
    defer gpa.free(before);
    const j = try jobs.Job.create(gpa, cur(&s), .rgba, 1, null);
    defer j.destroy();
    _ = try j.step();
    try run(&s, "layer.delete", .{ .id = 1 });
    var steps: usize = 0;
    const out = try finishJob(j, &steps);
    defer gpa.free(out);
    try t.expectEqualSlices(u8, before, out);
    try t.expect(steps > 5);

    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    const k = try jobs.Job.create(gpa, cur(&s), .save, 1, null);
    defer k.destroy();
    const saved = try finishJob(k, null);
    defer gpa.free(saved);
    try t.expectEqualSlices(u8, file, saved);
}

test "flattening for export fills transparency, and scaling keeps the size" {
    var s = try new(20, 10, null);
    defer s.deinit();
    const j = try jobs.Job.create(gpa, cur(&s), .rgba, 0.5, .{ 255, 0, 10 });
    defer j.destroy();
    const out = try finishJob(j, null);
    defer gpa.free(out);
    try t.expectEqual(10 * 5 * 4, out.len);
    try t.expectEqual([4]u8{ 255, 0, 10, 255 }, out[0..4].*);
    try t.expectError(error.InvalidParams, jobs.Job.create(gpa, cur(&s), .png, 0, null));
}

fn tones(a: adj.Adjustment) adj.Table {
    std.debug.assert(a.valid());
    return a.table();
}

test "adjustments that map tones" {
    const i = tones(.{ .invert = .{} });
    try t.expectEqual([2]u8{ 255, 55 }, .{ i[0][0], i[2][200] });
    const p = tones(.{ .posterize = .{ .levels = 4 } });
    try t.expectEqual([4]u8{ 0, 85, 170, 255 }, .{ p[0][63], p[0][64], p[0][191], p[0][192] });
    // One stop doubles the light: 0.5 of full light is 188 in sRGB.
    const e = tones(.{ .exposure = .{ .stops = -1 } });
    try t.expectEqual(188, e[1][255]);
    for (tones(.{ .exposure = .{} })[0], 0..) |v, x| try t.expectEqual(x, v);
    const b = tones(.{ .color_balance = .{ .mid_red = 100, .high_blue = -100 } });
    try t.expect(b[0][128] > 145 and b[0][0] == 0 and b[0][255] == 255);
    try t.expectEqual(128, b[1][128]);
    try t.expectEqual(204, b[2][255]);
    for (0..3) |c| for (1..256) |x| try t.expect(b[c][x] >= b[c][x - 1]);
}

test "levels for each channel come before those for all" {
    const l = tones(.{ .levels = .{ .out_black = 50, .channels = .{ .{ .in_black = 100 }, .{ .gamma = 2 }, .{ .out_white = 0 } } } });
    try t.expectEqual([3]u8{ 50, 50, 50 }, .{ l[0][100], l[1][0], l[2][255] });
    try t.expectEqual([2]u8{ 255, 255 }, .{ l[0][255], l[1][255] });
    try t.expect(l[1][64] > l[0][164] - 50 and l[0][90] == 50);
    // Settings from before the channels existed mean the same as they did.
    const old = try std.json.parseFromSlice(commands.Settings, gpa, "{\"levels\":{\"in_black\":20,\"gamma\":1.5}}", .{});
    defer old.deinit();
    const a = try commands.parseSettings(old.value);
    try t.expectEqual(tones(.{ .levels = .{ .in_black = 20, .gamma = 1.5 } }), a.table());
    try t.expect(!(adj.Adjustment{ .levels = .{ .channels = .{ .{}, .{ .in_black = 255 }, .{} } } }).valid());
}

test "curves for each channel come before the one for all" {
    const text = "{\"curves\":{\"points\":[{\"x\":0,\"y\":255},{\"x\":255,\"y\":0}],\"channels\":[[{\"x\":0,\"y\":100},{\"x\":255,\"y\":100}],[{\"x\":0,\"y\":0},{\"x\":255,\"y\":255}],[{\"x\":0,\"y\":0},{\"x\":255,\"y\":51}]]}}";
    const s = try std.json.parseFromSlice(commands.Settings, gpa, text, .{});
    defer s.deinit();
    const a = try commands.parseSettings(s.value);
    const c = a.table();
    try t.expectEqual([3]u8{ 155, 255, 255 }, .{ c[0][0], c[1][0], c[2][0] });
    try t.expectEqual([3]u8{ 155, 0, 204 }, .{ c[0][255], c[1][255], c[2][255] });
    // What the state and files hold gives the same again.
    try t.expectEqual(c, (try commands.parseSettings(commands.settingsOf(&a))).table());
    const old = try std.json.parseFromSlice(commands.Settings, gpa, "{\"curves\":{\"points\":[{\"x\":0,\"y\":30},{\"x\":255,\"y\":255}]}}", .{});
    defer old.deinit();
    const b = (try commands.parseSettings(old.value)).table();
    try t.expectEqual([2]u8{ 30, 30 }, .{ b[0][0], b[2][0] });
    var bad = s.value;
    bad.curves.channels.?[1] = &.{.{ .x = 0, .y = 0 }};
    try t.expectError(error.InvalidParams, commands.parseSettings(bad));
}

test "gradient maps can have colors in between" {
    const Case = struct { []const u8, ?[3][3]u8 };
    // The colors at 0, 64 and 200.
    for ([_]Case{
        .{ "{\"from\":[0,0,0],\"to\":[255,255,255]}", .{ @splat(0), @splat(64), @splat(200) } },
        .{ "{\"from\":[0,0,0],\"to\":[255,255,255],\"stops\":[{\"at\":128,\"color\":[128,128,128]}]}", .{ @splat(0), @splat(64), @splat(200) } },
        .{ "{\"from\":[0,0,0],\"to\":[0,0,255],\"stops\":[{\"at\":64,\"color\":[200,0,0]},{\"at\":145,\"color\":[0,100,0]}]}", .{ .{ 0, 0, 0 }, .{ 200, 0, 0 }, .{ 0, 50, 128 } } },
        .{ "{\"stops\":[{\"at\":90,\"color\":[0,0,0]},{\"at\":90,\"color\":[0,0,0]}]}", null },
        .{ "{\"stops\":[{\"at\":0,\"color\":[0,0,0]}]}", null },
        .{ "{\"stops\":[{\"at\":9,\"color\":[0,300,0]}]}", null },
    }) |c| {
        var buf: [300]u8 = undefined;
        const s = try std.json.parseFromSlice(commands.Settings, gpa, try std.fmt.bufPrint(&buf, "{{\"gradient_map\":{s}}}", .{c[0]}), .{});
        defer s.deinit();
        const want = c[1] orelse {
            try t.expectError(error.InvalidParams, commands.parseSettings(s.value));
            continue;
        };
        const a = try commands.parseSettings(s.value);
        const table = a.table();
        for (want, [_]usize{ 0, 64, 200 }) |color, x| try t.expectEqual(color, .{ table[0][x], table[1][x], table[2][x] });
        try t.expectEqual(table, (try commands.parseSettings(commands.settingsOf(&a))).table());
    }
}

test "warmth and tint change the light" {
    const f: adj.Adjustment = .{ .photo_filter = .{ .color = .{ 236, 138, 0 }, .density = 60 } };
    const c: bl.Rgb = .{ 0.3, 0.5, 0.6 };
    const colored = f.apply(&f.fine(), c);
    try t.expectApproxEqAbs(bl.lum(c), bl.lum(colored), 1e-4);
    try t.expect(colored[0] > c[0] and colored[2] < c[2]);
    try t.expect(!(adj.Adjustment{ .photo_filter = .{ .color = .{ 256, 0, 0 } } }).valid());
    // Warmth changes the color of light: red rises, blue falls, and black stays.
    for (tones(.{ .temperature = .{} })) |table| for (table, 0..) |v, x| try t.expectEqual(x, v);
    const warm = tones(.{ .temperature = .{ .warmth = 60 } });
    try t.expect(warm[0][128] > 128 and warm[2][128] < 128 and warm[0][0] == 0);
    const cold = tones(.{ .temperature = .{ .warmth = -60 } });
    try t.expect(cold[0][128] < 128 and cold[2][128] > 128);
    const pink = tones(.{ .temperature = .{ .tint = 60 } });
    try t.expect(pink[1][128] < 128 and pink[0][128] > 128 and pink[0][128] == pink[2][128]);
    // Gray keeps its brightness.
    for ([_]*const adj.Table{ &warm, &cold, &pink }) |g| {
        const light = 0.2126 * linear(g[0][128]) + 0.7152 * linear(g[1][128]) + 0.0722 * linear(g[2][128]);
        try t.expectApproxEqAbs(linear(128), light, 0.004);
    }
}

fn linear(v: u8) f32 {
    return std.math.pow(f32, (@as(f32, @floatFromInt(v)) / 255 + 0.055) / 1.055, 2.4);
}

test "adjustments that mix channels" {
    const Case = struct { adj.Adjustment, bl.Rgb, bl.Rgb };
    for ([_]Case{
        .{ .{ .threshold = .{ .level = 128 } }, .{ 0.6, 0.6, 0.6 }, .{ 1, 1, 1 } },
        .{ .{ .threshold = .{ .level = 128 } }, .{ 1, 0, 1 }, .{ 0, 0, 0 } },
        .{ .{ .black_white = .{ .red = 100, .green = 0, .blue = 0 } }, .{ 0.8, 0.1, 0.4 }, .{ 0.8, 0.8, 0.8 } },
        .{ .{ .gradient_map = .{ .from = .{ 255, 0, 0 }, .to = .{ 0, 0, 255 } } }, .{ 1, 1, 1 }, .{ 0, 0, 1 } },
        .{ .{ .vibrance = .{ .saturation = -100 } }, .{ 1, 0, 0 }, .{ 0.3, 0.3, 0.3 } },
        .{ .{ .vibrance = .{ .vibrance = 100 } }, .{ 1, 0, 0 }, .{ 1, 0, 0 } },
        .{ .{ .channel_mixer = .{} }, .{ 0.2, 0.5, 0.9 }, .{ 0.2, 0.5, 0.9 } },
        // Reds turn green, half of the way at the soft end of the range, while other hues and gray stay exact.
        .{ .{ .hue_saturation = .{ .hue = 120, .center = 0, .width = 60, .soft = 30 } }, .{ 1, 0, 0 }, .{ 0, 1, 0 } },
        .{ .{ .hue_saturation = .{ .hue = 120, .center = 350, .width = 60, .soft = 30 } }, .{ 1, 0, 0 }, .{ 0, 1, 0 } },
        .{ .{ .hue_saturation = .{ .saturation = -100, .center = 0, .width = 60, .soft = 60 } }, .{ 1, 1, 0 }, .{ 0.75, 0.75, 0.25 } },
        .{ .{ .hue_saturation = .{ .hue = 120, .center = 0, .width = 60, .soft = 30 } }, .{ 0.1, 0.2, 0.9 }, .{ 0.1, 0.2, 0.9 } },
        .{ .{ .hue_saturation = .{ .lightness = 50, .center = 0, .width = 60, .soft = 30 } }, .{ 0.4, 0.4, 0.4 }, .{ 0.4, 0.4, 0.4 } },
        .{ .{ .photo_filter = .{ .color = .{ 255, 0, 0 }, .density = 0 } }, .{ 0.2, 0.5, 0.9 }, .{ 0.2, 0.5, 0.9 } },
        .{ .{ .photo_filter = .{ .color = .{ 255, 0, 0 }, .density = 50, .keep = false } }, .{ 0.2, 0.5, 0.9 }, .{ 0.2, 0.25, 0.45 } },
        // Red and blue change places.
        .{ .{ .channel_mixer = .{ .red_red = 0, .red_blue = 100, .blue_blue = 0, .blue_red = 100 } }, .{ 0.2, 0.5, 0.9 }, .{ 0.9, 0.5, 0.2 } },
        .{ .{ .channel_mixer = .{ .green_red = 50, .green_add = -10, .blue_blue = 200 } }, .{ 0.2, 0.5, 0.9 }, .{ 0.2, 0.5, 1 } },
    }) |c| {
        const table = c[0].fine();
        const out = c[0].apply(&table, c[1]);
        for (out, c[2]) |a, b| try t.expectApproxEqAbs(b, a, 0.003);
    }
    try t.expect(!(adj.Adjustment{ .posterize = .{ .levels = 1 } }).valid());
    try t.expect(!(adj.Adjustment{ .exposure = .{ .gamma = std.math.nan(f32) } }).valid());
}

/// A 41 × 41 document with one white pixel in the middle of a transparent layer.
fn dot() !Session {
    var s = try new(41, 41, null);
    errdefer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 20, .y = 20, .width = 1, .height = 1 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 255, 255 } });
    try run(&s, "select.none", .{});
    return s;
}

test "Gaussian blur spreads evenly and keeps the total" {
    var s = try dot();
    defer s.deinit();
    try run(&s, "filter.gaussian_blur", .{ .layer = 1, .settings = .{ .radius = 1.5 } });
    var sum: f64 = 0;
    var spread: f64 = 0;
    const p = &cur(&s).nodes.items[0].pixels;
    var y: i32 = 0;
    while (y < 41) : (y += 1) {
        var x: i32 = 0;
        while (x < 41) : (x += 1) {
            const c = p.rgba(x, y);
            if (c[3] > 0) try t.expect(c[0] >= 250); // color does not darken towards the edge
            sum += @floatFromInt(c[3]);
            spread += @as(f64, @floatFromInt(c[3])) * @as(f64, @floatFromInt((x - 20) * (x - 20)));
        }
    }
    try t.expectApproxEqAbs(255, sum, 14);
    try t.expectApproxEqAbs(1.5, @sqrt(spread / sum), 0.15);
    try t.expectEqual(p.rgba(18, 20), p.rgba(20, 22));
}

test "blurring a layer that fills the canvas does not fade its edges" {
    var s = try new(30, 30, .{ 10, 200, 90 });
    defer s.deinit();
    inline for (.{ .{ "filter.gaussian_blur", .{ .radius = 8 } }, .{ "filter.motion_blur", .{ .distance = 12, .angle = 30 } }, .{ "filter.median", .{ .radius = 3 } }, .{ "filter.sharpen", .{ .amount = 200 } }, .{ "filter.pixelate", .{ .size = 7 } } }) |f| {
        try run(&s, f[0], .{ .layer = 1, .settings = f[1] });
        for ([_][2]i32{ .{ 0, 0 }, .{ 29, 29 }, .{ 15, 0 } }) |q| try t.expectEqual([4]u8{ 10, 200, 90, 255 }, try pixel(&s, q[0], q[1]));
    }
}

test "filters stay inside the selection and reach masks" {
    var s = try new(40, 40, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 20, .height = 40 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 0, 0, 0 } });
    try run(&s, "mask.add", .{ .id = 1 });
    try run(&s, "filter.gaussian_blur", .{ .layer = 1, .settings = .{ .radius = 4 } });
    try t.expect(cur(&s).nodes.items[0].pixels.rgba(19, 20)[0] > 60);
    try t.expectEqual([4]u8{ 255, 255, 255, 255 }, cur(&s).nodes.items[0].pixels.rgba(20, 20));
    try run(&s, "select.none", .{});
    try run(&s, "filter.gaussian_blur", .{ .layer = 1, .target = "mask", .settings = .{ .radius = 4 } });
    const edge = cur(&s).nodes.items[0].mask.?.byte(20, 20);
    try t.expect(edge > 80 and edge < 170);
}

test "shadows and highlights depend on the surroundings" {
    // Left dark with one lighter pixel, right bright.
    var s = try new(200, 60, .{ 40, 40, 40 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 100, .y = 0, .width = 100, .height = 60 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 220, 210, 200 } });
    try run(&s, "select.rectangle", .{ .x = 30, .y = 30, .width = 1, .height = 1 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 220, 210, 200 } });
    try run(&s, "select.none", .{});
    try run(&s, "filter.shadows_highlights", .{ .layer = 1, .settings = .{ .shadows = 0, .highlights = 0, .radius = 5 } });
    try t.expectEqual([4]u8{ 40, 40, 40, 255 }, try pixel(&s, 60, 30));
    try run(&s, "filter.shadows_highlights", .{ .layer = 1, .settings = .{ .shadows = 100, .highlights = 0, .radius = 5 } });
    try t.expect((try pixel(&s, 60, 30))[0] > 60);
    try t.expectEqual([4]u8{ 220, 210, 200, 255 }, try pixel(&s, 170, 30));
    // The same color, in dark surroundings, gets lighter.
    try t.expect((try pixel(&s, 30, 30))[0] > 222);
    try s.undo();
    try run(&s, "filter.shadows_highlights", .{ .layer = 1, .settings = .{ .shadows = 0, .highlights = 100, .radius = 5 } });
    const c = try pixel(&s, 170, 30);
    try t.expect(c[0] < 215 and c[0] > c[1] and c[1] > c[2]);
    try t.expectEqual([4]u8{ 40, 40, 40, 255 }, try pixel(&s, 60, 30));
    // Middle gray, black and white stay.
    for ([_]u16{ 0, 128, 255 }) |v| {
        try run(&s, "paint.fill", .{ .layer = 1, .color = .{ v, v, v } });
        try run(&s, "filter.shadows_highlights", .{ .layer = 1, .settings = .{ .shadows = 100, .highlights = 100, .radius = 5 } });
        try t.expectEqual(v, (try pixel(&s, 60, 30))[0]);
    }
}

test "other filters" {
    var s = try new(32, 32, .{ 100, 100, 100 });
    defer s.deinit();
    // Noise differs between pixels, repeats exactly, and is even.
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 20, .seed = 5 } });
    const a = try image(&s);
    defer gpa.free(a);
    try s.undo();
    try run(&s, "filter.noise", .{ .layer = 1, .settings = .{ .amount = 20, .seed = 5 } });
    const b = try image(&s);
    defer gpa.free(b);
    try t.expectEqualSlices(u8, a, b);
    var sum: u32 = 0;
    for (0..32 * 32) |i| sum += a[i * 4];
    try t.expectApproxEqAbs(100, @as(f32, @floatFromInt(sum)) / 1024, 3);
    try t.expect(!std.mem.eql(u8, a[0..4], a[4..8]) or !std.mem.eql(u8, a[4..8], a[8..12]));
    try t.expectEqual(a[0], a[1]); // gray by default
    // A median removes a single odd pixel.
    try s.undo();
    try run(&s, "select.rectangle", .{ .x = 9, .y = 9, .width = 1, .height = 1 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 0, 0 } });
    try run(&s, "select.none", .{});
    try run(&s, "filter.median", .{ .layer = 1, .settings = .{ .radius = 1 } });
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 9, 9));
    try s.undo();
    try run(&s, "filter.pixelate", .{ .layer = 1, .settings = .{ .size = 5 } });
    try t.expectEqual([4]u8{ 106, 96, 96, 255 }, try pixel(&s, 5, 5));
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 4, 5));
    try s.undo();
    try run(&s, "filter.find_edges", .{ .layer = 1 });
    try t.expectEqual([4]u8{ 255, 255, 255, 255 }, try pixel(&s, 20, 20));
    try t.expect((try pixel(&s, 8, 9))[0] < 200);
    try s.undo();
    try run(&s, "filter.emboss", .{ .layer = 1 });
    try t.expectEqual([4]u8{ 128, 128, 128, 255 }, try pixel(&s, 20, 20));
    try t.expectError(error.InvalidParams, run(&s, "filter.gaussian_blur", .{ .layer = 1, .settings = .{ .radius = -1 } }));
    try run(&s, "layer.set", .{ .id = 1, .locked = true });
    try t.expectError(error.LayerLocked, run(&s, "filter.emboss", .{ .layer = 1 }));
}

test "stored colors are written as numbers" {
    var s = try new(4, 4, .{ 255, 255, 255 });
    defer s.deinit();
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .gradient_map = .{ .from = .{ 65, 66, 67 }, .to = .{ 0, 0, 0 } } } });
    const text = try std.json.Stringify.valueAlloc(gpa, commands.settingsOf(&cur(&s).nodes.items[1].adjustment.?), .{});
    defer gpa.free(text);
    try t.expectEqualStrings("{\"gradient_map\":{\"from\":[65,66,67],\"to\":[0,0,0],\"stops\":[]}}", text);
    try t.expectError(error.InvalidParams, run(&s, "layer.add_adjustment", .{ .settings = .{ .gradient_map = .{ .from = .{ 256, 0, 0 } } } }));
}

test "a plain fill gives the same result as a fill through a full selection" {
    inline for (.{ .{ .layer = 1, .color = .{ 9, 80, 200 } }, .{ .layer = 1, .erase = true }, .{ .layer = 1, .target = "mask", .color = .{ 9, 80, 200 } } }) |brush| {
        var s = try new(300, 270, .{ 50, 60, 70 });
        defer s.deinit();
        try run(&s, "mask.add", .{ .id = 1 });
        try run(&s, "layer.move", .{ .id = 1, .dx = 13, .dy = -300 });
        try run(&s, "paint.fill", brush);
        const a = try cur(&s).clone(gpa);
        var plain = a;
        defer plain.deinit(gpa);
        try s.undo();
        try run(&s, "select.all", .{});
        try run(&s, "paint.fill", brush);
        const n = &cur(&s).nodes.items[0];
        const m = &plain.nodes.items[0];
        const area: tile.Rect = .{ .x = -50, .y = -50, .w = 400, .h = 700 };
        try t.expect(n.pixels.eql(&m.pixels, area));
        try t.expect(n.mask.?.eql(&m.mask.?, area));
    }
}

test "gradients" {
    var s = try new(101, 11, null);
    defer s.deinit();
    const brush = .{ .layer = 1, .color = .{ 0, 0, 0 } };
    try run(&s, "paint.gradient", .{ .brush = brush, .from = .{ 0, 5 }, .to = .{ 101, 5 }, .end = .{ 200, 100, 0 } });
    try t.expectEqual([4]u8{ 100, 50, 0, 255 }, try pixel(&s, 50, 2));
    try t.expect((try pixel(&s, 0, 0))[0] <= 1 and (try pixel(&s, 100, 0))[0] >= 199);
    try s.undo();
    try run(&s, "select.rectangle", .{ .x = 40, .y = 0, .width = 61, .height = 11 });
    try run(&s, "paint.gradient", .{ .brush = brush, .kind = "radial", .from = .{ 50.5, 5.5 }, .to = .{ 60.5, 5.5 }, .end = .{ 0, 0, 0 }, .end_opacity = 0 });
    try t.expectEqual([4]u8{ 0, 0, 0, 255 }, try pixel(&s, 50, 5));
    try t.expectEqual(128, (try pixel(&s, 55, 5))[3]);
    try t.expectEqual(0, (try pixel(&s, 80, 5))[3]);
    try t.expectEqual(0, (try pixel(&s, 39, 5))[3]);
    try t.expectError(error.InvalidParams, run(&s, "paint.gradient", .{ .brush = brush, .from = .{ 5, 5 }, .to = .{ 5, 5 }, .end = .{ 0, 0, 0 } }));
}

test "shape layers stay editable and sharp" {
    var s = try new(100, 100, null);
    defer s.deinit();
    const red = .{ 255, 0, 0 };
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 20, .shape = .{ .kind = "rectangle", .width = 30, .height = 40, .fill = red, .stroke = .{ 0, 0, 255 }, .stroke_width = 3 } });
    try t.expectEqual([4]u8{ 0, 0, 255, 255 }, try pixel(&s, 10, 20));
    try t.expectEqual([4]u8{ 0, 0, 255, 255 }, try pixel(&s, 39, 59));
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, 13, 23));
    try t.expectEqual(0, (try pixel(&s, 40, 30))[3]);
    // Enlarging draws the shape again, so that its edges stay exact.
    try run(&s, "layer.transform", .{ .id = 2, .scale_x = 2, .scale_y = 0.5 });
    try t.expectEqual(0, (try pixel(&s, 40, 29))[3]);
    try t.expectEqual(255, (try pixel(&s, 40, 30))[3]);
    try t.expectError(error.Generated, run(&s, "paint.fill", .{ .layer = 2 }));
    try run(&s, "layer.set_shape", .{ .id = 2, .shape = .{ .kind = "ellipse", .width = 40, .height = 40, .fill = red } });
    try t.expectEqual(0, (try pixel(&s, 0, 31))[3]);
    // An ellipse of 80 × 20 pixels after the transform, moved fully onto the canvas.
    try run(&s, "layer.move", .{ .id = 2, .dx = 10, .dy = 0 });
    var sum: f64 = 0;
    const all = try image(&s);
    defer gpa.free(all);
    for (0..100 * 100) |i| sum += @floatFromInt(all[i * 4 + 3]);
    try t.expectApproxEqRel(std.math.pi * 40 * 10, sum / 255, 0.01);
    try run(&s, "layer.rasterize", .{ .id = 2 });
    try t.expectEqual(null, cur(&s).nodes.items[1].source);
    try run(&s, "paint.fill", .{ .layer = 2 });
    try run(&s, "layer.add_shape", .{ .x = 0, .y = 50, .shape = .{ .kind = "line", .width = 100, .height = 0, .stroke = red, .stroke_width = 4 } });
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, 50, 51));
    try t.expectError(error.InvalidParams, run(&s, "layer.add_shape", .{ .shape = .{ .kind = "rectangle", .width = 0, .height = 5, .fill = red } }));
}

const sans = @embedFile("test_font");

test "text layers" {
    defer font.clear(gpa);
    var s = try new(300, 120, null);
    defer s.deinit();
    const params = .{ .x = 10, .y = 10, .text = .{ .text = "Hi", .font = "Liberation Sans", .size = 64, .color = .{ 0, 0, 0 } } };
    try t.expectError(error.NoFont, run(&s, "layer.add_text", params));
    try t.expectEqualStrings("Liberation Sans", try font.add(gpa, sans));
    try run(&s, "layer.add_text", params);
    // The dot of the i ends at 1484 of 2048 units, and the baseline lies 1854 units below the top.
    const one = transform.extent(cur(&s), 2).?;
    try t.expectApproxEqAbs(10 + 64.0 * (1854.0 - 1484.0) / 2048.0, @as(f64, @floatFromInt(one.y)), 1.5);
    try t.expectApproxEqAbs(64.0 * 1484.0 / 2048.0, @as(f64, @floatFromInt(one.h)), 2.5);
    try run(&s, "layer.set_text", .{ .id = 2, .text = .{ .text = "Hi\nHi", .font = "Liberation Sans", .size = 32, .alignment = "center", .color = .{ 9, 9, 9 } } });
    const two = transform.extent(cur(&s), 2).?;
    try t.expect(two.h > one.h and two.x < 10);
    try t.expectApproxEqAbs(10, @as(f64, @floatFromInt(two.x)) + @as(f64, @floatFromInt(two.w)) / 2, 2);
    // The file keeps the text and its pixels, also where the font is missing.
    const before = try image(&s);
    defer gpa.free(before);
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    font.clear(gpa);
    try s.addDocument(try format.load(gpa, file), "copy");
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
    try t.expectEqualStrings("Hi\nHi", cur(&s).nodes.items[1].source.?.what.text.text);
    try t.expectError(error.NoFont, run(&s, "layer.transform", .{ .id = 2, .rotate = 10 }));
    try run(&s, "layer.move", .{ .id = 2, .dx = 5, .dy = 5 });
}

fn wide(all: []const letters.Letter, line: u32) f64 {
    var from: f64 = std.math.inf(f64);
    var to: f64 = -std.math.inf(f64);
    for (all) |l| if (l.line == line and !l.space) {
        from = @min(from, l.at[0]);
        to = @max(to, l.at[0] + l.width);
    };
    return to - from;
}

test "text wraps in a box, with paragraph settings" {
    defer font.clear(gpa);
    const name = try font.add(gpa, sans);
    var v: source.Text = .{ .text = "The quick brown fox jumps over the lazy dog, incomprehensibilities included.\nNext", .font = name, .size = 20, .width = 120 };
    for ([_]f32{ 120, 60, 200, 1 }) |width| {
        v.width = width;
        const all = try letters.layout(gpa, v);
        defer gpa.free(all);
        const last = all[all.len - 1].line;
        try t.expect(last >= 4);
        for (0..last + 1) |i| if (width > 1) try t.expect(wide(all, @intCast(i)) <= width + 1e-6);
        // Every character is there, in order, also in words that are cut.
        try t.expectEqual(v.text.len - 1, all.len);
    }
    // Lines are 24 pixels apart, and paragraphs 24 + 5 + 7. Only the first line of each moves.
    v = .{ .text = "aa aa aa aa\nbb", .font = name, .size = 20, .width = 62, .before = 5, .after = 7, .indent = 10 };
    const all = try letters.layout(gpa, v);
    defer gpa.free(all);
    const top = 20.0 * 1854.0 / 2048.0;
    try t.expectApproxEqAbs(top, all[0].at[1], 1e-4);
    try t.expectApproxEqAbs(10, all[0].at[0], 1e-6);
    try t.expectEqual(1, all[6].line);
    try t.expectApproxEqAbs(0, all[6].at[0], 1e-6);
    try t.expectApproxEqAbs(top + 24, all[6].at[1], 1e-4);
    try t.expectEqual(2, all[11].line);
    try t.expectApproxEqAbs(10, all[11].at[0], 1e-6);
    try t.expectApproxEqAbs(top + 24 + 36, all[11].at[1], 1e-4);
    // Justified lines end at the edge of the box, except the last one.
    v.alignment = .justify;
    v.indent = 0;
    const even = try letters.layout(gpa, v);
    defer gpa.free(even);
    try t.expectApproxEqAbs(62, wide(even, 0), 1e-4);
    try t.expect(wide(even, 1) < 59);
    v.alignment = .right;
    const right = try letters.layout(gpa, v);
    defer gpa.free(right);
    try t.expectApproxEqAbs(62, right[12].at[0] + right[12].width, 1e-4);
}

test "letters of one text can have their own font, size and color" {
    defer font.clear(gpa);
    var s = try new(300, 120, null);
    defer s.deinit();
    const name = try font.add(gpa, sans);
    try run(&s, "layer.add_text", .{ .x = 10, .y = 0, .text = .{ .text = "Hé!\nab", .font = name, .size = 40, .color = .{ 0, 0, 0 }, .styles = .{
        .{ .from = 1, .to = 3, .color = .{ 255, 0, 0 } }, .{ .from = 4, .to = 5, .size = 80 },
    } } });
    const all = try letters.layout(gpa, cur(&s).nodes.items[1].source.?.what.text);
    defer gpa.free(all);
    try t.expectEqual([3]u16{ 0, 0, 0 }, all[0].color);
    try t.expectEqual([3]u16{ 255, 0, 0 }, all[1].color);
    try t.expectEqual([3]u16{ 255, 0, 0 }, all[2].color);
    try t.expectApproxEqAbs(2 * all[4].scale, all[3].scale, 1e-9);
    // The line is as high as its largest letter.
    try t.expectApproxEqAbs(96, all[3].at[1] - all[0].at[1], 1e-4);
    // Files keep all of it.
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    const before = try image(&s);
    defer gpa.free(before);
    try s.addDocument(try format.load(gpa, file), "copy");
    const after = try image(&s);
    defer gpa.free(after);
    try t.expectEqualSlices(u8, before, after);
    try t.expectEqualDeep(s.docs.items[0].current().nodes.items[1].source.?, cur(&s).nodes.items[1].source.?);
    // Styles that overlap, or that end after the text, are refused.
    try t.expectError(error.InvalidParams, run(&s, "layer.set_text", .{ .id = 2, .text = .{ .text = "abc", .font = name, .styles = .{ .{ .from = 0, .to = 2 }, .{ .from = 1, .to = 3 } } } }));
    try t.expectError(error.InvalidParams, run(&s, "layer.set_text", .{ .id = 2, .text = .{ .text = "é", .font = name, .styles = .{.{ .from = 0, .to = 2 }} } }));
}

test "text stands on a path" {
    defer font.clear(gpa);
    var s = try new(300, 300, null);
    defer s.deinit();
    const name = try font.add(gpa, sans);
    try run(&s, "layer.add_text", .{ .x = 7, .y = 9, .text = .{ .text = "Around the circle", .font = name, .size = 20 } });
    try run(&s, "layer.add_shape", .{ .x = 50, .y = 50, .shape = .{ .kind = "ellipse", .width = 200, .height = 200, .fill = .{ 0, 0, 0 } } });
    try run(&s, "text.on_path", .{ .id = 2, .shape = 3 });
    var v = cur(&s).nodes.items[1].source.?.what.text;
    for ([_]bool{ false, true }) |flip| {
        v.flip = flip;
        const all = try letters.layout(gpa, v);
        defer gpa.free(all);
        try t.expectEqual(17, all.len);
        for (all) |l| {
            // From the middle of the circle to the middle of the letter's baseline.
            const x = l.at[0] + l.along[0] * l.width / 2 + 7 - 150;
            const y = l.at[1] + l.along[1] * l.width / 2 + 9 - 150;
            try t.expectApproxEqAbs(100, std.math.hypot(x, y), 0.1);
            try t.expectApproxEqAbs(0, (x * l.along[0] + y * l.along[1]) / 100, 0.02);
            // Up is away from the circle, or into it.
            try t.expect((x * l.along[1] - y * l.along[0] > 0) != flip);
        }
    }
    // What does not fit is left out.
    v.text = "Around the circle, and around the circle, and around the circle, and around it once more";
    const all = try letters.layout(gpa, v);
    defer gpa.free(all);
    try t.expect(all.len > 40 and all.len < 88);
}

test "kerning and ligatures come from the OpenType tables" {
    defer font.clear(gpa);
    const copy = try gpa.dupe(u8, sans);
    defer gpa.free(copy);
    // The font's own rule joins two rare letters. Here it joins f and i, and is on by default.
    const table = std.mem.indexOf(u8, copy, "GSUB").?;
    const start = std.mem.readInt(u32, copy[table + 8 ..][0..4], .big);
    const features = start + std.mem.readInt(u16, copy[start + 6 ..][0..2], .big);
    copy[features + 2 ..][0..4].* = "liga".*;
    copy[features + std.mem.readInt(u16, copy[features + 6 ..][0..2], .big) + 5] = 0;
    for ([_][2]u16{ .{ 1280, 73 }, .{ 1292, 76 }, .{ 2324, 2277 } }) |swap| {
        const lookups = start + std.mem.readInt(u16, copy[start + 8 ..][0..2], .big);
        var at = lookups + std.mem.readInt(u16, copy[lookups + 2 ..][0..2], .big);
        while (std.mem.readInt(u16, copy[at..][0..2], .big) != swap[0]) at += 2;
        std.mem.writeInt(u16, copy[at..][0..2], swap[1], .big);
    }
    // Without the old table, so that the pairs come from the new one.
    copy[std.mem.indexOf(u8, copy, "kern").?] = 'x';
    const name = try font.add(gpa, copy);
    var v: source.Text = .{ .text = "AVToWaoo", .font = name, .size = 2048 };
    const all = try letters.layout(gpa, v);
    defer gpa.free(all);
    for ([_]f64{ -152, -227, -76, 0 }, 0..) |want, i| try t.expectEqual(want, all[i * 2 + 1].gap);
    v.kerning = false;
    const plain = try letters.layout(gpa, v);
    defer gpa.free(plain);
    for (plain) |l| try t.expectEqual(0, l.gap);
    v.text = "fif";
    const joined = try letters.layout(gpa, v);
    defer gpa.free(joined);
    try t.expectEqual(2, joined.len);
    try t.expectEqual(2277, joined[0].glyph);
    // Not across styles, with extra distance, or when turned off.
    v.styles = &.{.{ .from = 0, .to = 1, .color = .{ 9, 9, 9 } }};
    var other = v;
    other.styles = &.{};
    other.spacing = 1;
    var off = v;
    off.styles = &.{};
    off.ligatures = false;
    for ([_]source.Text{ v, other, off }) |o| {
        const apart = try letters.layout(gpa, o);
        defer gpa.free(apart);
        try t.expectEqual(3, apart.len);
    }
}

/// The test font with cubic outlines, where A is a square with one round corner that a subroutine draws.
fn cubicFont() ![]u8 {
    var cff: std.ArrayList(u8) = .empty;
    defer cff.deinit(gpa);
    // Header, one name, one dictionary, no strings and no shared subroutines.
    try cff.appendSlice(gpa, &.{ 1, 0, 4, 1, 0, 1, 1, 1, 2, 'x' });
    const dict = [_]u8{ 29, 0, 0, 0, 37, 17, 28, 0, 3, 29, 0, 0, 0, 37 - 3 - 6, 18 };
    try cff.appendSlice(gpa, &.{ 0, 1, 1, 1, 1 + dict.len });
    try cff.appendSlice(gpa, &dict);
    try cff.appendSlice(gpa, &.{ 0, 0, 0, 0 });
    // Private dictionary: the subroutines come right after it, then the glyphs.
    const curve = [_]u8{ 28, 1, 0, 139, 28, 1, 0, 139, 139, 28, 1, 0, 8, 11 };
    std.debug.assert(cff.items.len == 34);
    cff.items[cff.items.len - 4 - dict.len + 13] = 34;
    try cff.appendSlice(gpa, &.{ 139 + 3, 139, 19 });
    cff.items[34..37].* = .{ 142, 19, 14 };
    try cff.appendSlice(gpa, &.{ 0, 1, 1, 1, 1 + curve.len });
    try cff.appendSlice(gpa, &curve);
    const glyphs: u32 = @intCast(cff.items.len);
    std.mem.writeInt(u32, cff.items[15 + 1 ..][0..4], glyphs, .big);
    // 1024 to the right, 512 up, a curve of 512 × 256, and back along the top.
    const square = [_]u8{ 139, 139, 21, 28, 4, 0, 6, 28, 2, 0, 7, 32, 10, 28, 2, 0, 7, 14 };
    try cff.appendSlice(gpa, &.{ 0, 40, 1 });
    for (0..41) |i| try cff.append(gpa, @intCast(1 + i + if (i > 36) square.len - 1 else 0));
    for (0..40) |i| if (i == 36) try cff.appendSlice(gpa, &square) else try cff.append(gpa, 14);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const names = [_]*const [4]u8{ "CFF ", "cmap", "head", "hhea", "hmtx", "maxp", "name" };
    try out.appendSlice(gpa, "OTTO" ++ [_]u8{ 0, names.len } ++ "\x00" ** 6);
    var at: u32 = 12 + 16 * names.len;
    for (names) |n| {
        const data = if (n[0] == 'C') cff.items else tableOf(n);
        try out.appendSlice(gpa, n);
        for ([_]u32{ 0, at, @intCast(data.len) }) |v| try out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, v)));
        at += @intCast(data.len);
    }
    for (names) |n| try out.appendSlice(gpa, if (n[0] == 'C') cff.items else tableOf(n));
    return out.toOwnedSlice(gpa);
}

fn tableOf(name: *const [4]u8) []const u8 {
    const at = std.mem.indexOf(u8, sans, name).?;
    const from = std.mem.readInt(u32, sans[at + 8 ..][0..4], .big);
    return sans[from..][0..std.mem.readInt(u32, sans[at + 12 ..][0..4], .big)];
}

test "fonts with cubic outlines" {
    defer font.clear(gpa);
    const file = try cubicFont();
    defer gpa.free(file);
    const name = try font.add(gpa, file);
    const all = try letters.layout(gpa, .{ .text = "A", .font = name, .size = 2048 });
    defer gpa.free(all);
    const got = try letters.outlines(gpa, all);
    defer vector.free(gpa, got);
    const top: f32 = @floatCast(all[0].at[1]);
    try t.expectEqual(1, got.len);
    try t.expectEqual(5, got[0].nodes.len);
    try t.expectEqual([2]f32{ 0, top }, got[0].nodes[0][0..2].*);
    try t.expectEqual([2]f32{ 1024, top }, got[0].nodes[1][0..2].*);
    try t.expectEqual([6]f32{ 1024, top - 512, 0, 0, 256, 0 }, got[0].nodes[2]);
    try t.expectEqual([6]f32{ 1536, top - 768, 0, 256, 0, 0 }, got[0].nodes[3]);
    // Damaged ones are refused or drawn as something else, and never crash.
    var rng = std.Random.DefaultPrng.init(5);
    const cff = std.mem.indexOf(u8, file, "\x01\x00\x04\x01\x00\x01").?;
    for (0..400) |_| {
        const copy = try gpa.dupe(u8, file);
        defer gpa.free(copy);
        for (0..rng.random().uintLessThan(usize, 4) + 1) |_| copy[cff + rng.random().uintLessThan(usize, 160)] = rng.random().int(u8);
        font.clear(gpa);
        const n = font.add(gpa, copy) catch continue;
        var p = source.render(gpa, .{ .what = .{ .text = .{ .text = "ABA", .font = n, .size = 40 } } }) catch continue;
        p.deinit(gpa);
    }
}

test "text turns into a shape with the same pixels" {
    defer font.clear(gpa);
    var s = try new(200, 100, null);
    defer s.deinit();
    const name = try font.add(gpa, sans);
    try run(&s, "layer.add_text", .{ .x = 10, .y = 5, .text = .{ .text = "Å8 g\nquit", .font = name, .size = 37, .color = .{ 200, 0, 0 } } });
    try run(&s, "layer.transform", .{ .id = 2, .rotate = 7 });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "text.to_shape", .{ .id = 2 });
    try t.expectEqual(.path, cur(&s).nodes.items[1].source.?.what.shape.kind);
    const after = try image(&s);
    defer gpa.free(after);
    for (before, after) |a, b| try t.expectEqual(a, b);
    try run(&s, "layer.add_text", .{ .x = 10, .y = 5, .text = .{ .text = "ab", .font = name, .styles = .{.{ .from = 0, .to = 1, .color = .{ 1, 2, 3 } }} } });
    try t.expectError(error.ManyColors, run(&s, "text.to_shape", .{ .id = 3 }));
    try run(&s, "layer.set_text", .{ .id = 3, .text = .{ .text = " ", .font = name } });
    try t.expectError(error.NoLetters, run(&s, "text.to_shape", .{ .id = 3 }));
}

fn svgOf(d: *const doc.Document) ![]u8 {
    var w: svg_write.Writer = try .init(gpa, d);
    defer w.deinit();
    while (try w.step()) {}
    return w.out.toOwnedSlice(gpa);
}

fn openSvg(s: *Session, text: []const u8) !psd.Warnings {
    var w: psd.Warnings = .{};
    try t.expectEqual(.svg, (try probe.probe(text)).format);
    try s.addDocument(try svg.load(gpa, text, &w), "drawing");
    return w;
}

test "shapes are the same after SVG export and import" {
    var s = try new(300, 300, null);
    defer s.deinit();
    const red = .{ 255, 0, 0 };
    const blue = .{ 0, 40, 200 };
    try run(&s, "layer.add_shape", .{ .x = 10, .y = 10, .shape = .{ .kind = "rectangle", .width = 80.5, .height = 40, .radius = 7, .fill = red, .stroke = blue, .stroke_width = 3 } });
    try run(&s, "layer.set", .{ .id = 2, .name = "A <\"&\"> b", .opacity = 0.25, .mode = "multiply" });
    try run(&s, "layer.transform", .{ .id = 2, .rotate = 12 });
    try run(&s, "layer.add_shape", .{ .x = 100.3, .y = 10, .shape = .{ .kind = "ellipse", .width = 90, .height = 50, .fill = red, .fade = .{ .end = blue, .angle = 30, .end_opacity = 0.5 }, .stroke = blue, .position = "outside", .stroke_width = 5 } });
    try run(&s, "layer.add_shape", .{ .x = 200, .y = 10, .shape = .{ .kind = "line", .width = 60, .height = -7, .stroke = red, .position = "center", .cap = "round", .dash = .{ 9, 12 } } });
    try run(&s, "layer.group", .{ .id = 4 });
    try run(&s, "layer.add_shape", .{ .x = 20, .y = 120, .shape = .{ .kind = "path", .fill = red, .fade = .{ .end = blue, .radial = true }, .stroke = blue, .position = "center", .join = "round", .outlines = .{
        .{ .op = "add", .nodes = .{ .{ 0, 0, 0, 0, 20.1, -7.3 }, .{ 70.7, 0.1, -9, -9, 9, 9 }, .{ 35, 60, 0, 0, 0, 0 } } },
        .{ .op = "same", .nodes = .{ .{ 30, 15, 0, 0, 0, 0 }, .{ 35, 30, 0, 0, 0, 0 }, .{ 40, 15, 0, 0, 0, 0 } } },
    } } });
    try run(&s, "layer.add_shape", .{ .x = 120, .y = 120, .shape = .{ .kind = "path", .fill = blue, .outlines = .{
        .{ .op = "add", .nodes = .{ .{ 0, 0, 0, 0, 0, 0 }, .{ 70, 0, 0, 0, 0, 0 }, .{ 70, 60, 0, 0, 0, 0 }, .{ 0, 60, 0, 0, 0, 0 } } },
        .{ .op = "exclude", .nodes = .{ .{ 30, 15, 0, 0, 0, 0 }, .{ 90, 30, 0, 0, 0, 0 }, .{ 40, 45, 0, 0, 0, 0 } } },
    } } });
    try run(&s, "layer.delete", .{ .id = 1 });
    const file = try svgOf(cur(&s));
    defer gpa.free(file);
    const before = try image(&s);
    defer gpa.free(before);
    const w = try openSvg(&s, file);
    for (w.items[0..w.len]) |x| std.debug.print("{s}\n", .{x});
    try t.expectEqual(0, w.len);
    const was = s.docs.items[0].current().nodes.items;
    const is = cur(&s).nodes.items;
    try t.expectEqual(was.len, is.len);
    for (was) |*a| {
        // A group can come before or after what is in it.
        const b = for (is) |*n| {
            if (std.mem.eql(u8, n.name, a.name) and n.kind == a.kind and (n.source == null or std.meta.eql(n.source.?.what.shape.fill, a.source.?.what.shape.fill))) break n;
        } else return error.TestUnexpectedResult;
        try t.expectEqual(a.parent != 0, b.parent != 0);
        try t.expectEqual(a.opacity, b.opacity);
        try t.expectEqual(a.mode, b.mode);
        const x = &((a.source orelse continue).what.shape);
        var y = b.source.?.what.shape;
        if (x.fade) |f| {
            try t.expectApproxEqAbs(f.angle, y.fade.?.angle, 0.01);
            y.fade.?.angle = f.angle;
        }
        try t.expectEqualDeep(x.*, y);
    }
    const after = try image(&s);
    defer gpa.free(after);
    for (before, after) |a, b| try t.expect(@max(a, b) - @min(a, b) <= 2);
}

test "SVG files from other programs" {
    var s = try new(10, 10, null);
    defer s.deinit();
    const w = try openSvg(&s,
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
        \\<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="200" height="100" viewBox="0 0 100 50">
        \\  <style>/* one */ .a, .b { fill: #0f0 } @media print { .a { fill: red } } #c{fill:rgb(100%,0%,0%)!important}</style>
        \\  <defs>
        \\    <linearGradient id="g"><stop offset="0" stop-color="red"/><stop offset="100%" style="stop-color:hsl(240,100%,50%)"/></linearGradient>
        \\    <linearGradient id="h" xlink:href="#g" x2="0" y2="1"/>
        \\    <rect id="r" width="10" height="10"/>
        \\  </defs>
        \\  <rect class="a" width="10" height="10" fill="blue"/>
        \\  <rect id="c" class="a" x="10" width="10" height="10"/>
        \\  <g fill="navy" transform="translate(20 0) scale(2)"><path d="M0 0h5v5H0z"/><use xlink:href="#r" x="5" fill="gold"/></g>
        \\  <circle cx="70" cy="10" r="10" fill="url(#h)"/>
        \\  <path d="M80 0a10 10 0 0020 0Z" fill="#8008"/>
        \\  <path fill-rule="evenodd" d="m0 20 20 0 0 20-20 0z m5 5h10v10h-10z"/>
        \\  <polyline points="30,20 50,20 50,40" fill="none" stroke="currentColor" color="teal" stroke-width="4"/>
        \\  <path d="M60 30q5-10 10 0t10 0" fill="none" stroke="tomato"/>
        \\  <g display="none"><rect width="100" height="50"/></g>
        \\</svg>
    );
    try t.expectEqual(0, w.len);
    try t.expectEqual(200, cur(&s).w);
    // In pixels of the document, which are half a unit.
    const want = [_]struct { i32, i32, [4]u8 }{
        .{ 10, 10, .{ 0, 255, 0, 255 } },    .{ 30, 10, .{ 255, 0, 0, 255 } }, .{ 50, 10, .{ 0, 0, 128, 255 } },
        .{ 70, 10, .{ 255, 215, 0, 255 } },  .{ 180, 4, .{ 136, 0, 0, 136 } }, .{ 180, 30, .{ 0, 0, 0, 0 } },
        .{ 4, 60, .{ 0, 0, 0, 255 } },       .{ 20, 60, .{ 0, 0, 0, 0 } },     .{ 80, 42, .{ 0, 128, 128, 255 } },
        .{ 99, 60, .{ 0, 128, 128, 255 } },  .{ 70, 60, .{ 0, 0, 0, 0 } },     .{ 130, 50, .{ 255, 99, 71, 255 } },
        .{ 150, 69, .{ 255, 99, 71, 255 } },
    };
    for (want) |v| for (v[2], try pixel(&s, v[0], v[1])) |a, b| {
        if (@max(a, b) - @min(a, b) <= 1) continue;
        std.debug.print("at {d}, {d}: {d} instead of {d}\n", .{ v[0], v[1], b, a });
        return error.TestUnexpectedResult;
    };
    const top = try pixel(&s, 140, 2);
    const low = try pixel(&s, 140, 37);
    try t.expect(top[0] > 230 and top[2] < 25 and low[0] < 25 and low[2] > 230);
}

test "scripts and links in SVG files are never followed" {
    var s = try new(10, 10, null);
    defer s.deinit();
    const w = try openSvg(&s,
        \\<svg width="20" height="20" onload="alert(1)"><script>alert(2)</script><script href="https://example.com/x.js"/>
        \\<use href="https://example.com/x.svg#a"/><image href="https://example.com/x.png" width="9" height="9"/>
        \\<a href="javascript:alert(3)"><rect width="20" height="20" fill="url(https://example.com/#p)" stroke="red"/></a>
        \\<foreignObject><iframe src="https://example.com"/></foreignObject></svg>
    );
    try t.expectEqual(3, w.len);
    try t.expectEqual(1, cur(&s).nodes.items.len);
    try t.expectEqual(null, cur(&s).nodes.items[0].source.?.what.shape.fill);
    var warnings: psd.Warnings = .{};
    // Entities could make a small file huge, or read other files.
    try t.expectError(error.Unsupported, svg.load(gpa, "<!DOCTYPE svg [<!ENTITY a SYSTEM \"file:///etc/passwd\">]><svg id=\"&a;\"/>", &warnings));
    // Links in circles and links that multiply end.
    try t.expectError(error.Unsupported, svg.load(gpa, "<svg><g id=\"a\"><use href=\"#a\"/></g></svg>", &warnings));
    var many: std.ArrayList(u8) = .empty;
    defer many.deinit(gpa);
    try many.appendSlice(gpa, "<svg><defs><rect id=\"n0\" width=\"1\" height=\"1\"/>");
    for (1..8) |i| {
        try many.print(gpa, "<g id=\"n{d}\">", .{i});
        for (0..10) |_| try many.print(gpa, "<use href=\"#n{d}\"/>", .{i - 1});
        try many.appendSlice(gpa, "</g>");
    }
    try many.appendSlice(gpa, "</defs><use href=\"#n7\"/></svg>");
    if (svg.load(gpa, many.items, &warnings)) |_| return error.TestUnexpectedResult else |e| try t.expect(e == error.TooLarge or e == error.Unsupported);
    for ([_][]const u8{ "<svg>", "<svg></g></svg>", "<svg a=1/>", "<svg a=\"1/>", "<svg/><svg/>", "<html/>", "<svg>&", "<svg" }) |bad|
        try t.expectError(error.BadFile, svg.load(gpa, bad, &warnings));
}

test "damaged SVG files do not crash" {
    const text = "<svg width=\"50\" height=\"40\" viewBox=\"0 0 50 40\"><style>.a{fill:red}</style><linearGradient id=\"g\"><stop offset=\".5\"/></linearGradient>" ++
        "<g transform=\"rotate(10 5 5) skewX(3)\" opacity=\".5\"><path class=\"a\" d=\"M1 1C2 3 4 5 6 7S9 9 1 2Q3 4 5 6T7 7A5 6 7 1 0 9 9Zm3 3l4-4\" stroke=\"#123\" stroke-dasharray=\"1 2\"/></g>" ++
        "<rect x=\"5%\" width=\"20\" height=\"1e1\" rx=\"3\" ry=\"4\" fill=\"url(#g)\" fill-opacity=\"50%\"/><use href=\"#g\"/></svg>";
    var rng = std.Random.DefaultPrng.init(3);
    const some = "<>&;\"'#0123456789.-e%() MmZzAaCc\x00\xff";
    for (0..1500) |_| {
        var copy: [text.len]u8 = text.*;
        for (0..rng.random().uintLessThan(usize, 5) + 1) |_| copy[rng.random().uintLessThan(usize, copy.len)] = some[rng.random().uintLessThan(usize, some.len)];
        var w: psd.Warnings = .{};
        var d = svg.load(gpa, &copy, &w) catch |e| {
            if (e == error.OutOfMemory) return e;
            continue;
        };
        d.deinit(gpa);
    }
}

test "damaged fonts are refused without crashing" {
    defer font.clear(gpa);
    const copy = try gpa.dupe(u8, sans);
    defer gpa.free(copy);
    try t.expectError(error.BadFile, font.add(gpa, sans[0..1000]));
    try t.expectError(error.BadFile, font.add(gpa, "OTTO" ++ "\x00" ** 100));
    var rng = std.Random.DefaultPrng.init(11);
    for (0..60) |_| {
        // Hits the directory and small tables often, and the outlines sometimes.
        var undo: [40]struct { usize, u8 } = undefined;
        for (&undo) |*u| {
            const at = rng.random().uintLessThan(usize, if (rng.random().boolean()) 2000 else copy.len);
            u.* = .{ at, copy[at] };
            copy[at] = rng.random().int(u8);
        }
        defer {
            var i = undo.len;
            while (i > 0) {
                i -= 1;
                copy[undo[i][0]] = undo[i][1];
            }
        }
        font.clear(gpa);
        const name = font.add(gpa, copy) catch continue;
        const text: source.Text = .{ .text = "Åffi ½ q", .font = name, .size = 40 };
        var p = source.render(gpa, .{ .what = .{ .text = text } }) catch continue;
        p.deinit(gpa);
    }
}

test "retouching" {
    var s = try new(120, 60, .{ 100, 100, 100 });
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 60, .height = 60 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 160, 160, 160 } });
    try run(&s, "select.rectangle", .{ .x = 85, .y = 25, .width = 6, .height = 6 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 0, 0 } });
    try run(&s, "select.none", .{});
    const stroke = struct {
        fn f(q: *Session, comptime effect: []const u8, offset: [2]i32, at: [2]f32, opacity: f32) !void {
            try run(q, "paint.stroke", .{ .brush = .{ .layer = 1, .effect = effect, .offset = offset, .size = 20, .hardness = 1, .opacity = opacity }, .points = .{.{ at[0], at[1], 1 }} });
        }
    }.f;
    // A copy takes the colors as they are; healing fits them to the surroundings.
    try stroke(&s, "clone", .{ -60, 0 }, .{ 88, 28 }, 1);
    try t.expectEqual([4]u8{ 160, 160, 160, 255 }, try pixel(&s, 88, 28));
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 100, 28));
    try s.undo();
    try stroke(&s, "heal", .{ -60, 0 }, .{ 88, 28 }, 1);
    const healed = try pixel(&s, 88, 28);
    for (healed[0..3]) |v| try t.expectApproxEqAbs(100, @as(f32, @floatFromInt(v)), 2);
    try s.undo();
    try stroke(&s, "dodge", .{ 0, 0 }, .{ 110, 50 }, 0.5);
    try t.expect((try pixel(&s, 110, 50))[0] > 110);
    try stroke(&s, "burn", .{ 0, 0 }, .{ 20, 50 }, 0.5);
    try t.expect((try pixel(&s, 20, 50))[0] < 150);
    try stroke(&s, "blur", .{ 0, 0 }, .{ 60, 30 }, 1);
    const edge = (try pixel(&s, 60, 30))[0];
    try t.expect(edge > 105 and edge < 155);
    try s.undo();
    try stroke(&s, "sharpen", .{ 0, 0 }, .{ 60, 30 }, 1);
    try t.expect((try pixel(&s, 60, 30))[0] < 95 and (try pixel(&s, 59, 30))[0] > 165);
    try t.expectError(error.InvalidParams, run(&s, "paint.stroke", .{ .brush = .{ .layer = 1, .target = "mask", .effect = "blur" }, .points = .{.{ 1, 1, 1 }} }));
}

test "effects stay while the pixels fade" {
    var s = try new(600, 100, null);
    defer s.deinit();
    try run(&s, "select.rectangle", .{ .x = 200, .y = 40, .width = 50, .height = 20 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 0, 0 } });
    try run(&s, "select.none", .{});
    try run(&s, "layer.set", .{ .id = 1, .fill = 0.5 });
    try t.expectEqual([4]u8{ 255, 0, 0, 128 }, try pixel(&s, 210, 50));
    try run(&s, "layer.set_style", .{ .id = 1, .style = .{
        .shadow = .{ .color = .{ 0, 0, 0 }, .opacity = 0.5, .angle = 180, .distance = 20, .size = 0 },
        .stroke = .{ .color = .{ 0, 255, 0 }, .width = 3 },
    } });
    try run(&s, "layer.set", .{ .id = 1, .fill = 0 });
    // Nothing shows through where the pixels were, and the rest is as before.
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, try pixel(&s, 230, 50));
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 197, 50));
    try t.expectEqual([4]u8{ 0, 0, 0, 128 }, try pixel(&s, 260, 50));
    // The overlay is an effect too.
    try run(&s, "layer.set_style", .{ .id = 1, .style = .{ .overlay = .{ .color = .{ 0, 0, 255 }, .opacity = 0.5 } } });
    try t.expectEqual([4]u8{ 0, 0, 255, 128 }, try pixel(&s, 210, 50));
    try t.expectEqual(255, cur(&s).nodes.items[0].pixels.rgba(210, 50)[3]);
    try t.expectError(error.InvalidParams, run(&s, "layer.set", .{ .id = 1, .fill = 1.5 }));
    try run(&s, "layer.group", .{ .id = 1 });
    try t.expectError(error.InvalidParams, run(&s, "layer.set", .{ .id = 2, .fill = 0.5 }));
}

test "fading the pixels leaves no seam along soft edges, and is kept in files" {
    var s = try new(300, 100, .{ 240, 240, 240 });
    defer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "paint.stroke", .{ .brush = .{ .layer = 2, .color = .{ 200, 40, 40 }, .size = 60, .hardness = 0 }, .points = .{ .{ 60, 50, 1 }, .{ 240, 50, 1 } } });
    for ([_]bool{ false, true }) |over| {
        const blue: ?struct { color: [3]u16, opacity: f32 } = if (over) .{ .color = .{ 0, 0, 255 }, .opacity = 0.3 } else null;
        try run(&s, "layer.set_style", .{ .id = 2, .style = .{ .shadow = .{ .size = 10 }, .stroke = .{ .color = .{ 0, 90, 0 }, .width = 4 }, .overlay = blue } });
        try run(&s, "layer.set", .{ .id = 2, .fill = 1 });
        const full = try image(&s);
        defer gpa.free(full);
        try run(&s, "layer.set", .{ .id = 2, .fill = 0.9999 });
        const almost = try image(&s);
        defer gpa.free(almost);
        try expectNear(full, almost);
        try run(&s, "layer.set", .{ .id = 2, .fill = 0.4, .opacity = 0.8 });
        const before = try image(&s);
        defer gpa.free(before);
        const file = try format.save(gpa, cur(&s), .compressed);
        defer gpa.free(file);
        var native = try format.load(gpa, file);
        defer native.deinit(gpa);
        try t.expectEqual(0.4, native.nodes.items[1].fill);
        var j = try jobs.Job.create(gpa, cur(&s), .psd, 1, null);
        defer j.destroy();
        const other = while (true) if (try j.step()) |f| break f;
        defer gpa.free(other);
        var w: psd.Warnings = .{};
        const here = s.active;
        try s.addDocument(try psd.load(gpa, other, &w), "psd");
        const after = try image(&s);
        defer gpa.free(after);
        try expectNear(before, after);
        s.active = here;
    }
}

test "layer styles follow the pixels" {
    var s = try new(600, 100, null);
    defer s.deinit();
    try run(&s, "layer.set_style", .{ .id = 1, .style = .{
        .shadow = .{ .color = .{ 0, 0, 0 }, .opacity = 0.5, .angle = 180, .distance = 20, .size = 0 },
        .stroke = .{ .color = .{ 0, 255, 0 }, .width = 3 },
        .overlay = .{ .color = .{ 0, 0, 255 }, .opacity = 1 },
    } });
    try run(&s, "select.rectangle", .{ .x = 200, .y = 40, .width = 50, .height = 20 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 0, 0 } });
    try run(&s, "select.none", .{});
    try t.expectEqual([4]u8{ 0, 0, 255, 255 }, try pixel(&s, 210, 50)); // overlay
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, cur(&s).nodes.items[0].pixels.rgba(210, 50)); // stored color
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 197, 50)); // outline
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, try pixel(&s, 196, 50));
    try t.expectEqual([4]u8{ 0, 0, 0, 128 }, try pixel(&s, 260, 50)); // shadow, in the next tile
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, try pixel(&s, 270, 50));
    // A stroke in progress updates the style, and ends the same as a replay.
    const brush: @import("paint.zig").Brush = .{ .layer = 1, .size = 10 };
    try s.beginStroke(brush);
    for ([_]f32{ 300, 400, 500 }) |x| {
        try s.strokePoint(x, 50, 1);
        // Looking after every point must not change the result.
        const seen = (try s.visible()).nodes.items[0].drawn.?.behind[0].rgba(@intFromFloat(x - 6), 50);
        try t.expectEqual([4]u8{ 0, 255, 0, 255 }, seen);
    }
    try s.endStroke();
    const live = try image(&s);
    defer gpa.free(live);
    try s.undo();
    try run(&s, "paint.stroke", .{ .brush = brush, .points = .{ .{ 300, 50, 1 }, .{ 400, 50, 1 }, .{ 500, 50, 1 } } });
    const replay = try image(&s);
    defer gpa.free(replay);
    try t.expectEqualSlices(u8, live, replay);
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 400, 43));
    // It survives a file, and goes away without a trace.
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    try s.addDocument(try format.load(gpa, file), "copy");
    const again = try image(&s);
    defer gpa.free(again);
    try t.expectEqualSlices(u8, live, again);
    try run(&s, "layer.set_style", .{ .id = 1, .style = null });
    try t.expectEqual([4]u8{ 255, 0, 0, 255 }, try pixel(&s, 210, 50));
    try t.expectEqual(0, (try pixel(&s, 197, 50))[3]);
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .in_white = 200 } } });
    try t.expectError(error.InvalidParams, run(&s, "layer.set_style", .{ .id = 2, .style = .{ .glow = .{ .size = 9 } } }));
}

test "a PSD export opens again with the same layers and look" {
    var s = try new(300, 200, .{ 240, 240, 240 });
    defer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "layer.set", .{ .id = 2, .name = "Blått ✓" });
    try run(&s, "select.ellipse", .{ .x = 20, .y = 20, .width = 200, .height = 120 });
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 2, .color = .{ 200, 10, 60 } }, .from = .{ 20, 0 }, .to = .{ 220, 0 }, .end = .{ 0, 90, 200 }, .end_opacity = 0.3 });
    try run(&s, "select.none", .{});
    try run(&s, "layer.set", .{ .id = 2, .mode = "multiply", .opacity = 0.6 });
    try run(&s, "layer.move", .{ .id = 2, .dx = -40, .dy = 7 });
    try run(&s, "layer.group", .{ .id = 2 });
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 150, .height = 200 });
    try run(&s, "mask.add", .{ .id = 3 });
    try run(&s, "layer.activate", .{ .id = 1 });
    try run(&s, "layer.add_shape", .{ .x = 200, .y = 100, .shape = .{ .kind = "rectangle", .width = 60, .height = 50, .fill = .{ 0, 200, 0 } } });
    try run(&s, "layer.set_style", .{ .id = 4, .style = .{ .shadow = .{ .distance = 8 }, .overlay = .{ .opacity = 1 } } });
    try run(&s, "layer.set", .{ .id = 4, .opacity = 0.8 });
    try run(&s, "layer.add", .{});
    try run(&s, "layer.set", .{ .id = 5, .visible = false });
    const before = try image(&s);
    defer gpa.free(before);
    var j = try jobs.Job.create(gpa, cur(&s), .psd, 1, null);
    defer j.destroy();
    const file = while (true) if (try j.step()) |f| break f;
    defer gpa.free(file);
    var w: psd.Warnings = .{};
    try s.addDocument(try psd.load(gpa, file, &w), "copy");
    try t.expectEqual(0, w.len);
    const after = try image(&s);
    defer gpa.free(after);
    for (before, after) |a, b| try t.expect(@abs(@as(i32, a) - b) <= 1);
    const names = [_][]const u8{ "Background", "Box effects", "Box", "Layer 5", "Group", "Blått ✓" };
    for (names) |name| {
        for (cur(&s).nodes.items) |*n| {
            if (std.mem.eql(u8, n.name, name)) break;
        } else {
            for (cur(&s).nodes.items) |*n| std.debug.print("{s}\n", .{n.name});
            std.debug.print("missing {s}\n", .{name});
            return error.TestUnexpectedResult;
        }
    }
    // Programs that ignore layers read the flattened image at the end.
    const at = 26 + 4 + 4 + std.mem.readInt(u32, file[30..34], .big);
    const skip = std.mem.readInt(u32, file[at..][0..4], .big);
    const flat = try std.mem.concat(gpa, u8, &.{ file[0..at], "\x00\x00\x00\x00", file[at + 4 + skip ..] });
    defer gpa.free(flat);
    try s.addDocument(try psd.load(gpa, flat, &w), "flat");
    const merged = try image(&s);
    defer gpa.free(merged);
    try t.expectEqualSlices(u8, before, merged);
}

fn begin(s: *Session, name: []const u8, params: anytype, replace: bool) !bool {
    const json = try std.json.Stringify.valueAlloc(t.allocator, .{ .name = name, .params = params, .replace = replace }, .{});
    defer t.allocator.free(json);
    return commands.start(s, json);
}

test "a change in steps is only seen when it is finished, and can be canceled at any point" {
    var s: Session = .{ .gpa = t.allocator };
    defer s.deinit();
    try run(&s, "document.create", .{ .width = 600, .height = 500, .background = .{ 255, 255, 255 } });
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 300, .height = 500 });
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 0, 0, 0 } });
    try run(&s, "select.none", .{});
    try run(&s, "layer.set_style", .{ .id = 1, .style = .{ .shadow = .{ .size = 20 }, .stroke = .{ .width = 4 } } });
    const list = .{
        .{ "filter.gaussian_blur", .{ .layer = 1, .settings = .{ .radius = 9 } } },
        .{ "filter.median", .{ .layer = 1 } },
        .{ "filter.pixelate", .{ .layer = 1 } },
        .{ "filter.motion_blur", .{ .layer = 1 } },
        .{ "paint.gradient", .{ .brush = .{ .layer = 1 }, .from = .{ 0, 0 }, .to = .{ 600, 0 }, .end = .{ 255, 0, 0 } } },
        .{ "paint.bucket", .{ .brush = .{ .layer = 1, .color = .{ 0, 0, 255 } }, .x = 10, .y = 10 } },
    };
    inline for (list) |c| {
        const before = (try s.open()).revision;
        // Counts the steps once, then stops after each part of them.
        try t.expect(try begin(&s, c[0], c[1], false));
        var steps: usize = 1;
        var last: f64 = 0;
        while (!try s.stepChange()) : (steps += 1) {
            const now = s.change.?.progress();
            try t.expect(now >= last and now <= 1);
            last = now;
            try t.expectEqual(before, (try s.open()).revision);
        }
        try t.expect(steps > 5);
        try t.expectEqual(before + 1, (try s.open()).revision);
        try run(&s, "history.undo", .{});
        for ([_]usize{ 0, 1, steps / 4, steps / 2, steps - 1 }) |stop| {
            try t.expect(try begin(&s, c[0], c[1], false));
            for (0..stop) |_| try t.expect(!try s.stepChange());
            try t.expectError(error.Working, run(&s, "layer.add", .{}));
            try t.expectError(error.Working, s.undo());
            try t.expectError(error.Working, s.beginStroke(.{ .layer = 1 }));
            s.cancelChange();
            try t.expectEqual(before + 2, (try s.open()).revision);
        }
        // Later commands count from here.
        try run(&s, "history.redo", .{});
        try run(&s, "history.undo", .{});
    }
}

test "a change can take the place of the newest state" {
    var s: Session = .{ .gpa = t.allocator };
    defer s.deinit();
    try run(&s, "document.create", .{ .width = 20, .height = 10, .background = .{ 200, 200, 200 } });
    const o = try s.open();
    try t.expectError(error.NothingToUndo, begin(&s, "paint.fill", .{ .layer = 1 }, true));
    try run(&s, "paint.fill", .{ .layer = 1, .color = .{ 0, 0, 0 }, .opacity = 0.5 });
    try t.expect(try begin(&s, "paint.fill", .{ .layer = 1, .color = .{ 255, 255, 255 }, .opacity = 0.5 }, true));
    // Until it is finished, the earlier state stays.
    try t.expectEqual(100, o.current().nodes.items[0].pixels.rgba(3, 3)[0]);
    while (!try s.stepChange()) {}
    try t.expectEqual(1, o.pos);
    try t.expectEqual(2, o.entries.items.len);
    try t.expectEqual(228, o.current().nodes.items[0].pixels.rgba(3, 3)[0]);
    try run(&s, "history.undo", .{});
    try t.expectEqual(200, o.current().nodes.items[0].pixels.rgba(3, 3)[0]);
}

/// A gray image with a red box (layer 2) and a green layer over everything (layer 3).
fn stacked() !Session {
    var s = try new(300, 40, .{ 100, 100, 100 });
    errdefer s.deinit();
    try run(&s, "layer.add", .{});
    try run(&s, "select.rectangle", .{ .x = 10, .y = 10, .width = 20, .height = 20 });
    try run(&s, "paint.fill", .{ .layer = 2, .color = .{ 255, 0, 0 } });
    try run(&s, "select.none", .{});
    try run(&s, "layer.add", .{});
    try run(&s, "paint.fill", .{ .layer = 3, .color = .{ 0, 255, 0 } });
    return s;
}

fn expectNear(a: []const u8, b: []const u8) !void {
    try t.expectEqual(a.len, b.len);
    var i: usize = 0;
    while (i < a.len) : (i += 4) {
        try t.expect(@abs(@as(i32, a[i + 3]) - b[i + 3]) <= 1);
        // Color means little where hardly anything is left of it.
        if (a[i + 3] < 128) continue;
        for (a[i..][0..3], b[i..][0..3]) |x, y| try t.expect(@abs(@as(i32, x) - y) <= 1);
    }
}

test "a clipped layer shows only where the one below does" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 3, .clip = true });
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 15, 15));
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 5, 5));
    // The opacity of the lower layer applies to the result, without its own color showing through.
    try run(&s, "layer.set", .{ .id = 2, .opacity = 0.5 });
    try t.expectEqual([4]u8{ 50, 178, 50, 255 }, try pixel(&s, 15, 15));
    try run(&s, "layer.set", .{ .id = 3, .opacity = 0.5 });
    try t.expectEqual([4]u8{ 114, 114, 50, 255 }, try pixel(&s, 15, 15));
    try run(&s, "layer.set", .{ .id = 2, .opacity = 1, .mode = "multiply" });
    try t.expectEqual([4]u8{ 50, 50, 0, 255 }, try pixel(&s, 15, 15));
    // An adjustment changes only the layer it is clipped to.
    try run(&s, "layer.set", .{ .id = 2, .mode = "normal" });
    try run(&s, "layer.delete", .{ .id = 3 });
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .invert = struct {}{} } });
    try run(&s, "layer.set", .{ .id = cur(&s).active, .clip = true });
    try t.expectEqual([4]u8{ 0, 255, 255, 255 }, try pixel(&s, 15, 15));
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 5, 5));
    try run(&s, "layer.set", .{ .id = 2, .visible = false });
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 15, 15));
}

test "a pass-through group works on what lies below it" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 3, .mode = "multiply" });
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .invert = struct {}{} } });
    const before = try image(&s);
    defer gpa.free(before);
    // Grouping changes nothing.
    try run(&s, "layer.group", .{ .id = 4 });
    try run(&s, "layer.arrange", .{ .id = 3, .parent = 5 });
    try t.expect((try cur(&s).node(5)).through);
    const grouped = try image(&s);
    defer gpa.free(grouped);
    try t.expectEqualSlices(u8, before, grouped);
    // The gray below was multiplied with green and inverted: 255 - 100 * 1, and 255 elsewhere.
    try t.expectEqual([4]u8{ 255, 155, 255, 255 }, try pixel(&s, 100, 5));
    // The opacity of the group fades the change, not the image.
    try run(&s, "layer.set", .{ .id = 5, .opacity = 0.5 });
    try t.expectEqual([4]u8{ 178, 128, 178, 255 }, try pixel(&s, 100, 5));
    // A blend mode makes it an image of its own again.
    try run(&s, "layer.set", .{ .id = 5, .opacity = 1, .mode = "normal" });
    try t.expect(!(try cur(&s).node(5)).through);
    try t.expectEqual([4]u8{ 255, 0, 255, 255 }, try pixel(&s, 100, 5));
    try t.expectError(error.InvalidParams, run(&s, "layer.set", .{ .id = 3, .through = true }));
}

test "pass-through groups are kept in files" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 3, .mode = "multiply" });
    try run(&s, "layer.group", .{ .id = 3 });
    try run(&s, "layer.set", .{ .id = 4, .opacity = 0.6 });
    const before = try image(&s);
    defer gpa.free(before);
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    try s.addDocument(try format.load(gpa, file), "native");
    const native = try image(&s);
    defer gpa.free(native);
    try t.expectEqualSlices(u8, before, native);
    var j = try jobs.Job.create(gpa, cur(&s), .psd, 1, null);
    defer j.destroy();
    const other = while (true) if (try j.step()) |f| break f;
    defer gpa.free(other);
    var w: psd.Warnings = .{};
    try s.addDocument(try psd.load(gpa, other, &w), "psd");
    try t.expectEqual(0, w.len);
    const after = try image(&s);
    defer gpa.free(after);
    try expectNear(before, after);
}

test "clipping needs a layer below, and new layers join it" {
    var s = try stacked();
    defer s.deinit();
    try t.expectError(error.NothingBelow, run(&s, "layer.set", .{ .id = 1, .clip = true }));
    try run(&s, "layer.set", .{ .id = 3, .clip = true });
    try run(&s, "layer.activate", .{ .id = 2 });
    try run(&s, "layer.add", .{});
    try t.expect((try cur(&s).node(4)).clip);
    try run(&s, "layer.duplicate", .{ .id = 2 });
    try t.expect((try cur(&s).node(5)).clip);
    try run(&s, "layer.group", .{ .id = 3 });
    try t.expect((try cur(&s).node(6)).clip and !(try cur(&s).node(3)).clip);
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, try pixel(&s, 5, 5));
    // At the bottom it has no effect, instead of hiding the layer.
    for ([_]u32{ 1, 2, 4, 5 }) |id| try run(&s, "layer.delete", .{ .id = id });
    try t.expectEqual([4]u8{ 0, 255, 0, 255 }, try pixel(&s, 5, 5));
}

test "clipping is kept in files" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 2, .opacity = 0.5 });
    try run(&s, "layer.set_style", .{ .id = 2, .style = .{ .shadow = .{ .size = 6 } } });
    try run(&s, "layer.set", .{ .id = 3, .clip = true, .opacity = 0.8 });
    const before = try image(&s);
    defer gpa.free(before);
    const file = try format.save(gpa, cur(&s), .compressed);
    defer gpa.free(file);
    try s.addDocument(try format.load(gpa, file), "native");
    const native = try image(&s);
    defer gpa.free(native);
    try t.expectEqualSlices(u8, before, native);
    var j = try jobs.Job.create(gpa, cur(&s), .psd, 1, null);
    defer j.destroy();
    const other = while (true) if (try j.step()) |f| break f;
    defer gpa.free(other);
    var w: psd.Warnings = .{};
    try s.addDocument(try psd.load(gpa, other, &w), "psd");
    try t.expectEqual(0, w.len);
    const after = try image(&s);
    defer gpa.free(after);
    try expectNear(before, after);
    try t.expect(cur(&s).nodes.items[cur(&s).nodes.items.len - 1].clip);
}

test "merging keeps the look" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 3, .opacity = 0.4 });
    try run(&s, "layer.set", .{ .id = 2, .opacity = 0.7, .name = "Box" });
    try run(&s, "layer.move", .{ .id = 3, .dx = -20, .dy = 0 });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "layer.merge_down", .{ .id = 3 });
    try t.expectEqual(2, cur(&s).nodes.items.len);
    try t.expectEqual(2, cur(&s).active);
    try t.expectEqualStrings("Box", (try cur(&s).node(2)).name);
    // What lies outside the canvas is still there.
    try t.expect((try cur(&s).node(2)).pixels.rgba(-10, 5)[3] > 0);
    const after = try image(&s);
    defer gpa.free(after);
    try expectNear(before, after);
    try t.expectError(error.NothingBelow, run(&s, "layer.merge_down", .{ .id = 1 }));
    try run(&s, "layer.set", .{ .id = 1, .locked = true });
    try t.expectError(error.LayerLocked, run(&s, "layer.merge_down", .{ .id = 2 }));
    try run(&s, "layer.set", .{ .id = 1, .locked = false, .visible = false });
    try t.expectError(error.LayerHidden, run(&s, "layer.merge_down", .{ .id = 2 }));
}

test "merging down respects clipping" {
    // Merging the clipped layer into its base, and a base together with what is clipped to it.
    for ([_]u32{ 3, 2 }) |id| {
        var s = try stacked();
        defer s.deinit();
        try run(&s, "layer.set", .{ .id = 3, .clip = true, .opacity = 0.5 });
        const before = try image(&s);
        defer gpa.free(before);
        try run(&s, "layer.merge_down", .{ .id = id });
        const after = try image(&s);
        defer gpa.free(after);
        try expectNear(before, after);
        try t.expectEqual(id - 1, cur(&s).nodes.items.len);
        try cur(&s).validate();
    }
}

test "groups, everything, or a copy can be merged" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.set", .{ .id = 3, .opacity = 0.4 });
    try run(&s, "layer.group", .{ .id = 3 });
    try run(&s, "layer.arrange", .{ .id = 2, .parent = 4 });
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 25, .height = 40 });
    try run(&s, "mask.add", .{ .id = 4 });
    try run(&s, "select.none", .{});
    try run(&s, "layer.set", .{ .id = 4, .opacity = 0.9, .mode = "screen" });
    const before = try image(&s);
    defer gpa.free(before);
    try run(&s, "layer.merge", .{ .id = 4 });
    try t.expectEqual(2, cur(&s).nodes.items.len);
    const n = try cur(&s).node(4);
    try t.expect(n.kind == .pixel and n.mask == null and n.mode == .screen);
    const one = try image(&s);
    defer gpa.free(one);
    try expectNear(before, one);
    try run(&s, "history.undo", .{});
    try run(&s, "layer.add_merged", .{});
    try t.expectEqual(5, cur(&s).nodes.items.len);
    try t.expectEqual(0, (try cur(&s).node(cur(&s).active)).parent);
    const two = try image(&s);
    defer gpa.free(two);
    try expectNear(before, two);
    try run(&s, "history.undo", .{});
    try run(&s, "document.flatten", .{});
    try t.expectEqual(1, cur(&s).nodes.items.len);
    const three = try image(&s);
    defer gpa.free(three);
    try expectNear(before, three);
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .invert = struct {}{} } });
    try t.expectError(error.NotPaintable, run(&s, "layer.merge", .{ .id = cur(&s).active }));
}

test "merging runs in steps and survives running out of memory" {
    var s = try stacked();
    defer s.deinit();
    try t.expect(try begin(&s, "document.flatten", .{}, false));
    var steps: usize = 0;
    while (!try s.stepChange()) steps += 1;
    try t.expect(steps >= 2);
    inline for (.{ "layer.merge_down", "layer.copy_selection", "select.grow", "document.rotate" }, .{
        "{\"id\":3}", "{\"id\":2,\"cut\":true}", "{\"radius\":3}", "{\"turns\":1}",
    }) |name, params| {
        var fail_at: usize = 0;
        while (true) : (fail_at += 1) {
            var failing = t.FailingAllocator.init(gpa, .{});
            var u: Session = .{ .gpa = failing.allocator() };
            defer u.deinit();
            try run(&u, "document.create", .{ .width = 30, .height = 30, .background = .{ 5, 6, 7 } });
            for (0..2) |_| try run(&u, "layer.add", .{});
            try run(&u, "paint.fill", .{ .layer = 2, .color = .{ 90, 0, 0 } });
            try run(&u, "select.rectangle", .{ .x = 5, .y = 5, .width = 9, .height = 9 });
            failing.fail_index = failing.alloc_index + fail_at;
            const r = commands.run(&u, "{\"name\":\"" ++ name ++ "\",\"params\":" ++ params ++ "}");
            failing.fail_index = std.math.maxInt(usize);
            if (r) |_| break else |e| try t.expectEqual(error.OutOfMemory, e);
            try t.expectEqual(3, cur(&u).nodes.items.len);
            try t.expectEqual([4]u8{ 90, 0, 0, 255 }, try pixel(&u, 10, 10));
        }
        try t.expect(fail_at > 5);
    }
}

test "copying and cutting what is selected" {
    var s = try stacked();
    defer s.deinit();
    try t.expectError(error.NoSelection, run(&s, "layer.copy_selection", .{ .id = 3 }));
    try run(&s, "layer.move", .{ .id = 3, .dx = 7, .dy = 3 });
    try run(&s, "select.rectangle", .{ .x = 100, .y = 10, .width = 20.5, .height = 10 });
    try run(&s, "layer.set", .{ .id = 3, .opacity = 0.5 });
    try run(&s, "layer.copy_selection", .{ .id = 3 });
    const n = (try cur(&s).node(4)).*;
    try t.expectEqual(0.5, n.opacity);
    try t.expectEqual(tile.Rect{ .x = 100, .y = 10, .w = 21, .h = 10 }, transform.extent(cur(&s), 4).?);
    try t.expectEqual([4]u8{ 0, 255, 0, 128 }, n.pixels.rgba(120 - 7, 12 - 3));
    try run(&s, "history.undo", .{});
    try run(&s, "layer.copy_selection", .{ .id = 3, .cut = true });
    try t.expectEqual(0, (try cur(&s).node(3)).pixels.rgba(110 - 7, 12 - 3)[3]);
    try t.expectEqual(127, (try cur(&s).node(3)).pixels.rgba(120 - 7, 12 - 3)[3]);
    try t.expectEqual(255, (try cur(&s).node(3)).pixels.rgba(121 - 7, 12 - 3)[3]);
    try t.expectError(error.Empty, run(&s, "layer.copy_selection", .{ .id = 2 }));
    // What a mask hides is not copied.
    try run(&s, "history.undo", .{});
    try run(&s, "select.invert", .{});
    try run(&s, "mask.add", .{ .id = 3 });
    try run(&s, "select.all", .{});
    try run(&s, "layer.copy_selection", .{ .id = 3 });
    try t.expectEqual(0, (try cur(&s).node(cur(&s).active)).pixels.rgba(110 - 7, 12 - 3)[3]);
}

test "growing, shrinking and following the edge of a selection" {
    var s = try new(60, 50, null);
    defer s.deinit();
    try t.expectError(error.NoSelection, run(&s, "select.grow", .{ .radius = 4 }));
    try run(&s, "select.rectangle", .{ .x = 20, .y = 20, .width = 10, .height = 10 });
    try run(&s, "select.grow", .{ .radius = 5 });
    const at = struct {
        fn f(x: *Session, px: i32, py: i32) u8 {
            return cur(x).selection.?.byte(px, py);
        }
    }.f;
    for ([_][2]i32{ .{ 15, 25 }, .{ 34, 25 }, .{ 25, 15 }, .{ 25, 34 } }) |p| try t.expectEqual(255, at(&s, p[0], p[1]));
    for ([_][2]i32{ .{ 14, 25 }, .{ 35, 25 }, .{ 15, 15 }, .{ 34, 34 } }) |p| try t.expectEqual(0, at(&s, p[0], p[1]));
    try run(&s, "history.undo", .{});
    try run(&s, "select.shrink", .{ .radius = 3 });
    try t.expectEqual(tile.Rect{ .x = 23, .y = 23, .w = 4, .h = 4 }, transform.content(&cur(&s).selection.?).?);
    try run(&s, "history.undo", .{});
    try run(&s, "select.border", .{ .width = 4 });
    for ([_][2]i32{ .{ 18, 25 }, .{ 21, 25 }, .{ 25, 31 } }) |p| try t.expectEqual(255, at(&s, p[0], p[1]));
    for ([_][2]i32{ .{ 17, 25 }, .{ 22, 25 }, .{ 25, 32 } }) |p| try t.expectEqual(0, at(&s, p[0], p[1]));
    // The edge of the image is not an edge of the selection.
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 30, .height = 50 });
    try run(&s, "select.shrink", .{ .radius = 5 });
    try t.expectEqual(tile.Rect{ .x = 0, .y = 0, .w = 25, .h = 50 }, transform.content(&cur(&s).selection.?).?);
}

test "a selection can come from a layer or mask" {
    var s = try stacked();
    defer s.deinit();
    try run(&s, "layer.move", .{ .id = 2, .dx = 5, .dy = 0 });
    try run(&s, "select.from_layer", .{ .id = 2 });
    try t.expectEqual(tile.Rect{ .x = 15, .y = 10, .w = 20, .h = 20 }, transform.content(&cur(&s).selection.?).?);
    try t.expectError(error.NoMask, run(&s, "select.from_layer", .{ .id = 2, .from = "mask" }));
    try run(&s, "mask.add", .{ .id = 3 });
    try run(&s, "select.rectangle", .{ .x = 0, .y = 0, .width = 20, .height = 40 });
    try run(&s, "select.from_layer", .{ .id = 3, .from = "mask", .combine = "subtract" });
    const p = &cur(&s).selection.?;
    for ([_][3]i32{ .{ 16, 15, 0 }, .{ 14, 15, 255 }, .{ 16, 5, 255 }, .{ 25, 5, 0 } }) |q| try t.expectEqual(q[2], p.byte(q[0], q[1]));
}

test "turning and mirroring the image is exact" {
    var s = try new(300, 270, .{ 9, 9, 9 });
    defer s.deinit();
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = 1, .color = .{ 200, 10, 60 } }, .from = .{ 0, 0 }, .to = .{ 300, 200 }, .end = .{ 0, 90, 200 }, .end_opacity = 0.3 });
    try run(&s, "layer.move", .{ .id = 1, .dx = -13, .dy = 31 });
    try run(&s, "select.ellipse", .{ .x = 20, .y = 30, .width = 200, .height = 100 });
    try run(&s, "mask.add", .{ .id = 1 });
    const before = try image(&s);
    defer gpa.free(before);
    var selected = try cur(&s).selection.?.clone(gpa);
    defer selected.deinit(gpa);
    const corner = try pixel(&s, 60, 50);
    try run(&s, "document.rotate", .{ .turns = 1 });
    try t.expectEqual([2]i32{ 270, 300 }, .{ cur(&s).w, cur(&s).h });
    try t.expectEqual(corner, try pixel(&s, 269 - 50, 60));
    try run(&s, "document.rotate", .{ .turns = 1 });
    try run(&s, "document.rotate", .{ .turns = 2 });
    const turned = try image(&s);
    defer gpa.free(turned);
    try t.expectEqualSlices(u8, before, turned);
    try run(&s, "document.rotate", .{ .turns = 3 });
    try t.expectEqual(corner, try pixel(&s, 50, 299 - 60));
    try run(&s, "document.rotate", .{ .turns = 1 });
    for ([_][]const u8{ "horizontal", "vertical" }) |axis| {
        try run(&s, "document.flip", .{ .axis = axis });
        try t.expectEqual(corner, try pixel(&s, if (axis[0] == 'h') 299 - 60 else 60, if (axis[0] == 'h') 50 else 269 - 50));
        try run(&s, "document.flip", .{ .axis = axis });
    }
    try t.expect(cur(&s).selection.?.eql(&selected, cur(&s).canvas()));
    try t.expectError(error.InvalidParams, run(&s, "document.rotate", .{ .turns = 4 }));
}

test "every blend mode survives a PSD file" {
    var s = try stacked();
    defer s.deinit();
    for (std.enums.values(bl.Mode)) |mode| {
        try run(&s, "layer.set", .{ .id = 3, .mode = @tagName(mode) });
        var j = try jobs.Job.create(gpa, cur(&s), .psd, 1, null);
        defer j.destroy();
        const file = while (true) if (try j.step()) |f| break f;
        defer gpa.free(file);
        var w: psd.Warnings = .{};
        var d = try psd.load(gpa, file, &w);
        defer d.deinit(gpa);
        try t.expectEqual(mode, d.nodes.items[2].mode);
        try t.expectEqual(0, w.len);
    }
}

test "PSD layers clipped to an adjustment stay visible" {
    // Bottom to top: a layer, then one of the kind given, then one that is clipped.
    for ([_]?[]const u8{ "levl", null }) |extra| {
        var p: Psd = .{};
        defer p.out.deinit(gpa);
        try p.text("8BPS\x00\x01\x00\x00\x00\x00\x00\x00");
        try p.int(u16, 3);
        try p.int(u32, 1);
        try p.int(u32, 1);
        try p.int(u16, 8);
        try p.int(u16, 3);
        try p.int(u32, 0);
        try p.int(u32, 0);
        const all = try p.begin();
        const info = try p.begin();
        try p.int(i16, 2);
        try p.layer(.{ 0, 0, 0, 0 }, &.{}, "norm", 255, null, null, extra);
        const at = p.out.items.len;
        try p.layer(.{ 0, 0, 1, 1 }, &.{.{ 0, 3 }}, "norm", 255, null, null, null);
        const flag = std.mem.indexOfPos(u8, p.out.items, at, "8BIMnorm\xff").? + 9;
        p.out.items[flag] = 1;
        try p.text("\x00\x00\x80");
        p.end(info);
        p.end(all);
        var w: psd.Warnings = .{};
        var d = try psd.load(gpa, p.out.items, &w);
        defer d.deinit(gpa);
        try t.expectEqual(extra == null, d.nodes.items[1].clip);
    }
}
