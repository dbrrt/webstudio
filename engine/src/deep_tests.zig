//! Documents with 16 bits for each channel.
const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const tile = @import("tile.zig");
const doc = @import("document.zig");
const commands = @import("commands.zig");
const composite = @import("composite.zig");
const filter = @import("filter.zig");
const format = @import("format.zig");
const Session = @import("session.zig").Session;

fn run(s: *Session, comptime name: []const u8, params: anytype) !void {
    const text = try std.json.Stringify.valueAlloc(gpa, .{ .name = name, .params = params }, .{});
    defer gpa.free(text);
    commands.run(s, text) catch |e| {
        std.debug.print("{s}: {s}\n", .{ text, @errorName(e) });
        return e;
    };
}

fn cur(s: *Session) *doc.Document {
    return s.docs.items[s.active].current();
}

const w = 1024;

/// A document with a gradient from black to white over its whole width.
fn ramp(bits: u8, h: i32) !Session {
    var s: Session = .{ .gpa = gpa };
    errdefer s.deinit();
    try run(&s, "document.create", .{ .width = w, .height = h, .background = @as(?[3]u16, null) });
    if (bits == 16) try run(&s, "document.set_depth", .{ .bits = 16 });
    try run(&s, "layer.add", .{});
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = cur(&s).active, .color = [3]u16{ 0, 0, 0 } }, .end = [3]u16{ 255, 255, 255 }, .from = [2]f32{ 0, 0 }, .to = [2]f32{ w, 0 } });
    return s;
}

/// A row of the finished picture.
fn row(s: *Session, y: i32) ![w][4]u16 {
    var out: [w][4]u16 = undefined;
    const d = cur(s);
    try composite.renderAs(gpa, d, .{ .x = 0, .y = y, .w = @min(w, d.w), .h = 1 }, u16, @ptrCast(out[0..@intCast(@min(w, d.w))]));
    return out;
}

/// How many different values of green there are.
fn steps(r: []const [4]u16) !usize {
    var seen: std.AutoHashMapUnmanaged(u16, void) = .empty;
    defer seen.deinit(gpa);
    for (r) |p| try seen.put(gpa, p[1], {});
    return seen.count();
}

test "8-bit writes keep the lower bits of values that stay the same" {
    var p: tile.Plane = .{ .bpp = 1, .deep = true };
    defer p.deinit(gpa);
    const r: tile.Rect = .{ .x = -2, .y = 0, .w = 4, .h = 1 };
    try p.writeWide(gpa, r, &.{ 1000, 40000, 65535, 0 });
    var narrow: [4]u8 = undefined;
    p.read(r, &narrow);
    try t.expectEqual([4]u8{ 4, 156, 255, 0 }, narrow);
    narrow[1] = 7;
    try p.write(gpa, r, &narrow);
    var wide: [4]u16 = undefined;
    p.readWide(r, &wide);
    try t.expectEqual([4]u16{ 1000, 7 * 257, 65535, 0 }, wide);
    // Copies are independent, and hold as much.
    var c = try p.clone(gpa);
    defer c.deinit(gpa);
    try c.writeWide(gpa, .{ .x = 1, .y = 0, .w = 1, .h = 1 }, &.{123});
    try t.expectEqual(123, c.wideByte(1, 0));
    try t.expectEqual(1000, c.wideByte(-2, 0));
    try t.expectEqual(0, p.wideByte(1, 0));
    try c.setDeep(gpa, false);
    try t.expectEqual(4 * 257, c.wideByte(-2, 0));
    try t.expectEqual(1000, p.wideByte(-2, 0));
}

test "tiles that need only 8 bits have only 8" {
    const before = tile.live_bytes;
    var p: tile.Plane = .{ .bpp = 4, .deep = true };
    defer p.deinit(gpa);
    try p.writeWide(gpa, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, &.{ 257, 514, 0, 65535 });
    try t.expectEqual(tile.size * tile.size * 4, tile.live_bytes - before);
    try p.writeWide(gpa, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, &.{ 258, 514, 0, 65535 });
    try t.expectEqual(tile.size * tile.size * 8, tile.live_bytes - before);
    try t.expectEqual([4]u16{ 258, 514, 0, 65535 }, p.wideRgba(0, 0));
}

test "every 16-bit value survives a pixel layer and the compositor" {
    var s: Session = .{ .gpa = gpa };
    defer s.deinit();
    try run(&s, "document.create", .{ .width = 256, .height = 256, .background = [3]u16{ 255, 255, 255 } });
    try run(&s, "document.set_depth", .{ .bits = 16 });
    const px = try gpa.alloc(u16, 65536 * 4);
    defer gpa.free(px);
    for (0..65536) |i| px[i * 4 ..][0..4].* = .{ @intCast(i), @intCast(65535 - i), @truncate(i *% 40503), 65535 };
    const r: tile.Rect = .{ .x = 0, .y = 0, .w = 256, .h = 256 };
    try cur(&s).nodes.items[0].pixels.writeWide(gpa, r, px);
    const out = try gpa.alloc(u16, px.len);
    defer gpa.free(out);
    try composite.renderAs(gpa, cur(&s), r, u16, out);
    try t.expectEqualSlices(u16, px, out);
}

