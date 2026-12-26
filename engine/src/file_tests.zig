//! Files with 16 bits for each channel, other kinds of colors, and color profiles.
const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const color = @import("color.zig");
const commands = @import("commands.zig");
const composite = @import("composite.zig");
const doc = @import("document.zig");
const jobs = @import("jobs.zig");
const png = @import("png.zig");
const format = @import("format.zig");
const probe = @import("probe.zig");
const psd = @import("psd.zig");
const tiff = @import("tiff.zig");
const tile = @import("tile.zig");
const Session = @import("session.zig").Session;

/// The values that the samples were made from: 23 by 17 pixels of RGBA with 16 bits, the low byte first.
const source = @embedFile("samples/deep.rgba16");

fn value(b: []const u8, i: usize) u16 {
    return std.mem.readInt(u16, b[i * 2 ..][0..2], .little);
}

fn run(s: *Session, comptime name: []const u8, params: anytype) !void {
    const text = try std.json.Stringify.valueAlloc(gpa, .{ .name = name, .params = params }, .{});
    defer gpa.free(text);
    try commands.run(s, text);
}

fn cur(s: *Session) *doc.Document {
    return s.docs.items[s.active].current();
}

fn made(d: *const doc.Document, kind: jobs.Kind, o: jobs.Options) ![]u8 {
    var j = try jobs.Job.start(gpa, d, kind, o);
    defer j.destroy();
    while (true) if (try j.step()) |out| return out;
}

fn look(d: *const doc.Document) ![]u16 {
    const out = try gpa.alloc(u16, @intCast(d.w * d.h * 4));
    errdefer gpa.free(out);
    try composite.renderAs(gpa, d, d.canvas(), u16, out);
    return out;
}

test "PNG files from another program" {
    // Made with ImageMagick. These have more than 8 bits.
    inline for (.{ "deep", "deep_laced", "deep_alpha" }) |name| {
        const file = @embedFile("samples/png_" ++ name ++ ".png");
        const info = try probe.probe(file);
        try t.expectEqual(probe.Info{ .format = .png, .width = 23, .height = 17, .bits = 16 }, info);
        var p = try png.read(gpa, file);
        defer p.deinit(gpa);
        try t.expectEqual([2]i32{ 23, 17 }, .{ p.w, p.h });
        const clear = std.mem.eql(u8, name, "deep_alpha");
        for (p.wide, 0..) |v, i| try t.expectEqual(if (i % 4 == 3 and !clear) 65535 else value(source, i), v);
    }
    var g = try png.read(gpa, @embedFile("samples/png_deep_gray.png"));
    defer g.deinit(gpa);
    for (g.wide, 0..) |v, i| try t.expectEqual(value(@embedFile("samples/png_deep_gray.rgba16"), i), v);
    // And these have less.
    inline for (.{ "laced_palette", "gray2", "gray_alpha", "mono" }) |name| {
        var p = try png.read(gpa, @embedFile("samples/png_" ++ name ++ ".png"));
        defer p.deinit(gpa);
        try t.expectEqualSlices(u8, @embedFile("samples/png_" ++ name ++ ".rgba"), p.px);
    }
}

test "TIFF files with 16 and 32 bits keep them" {
    inline for (.{ "deep_big", "deep_tiles" }) |name| {
        var p = try tiff.read(gpa, @embedFile("samples/" ++ name ++ ".tif"));
        defer p.deinit(gpa);
        const clear = std.mem.eql(u8, name, "deep_tiles");
        for (p.wide, 0..) |v, i| try t.expectEqual(if (i % 4 == 3 and !clear) 65535 else value(source, i), v);
    }
    // Amounts of light, so the numbers follow the curve of sRGB.
    inline for (.{ "float", "float_big" }) |name| {
        var p = try tiff.read(gpa, @embedFile("samples/" ++ name ++ ".tif"));
        defer p.deinit(gpa);
        for (p.wide, 0..) |v, i| {
            const x = @as(f64, @floatFromInt(value(source, i))) / 65535;
            const want = if (i % 4 == 3) 1 else if (x <= 0.0031308) x * 12.92 else 1.055 * std.math.pow(f64, x, 1.0 / 2.4) - 0.055;
            try t.expectApproxEqAbs(want * 65535, @as(f64, @floatFromInt(v)), 1.1);
        }
    }
}

test "a PSD file with 16 bits from another program keeps them" {
    var w: psd.Warnings = .{};
    var d = try psd.load(gpa, @embedFile("samples/deep.psd"), &w);
    defer d.deinit(gpa);
    try t.expect(d.deep);
    for (0..23 * 17) |i| {
        const p = d.nodes.items[0].shown().wideRgba(@intCast(i % 23), @intCast(i / 23));
        try t.expectEqual(value(source, i * 4 + 3), p[3]);
        if (p[3] > 0) for (0..3) |c| try t.expectEqual(value(source, i * 4 + c), p[c]);
    }
}