test "a gradient has no bands with 16 bits" {
    var s = try ramp(16, 8);
    defer s.deinit();
    const a = try row(&s, 4);
    try t.expectEqual(w, try steps(&a));
    // A tenth of the range is kept, and then spread out again.
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .out_black = 100, .out_white = 125 } } });
    try run(&s, "layer.add_merged", .{});
    try run(&s, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .in_black = 100, .in_white = 125 } } });
    const b = try row(&s, 4);
    for (a, b) |p, q| try t.expect(@abs(@as(i32, p[1]) - q[1]) < 40);

    var old = try ramp(8, 8);
    defer old.deinit();
    try run(&old, "layer.add_adjustment", .{ .settings = .{ .levels = .{ .out_black = 100, .out_white = 125 } } });
    try run(&old, "layer.add_merged", .{});
    try t.expect(try steps(&try row(&old, 4)) <= 26);
}

test "every way to make a gradient has fine steps" {
    const ways = .{
        .{ "layer.add_fill", .{ .fill = .{ .kind = .gradient, .color = [3]u16{ 0, 0, 0 }, .end = [3]u16{ 255, 255, 255 }, .to = [2]f32{ w, 0 } } } },
        .{ "layer.set_style", .{ .id = 1, .style = .{ .gradient = .{ .color = [3]u16{ 0, 0, 0 }, .end = [3]u16{ 255, 255, 255 }, .angle = 0 } } } },
    };
    inline for (ways) |way| {
        var s: Session = .{ .gpa = gpa };
        defer s.deinit();
        try run(&s, "document.create", .{ .width = w, .height = 8, .background = [3]u16{ 255, 255, 255 } });
        try run(&s, way[0], way[1]);
        try t.expect(try steps(&try row(&s, 4)) < 300);
        // What is drawn from settings is drawn again.
        try run(&s, "document.set_depth", .{ .bits = 16 });
        try t.expect(try steps(&try row(&s, 4)) > 1000);
        try run(&s, "document.set_depth", .{ .bits = 8 });
        try t.expect(try steps(&try row(&s, 4)) < 300);
    }
}

test "a gradient on a mask has fine steps" {
    var s: Session = .{ .gpa = gpa };
    defer s.deinit();
    try run(&s, "document.create", .{ .width = w, .height = 8, .background = [3]u16{ 0, 0, 0 } });
    try run(&s, "document.set_depth", .{ .bits = 16 });
    try run(&s, "layer.add", .{});
    const id = cur(&s).active;
    try run(&s, "paint.fill", .{ .layer = id, .color = [3]u16{ 255, 255, 255 } });
    try run(&s, "mask.add", .{ .id = id });
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = id, .target = .mask, .color = [3]u16{ 0, 0, 0 } }, .end = [3]u16{ 255, 255, 255 }, .from = [2]f32{ 0, 0 }, .to = [2]f32{ w, 0 } });
    try t.expect(try steps(&try row(&s, 4)) > 1000);
}

test "filters give the same in 8 and 16 bits, but with finer steps" {
    inline for (std.meta.fields(filter.Filter)) |f| {
        const kind = @field(filter.Kind, f.name);
        // These do not depend on the picture, or are meant to have few colors.
        const few = switch (kind) {
            .texture, .halftone, .dither, .find_edges, .emboss, .drawn_edges, .high_pass, .pixelate, .kernel => true,
            else => false,
        };
        const v: f.type = .{};
        var a = try ramp(8, 40);
        defer a.deinit();
        var b = try ramp(16, 40);
        defer b.deinit();
        for ([_]*Session{ &a, &b }) |s| {
            const n = try cur(s).node(cur(s).active);
            var r = try filter.Run.init(gpa, cur(s), n.id, .pixels, @unionInit(filter.Filter, f.name, v)) orelse continue;
            defer r.deinit(gpa);
            while (!try r.step(gpa, cur(s))) {}
        }
        const p = try row(&a, 20);
        const q = try row(&b, 20);
        var most: u32 = 0;
        for (p, q) |x, y| for (x, y) |i, j| {
            most = @max(most, @max(i, j) - @min(i, j));
        };
        // Noise and sharp edges magnify what is rounded.
        const allowed: u32 = switch (kind) {
            .dither, .halftone, .drawn_edges, .oil => 65535,
            // These are steep near black, or magnify what is rounded.
            .shadows_highlights => 257 * 6,
            .find_edges => 257 * 3,
            else => 257 * 2,
        };
        errdefer std.debug.print("{s}: differs by {d}, {d} and {d} steps\n", .{ f.name, most, steps(&p) catch 0, steps(&q) catch 0 });
        try t.expect(most <= allowed);
        if (!few) try t.expect(try steps(&q) > 700);
    }
}