/// A document with 16 bits, two layers, a mask and values of all kinds.
fn sample(solid: bool) !Session {
    var s: Session = .{ .gpa = gpa };
    errdefer s.deinit();
    try run(&s, "document.create", .{ .width = 300, .height = 90, .background = @as(?[3]u16, if (solid) .{ 200, 220, 240 } else null) });
    try run(&s, "document.set_depth", .{ .bits = 16 });
    var random: std.Random.DefaultPrng = .init(3);
    const r = random.random();
    const px = try gpa.alloc(u16, 280 * 70 * 4);
    defer gpa.free(px);
    for (px, 0..) |*v, i| v.* = if (i % 4 == 3) (if (i % 28 == 3) 65535 else r.int(u16)) else @intCast((i * 17 + r.uintLessThan(usize, 900)) % 65536);
    try run(&s, "layer.add", .{});
    const d = cur(&s);
    const n = try d.node(d.active);
    try n.pixels.writeWide(gpa, .{ .x = 5, .y = 9, .w = 280, .h = 70 }, px);
    n.mask = .{ .bpp = 1, .deep = true };
    const m = px[0 .. 150 * 60];
    for (m) |*v| v.* = r.int(u16);
    try n.mask.?.writeWide(gpa, .{ .x = 20, .y = 11, .w = 150, .h = 60 }, m);
    return s;
}

test "16-bit files open again with the same pixels" {
    for ([_]bool{ true, false }) |solid| {
        var s = try sample(solid);
        defer s.deinit();
        const before = try look(cur(&s));
        defer gpa.free(before);
        var odd: usize = 0;
        for (before) |v| odd += @intFromBool(v % 257 != 0);
        try t.expect(odd > 1000);
        for ([_]jobs.Kind{ .png, .tiff }) |kind| {
            const file = try made(cur(&s), kind, .{ .bits = 16 });
            defer gpa.free(file);
            var p = if (kind == .png) try png.read(gpa, file) else try tiff.read(gpa, file);
            defer p.deinit(gpa);
            try t.expect(!p.ignored);
            try t.expectEqualSlices(u16, before, p.wide);
            // The usual 8 bits are the same colors, rounded.
            const small = try made(cur(&s), kind, .{});
            defer gpa.free(small);
            var q = if (kind == .png) try png.read(gpa, small) else try tiff.read(gpa, small);
            defer q.deinit(gpa);
            for (before, q.px) |a, b| try t.expect(@abs(tile.value(a) - @as(f32, @floatFromInt(b))) < 0.51);
        }
        const file = try made(cur(&s), .psd, .{ .bits = 16 });
        defer gpa.free(file);
        var w: psd.Warnings = .{};
        var d = try psd.load(gpa, file, &w);
        defer d.deinit(gpa);
        try t.expectEqual(0, w.len);
        try t.expect(d.deep);
        try t.expectEqual(2, d.nodes.items.len);
        const after = try look(&d);
        defer gpa.free(after);
        try t.expectEqualSlices(u16, before, after);
        // Also each layer by itself, and its mask.
        for (cur(&s).nodes.items, d.nodes.items) |*a, *b| for (0..90) |y| for (0..300) |x| {
            const p = a.pixels.wideRgba(@as(i32, @intCast(x)) - a.x, @as(i32, @intCast(y)) - a.y);
            const q = b.pixels.wideRgba(@as(i32, @intCast(x)) - b.x, @as(i32, @intCast(y)) - b.y);
            if (p[3] > 0) try t.expectEqual(p, q);
            if (a.mask) |*m| try t.expectEqual(m.wideByte(@intCast(x), @intCast(y)), b.mask.?.wideByte(@intCast(x), @intCast(y)));
        };
        // Programs that ignore layers find the same picture, on white where it is clear.
        var f = try psd.flattened(gpa, file);
        defer f.deinit(gpa);
        for (0..90 * 300) |i| {
            const p = f.nodes.items[0].pixels.wideRgba(@intCast(i % 300), @intCast(i / 300));
            const a: u64 = before[i * 4 + 3];
            for (0..3) |c| try t.expectEqual((before[i * 4 + c] * a + 65535 * (65535 - a) + 32767) / 65535, p[c]);
        }
    }
}

test "scaled exports keep 16 bits too" {
    var s = try sample(true);
    defer s.deinit();
    const file = try made(cur(&s), .png, .{ .bits = 16, .scale = 0.5 });
    defer gpa.free(file);
    var p = try png.read(gpa, file);
    defer p.deinit(gpa);
    try t.expectEqual([2]i32{ 150, 45 }, .{ p.w, p.h });
    var odd: usize = 0;
    for (p.wide) |v| odd += @intFromBool(v % 257 != 0);
    try t.expect(odd > 1000);
}

/// Colors in 16 bits, as the library "Little CMS" gives them for the profiles of the samples.
const wide_colors = [_][3]u16{ .{ 65535, 65535, 65535 }, .{ 0, 0, 0 }, .{ 33161, 33161, 33161 }, .{ 56290, 9539, 8657 }, .{ 0, 47482, 11766 }, .{ 1464, 15008, 53812 }, .{ 65535, 0, 0 } };
const dot_colors = [_][3]u16{ @splat(0), @splat(24384), @splat(41337), @splat(65535) };
const ink_colors = [_][3]u16{ .{ 65535, 65535, 65535 }, .{ 0, 0, 0 }, .{ 22578, 45855, 54149 }, .{ 55959, 24840, 38198 }, .{ 62276, 59298, 22592 }, .{ 14087, 14219, 16006 }, .{ 46723, 47165, 37035 }, .{ 44977, 27302, 28058 } };

/// Allows `most` steps of 255.
fn expectColors(want: []const [3]u16, p: anytype, most: f32) !void {
    for (want, 0..) |c, i| for (0..3) |k| {
        const v = if (@TypeOf(p) == *color.Picture) (if (p.wide.len > 0) tile.value(p.wide[i * 4 + k]) else @as(f32, @floatFromInt(p.px[i * 4 + k]))) else tile.value(p.nodes.items[0].pixels.wideRgba(@intCast(i), 0)[k]);
        if (@abs(tile.value(c[k]) - v) > most) {
            std.debug.print("color {} channel {}: expected {d:.2}, found {d:.2}\n", .{ i, k, tile.value(c[k]), v });
            return error.TestExpectedEqual;
        }
    };
}

test "embedded profiles say what the colors are" {
    var p = try png.read(gpa, @embedFile("samples/wide.png"));
    defer p.deinit(gpa);
    try t.expect(p.wide.len == 0 and !p.ignored);
    try expectColors(&wide_colors, &p, 0.52);
    var q = try png.read(gpa, @embedFile("samples/wide16.png"));
    defer q.deinit(gpa);
    try expectColors(&wide_colors, &q, 0.1);
    inline for (.{ "wide", "dot", "ink" }, .{ &wide_colors, &dot_colors, &ink_colors }) |name, want| {
        var r = try tiff.read(gpa, @embedFile("samples/" ++ name ++ ".tif"));
        defer r.deinit(gpa);
        try t.expect(!r.ignored);
        try expectColors(want, &r, 0.55);
        var w: psd.Warnings = .{};
        var d = try psd.load(gpa, @embedFile("samples/" ++ name ++ ".psd"), &w);
        defer d.deinit(gpa);
        try expectColors(want, &d, if (d.deep) 0.1 else 0.55);
        // Only the change from inks to RGB is worth a word.
        try t.expectEqual(@as(usize, @intFromBool(std.mem.eql(u8, name, "ink"))), w.len);
    }
}

test "written files say that they are sRGB" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const p = try color.Profile.read(arena.allocator(), &color.plain_profile);
    try t.expect(p.space == .rgb and p.plain());
    var s = try sample(true);
    defer s.deinit();
    for ([_]jobs.Kind{ .tiff, .psd }) |kind| {
        const file = try made(cur(&s), kind, .{});
        defer gpa.free(file);
        try t.expect(std.mem.indexOf(u8, file, &color.plain_profile) != null);
    }
}

test "damaged profiles are left out, and the picture still opens" {
    var random: std.Random.DefaultPrng = .init(5);
    const r = random.random();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    inline for (.{ "wide", "dot", "ink" }) |name| {
        const good = @embedFile("samples/" ++ name ++ ".icc");
        var b: [good.len]u8 = undefined;
        for (0..400) |k| {
            @memcpy(&b, good);
            for (0..1 + k % 5) |_| b[r.uintLessThan(usize, b.len)] = r.int(u8);
            const cut = b[0..if (k % 3 == 0) r.uintLessThan(usize, b.len) else b.len];
            _ = arena.reset(.retain_capacity);
            const p = color.Profile.read(arena.allocator(), cut) catch |e| {
                try t.expect(e == error.BadFile or e == error.Unsupported);
                continue;
            };
            for (0..20) |_| for (p.convert(.{ r.float(f32), r.float(f32), r.float(f32), r.float(f32) })) |v| try t.expect(v >= 0 and v <= 1);
        }
        // The same in a file: the profile is there, but it is not one.
        const file = try gpa.dupe(u8, @embedFile("samples/" ++ name ++ ".tif"));
        defer gpa.free(file);
        const at = std.mem.indexOf(u8, file, good).?;
        file[at + 36] = 'x';
        var p = try tiff.read(gpa, file);
        defer p.deinit(gpa);
        try t.expect(p.ignored);
    }
}