test "changes of every kind keep fine steps" {
    const changes = .{
        .{ "layer.add_filter", .{ .filter = .{ .gaussian_blur = .{ .radius = 2 } } } },
        .{ "layer.transform", .{ .rotate = 1.0 } },
        .{ "layer.distort", .{ .corners = [4][2]f64{ .{ 0, 0 }, .{ w, 2 }, .{ w, 64 }, .{ 0, 60 } } } },
        .{ "layer.scale_content", .{ .width = w - 24, .height = 64 } },
        .{ "layer.duplicate", .{ .id = 0 } },
        .{ "layer.copy_selection", .{ .cut = true } },
        .{ "layer.set_style", .{ .style = .{ .overlay = .{ .color = [3]u16{ 255, 0, 0 }, .opacity = 0.3 } } } },
        .{ "layer.set_style", .{ .style = .{ .inner_shadow = .{ .size = 4 } } } },
    };
    inline for (changes) |c| {
        var s = try ramp(16, 64);
        defer s.deinit();
        const id = cur(&s).active;
        if (comptime std.mem.eql(u8, c[0], "layer.copy_selection")) try run(&s, "select.rectangle", .{ .x = 0, .y = 10, .width = w, .height = 40 });
        const text = try std.json.Stringify.valueAlloc(gpa, .{ .name = c[0], .params = c[1] }, .{});
        defer gpa.free(text);
        var parsed = try std.json.parseFromSlice(std.json.Value, gpa, text, .{});
        defer parsed.deinit();
        try parsed.value.object.getPtr("params").?.object.put(parsed.arena.allocator(), "id", .{ .integer = id });
        const with = try std.json.Stringify.valueAlloc(gpa, parsed.value, .{});
        defer gpa.free(with);
        errdefer std.debug.print("{s}\n", .{with});
        try commands.run(&s, with);
        try t.expect(try steps(&try row(&s, 32)) > 900);
        try run(&s, "document.flatten", .{});
        try t.expect(try steps(&try row(&s, 32)) > 900);
    }
}

test "brushes keep fine steps" {
    inline for (.{ "paint", "blur", "sharpen", "dodge", "burn", "smudge", "clone", "heal", "recolor" }) |effect| {
        var s = try ramp(16, 40);
        defer s.deinit();
        try run(&s, "paint.stroke", .{
            .brush = .{ .layer = cur(&s).active, .size = 60, .opacity = 0.5, .color = [3]u16{ 200, 40, 40 }, .effect = effect, .offset = [2]i32{ 3, 0 } },
            .points = [_][3]f32{ .{ 0, 20, 1 }, .{ w, 20, 1 } },
        });
        errdefer std.debug.print("{s}: {d}\n", .{ effect, steps(&(row(&s, 20) catch unreachable)) catch 0 });
        try t.expect(try steps(&try row(&s, 20)) > 800);
    }
}

test "files keep 16 bits" {
    var s = try ramp(16, 300);
    defer s.deinit();
    const id = cur(&s).active;
    try run(&s, "mask.add", .{ .id = id });
    try run(&s, "paint.gradient", .{ .brush = .{ .layer = id, .target = .mask, .color = [3]u16{ 0, 0, 0 } }, .end = [3]u16{ 255, 255, 255 }, .from = [2]f32{ 0, 0 }, .to = [2]f32{ 0, 300 } });
    for ([_]format.Encoding{ .compressed, .raw }) |e| {
        const file = try format.save(gpa, cur(&s), e);
        defer gpa.free(file);
        var d = try format.load(gpa, file);
        defer d.deinit(gpa);
        try t.expect(d.deep);
        const n = try d.node(id);
        const m = try cur(&s).node(id);
        try t.expect(n.pixels.eql(&m.pixels, d.canvas()));
        try t.expect(n.mask.?.eql(&m.mask.?, d.canvas()));
        // Damage never does more than to fail.
        var random = std.Random.DefaultPrng.init(7);
        for (0..60) |_| {
            const i = random.random().uintLessThan(usize, 400);
            const was = file[i];
            defer file[i] = was;
            file[i] = random.random().int(u8);
            var bad = format.load(gpa, file) catch continue;
            bad.deinit(gpa);
        }
    }
    // Less than what a file claims to have.
    try run(&s, "document.set_depth", .{ .bits = 8 });
    const file = try format.save(gpa, cur(&s), .raw);
    defer gpa.free(file);
    var d = try format.load(gpa, file);
    defer d.deinit(gpa);
    try t.expect(!d.deep and !d.nodes.items[1].pixels.deep);
}

test "undo brings back the bits" {
    var s = try ramp(16, 8);
    defer s.deinit();
    const a = try row(&s, 4);
    try run(&s, "document.set_depth", .{ .bits = 8 });
    try t.expect(try steps(&try row(&s, 4)) <= 256);
    try t.expectError(error.InvalidParams, commands.run(&s, "{\"name\":\"document.set_depth\",\"params\":{\"bits\":12}}"));
    try run(&s, "history.undo", .{});
    try t.expectEqual(a, try row(&s, 4));
}