test "damaged files with 16 bits are refused without crashing" {
    var random: std.Random.DefaultPrng = .init(6);
    const r = random.random();
    inline for (.{ "png_deep_alpha.png", "png_deep_laced.png", "png_laced_palette.png", "wide.png", "float.tif", "float_big.tif", "deep_tiles.tif", "deep_big.tif", "deep.psd", "ink.psd", "wide.psd" }) |name| {
        const good = @embedFile("samples/" ++ name);
        const b = try gpa.alloc(u8, good.len);
        defer gpa.free(b);
        for (0..80) |k| {
            @memcpy(b, good);
            for (0..1 + k % 4) |_| b[r.uintLessThan(usize, b.len)] = r.int(u8);
            const cut = b[0..if (k % 3 == 0) r.uintLessThan(usize, b.len) else b.len];
            if (std.mem.endsWith(u8, name, ".psd")) {
                var w: psd.Warnings = .{};
                if (psd.load(gpa, cut, &w)) |loaded| {
                    var d = loaded;
                    d.deinit(gpa);
                } else |e| try t.expect(e != error.OutOfMemory);
                continue;
            }
            // Checksums would find nearly all damage in PNG files, so they are made right again.
            if (std.mem.endsWith(u8, name, ".png")) {
                var i: usize = 8;
                while (cut.len >= i + 12) {
                    const n = std.mem.readInt(u32, cut[i..][0..4], .big);
                    if (n > cut.len - i - 12) break;
                    std.mem.writeInt(u32, cut[i + 8 + n ..][0..4], std.hash.Crc32.hash(cut[i + 4 ..][0 .. n + 4]), .big);
                    i += n + 12;
                }
            }
            if (if (std.mem.endsWith(u8, name, ".png")) png.read(gpa, cut) else tiff.read(gpa, cut)) |read| {
                var p = read;
                p.deinit(gpa);
            } else |e| try t.expect(e != error.OutOfMemory);
        }
    }
}

test "a file in pieces is the same as in one" {
    var d: doc.Document = .{ .w = 1536, .h = 1536 };
    defer d.deinit(gpa);
    // Noise, because it does not get smaller.
    const px = try gpa.alloc(u8, 1536 * 1536 * 4);
    defer gpa.free(px);
    var rng = std.Random.DefaultPrng.init(1);
    rng.random().bytes(px);
    const n = try d.add(gpa, .pixel, "Noise");
    try n.pixels.write(gpa, .{ .x = 0, .y = 0, .w = 1536, .h = 1536 }, px);
    const whole = try format.save(gpa, &d, .compressed);
    defer gpa.free(whole);
    const j = try jobs.Job.start(gpa, &d, .save, .{ .pieces = true });
    defer j.destroy();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var count: usize = 0;
    while (true) if (try j.step()) |piece| {
        defer gpa.free(piece);
        try out.appendSlice(gpa, piece);
        count += 1;
        if (!j.piece_only) break;
        try t.expect(piece.len >= 4 << 20 and piece.len < 6 << 20);
    };
    try t.expect(count >= 2);
    try t.expectEqualSlices(u8, whole, out.items);
}

test "clearing the history keeps the image and frees the rest" {
    var s: Session = .{ .gpa = gpa };
    defer s.deinit();
    const start = tile.live_bytes;
    try commands.run(&s, "{\"name\":\"document.create\",\"params\":{\"width\":600,\"height\":600,\"background\":[1,2,3]}}");
    for (0..6) |i| {
        var buf: [120]u8 = undefined;
        try commands.run(&s, try std.fmt.bufPrint(&buf, "{{\"name\":\"paint.fill\",\"params\":{{\"layer\":1,\"color\":[{d},200,210]}}}}", .{200 + i}));
    }
    try s.undo();
    const o = try s.open();
    const revision = o.revision;
    const full = tile.live_bytes - start;
    try commands.run(&s, "{\"name\":\"history.clear\"}");
    try t.expect((tile.live_bytes - start) * 3 < full);
    try t.expectEqual(revision, o.revision);
    var px: [4]u8 = undefined;
    try composite.render(gpa, o.current(), .{ .x = 9, .y = 9, .w = 1, .h = 1 }, &px);
    try t.expectEqual([4]u8{ 204, 200, 210, 255 }, px);
    try t.expectError(error.NothingToUndo, s.undo());
    try t.expectError(error.NothingToRedo, s.redo());
    try commands.run(&s, "{\"name\":\"paint.fill\",\"params\":{\"layer\":1,\"color\":[9,200,210]}}");
    try s.undo();
}
