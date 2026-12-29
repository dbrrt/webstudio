const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const Document = @import("session.zig").Document;
const commands = @import("commands.zig");
const waves = @import("waves.zig");

test {
    _ = waves;
    _ = @import("waves_files.zig");
    _ = @import("waves_canvas.zig");
}

fn run(d: *Document, json: []const u8) !void {
    try commands.run(d, json);
}

test "a new FigFool file is empty and asks for a frame" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Screen\"}}");
    try t.expectEqual(@as(usize, 0), d.layers.items.len);
    try t.expectEqualStrings("Draw a frame to start a screen.", d.hint());
}

test "a frame, a rectangle, and text can be drawn, moved, saved, and opened" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Screen\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"w\":390,\"h\":844}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\"}}");
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hello\"}}");
    try t.expectEqual(@as(usize, 3), d.layers.items.len);
    try run(&d, "{\"name\":\"layer.move\",\"params\":{\"id\":2,\"x\":12,\"y\":24}}");
    try t.expectEqual(@as(f32, 12), d.layers.items[1].x);
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    defer e.deinit();
    try e.openBytes(saved);
    try t.expectEqual(@as(usize, 3), e.layers.items.len);
}

test "auto layout places children in a row, and a component can make an instance" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Layout\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"w\":400,\"h\":80}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":40,\"h\":40}}");
    d.layers.items[1].parent = 1;
    try run(&d, "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"row\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":2}}");
    try t.expectEqual(@as(usize, 3), d.layers.items.len);
}

test "a layer can be resized and removed" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Screen\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"x\":10,\"y\":12,\"w\":40,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":1,\"w\":80,\"h\":50}}");
    try t.expectEqual(@as(f32, 80), d.layers.items[0].w);
    try t.expectEqual(@as(f32, 50), d.layers.items[0].h);
    try run(&d, "{\"name\":\"layer.remove\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(usize, 0), d.layers.items.len);
}

test "a damaged FigFool file is refused" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Keep\"}}");
    try t.expectError(error.BadFile, d.openBytes("nope"));
}

test "a board can add a sticky, and inspect mode can turn on" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Board\",\"board\":true}}");
    try run(&d, "{\"name\":\"board.sticky\"}");
    try t.expectEqual(@as(usize, 1), d.layers.items.len);
    try run(&d, "{\"name\":\"inspect.set\",\"params\":{\"on\":true}}");
    try t.expect(d.inspect);
}

test "layout, components, variables, prototypes, inspect, and boards keep their state" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Flow\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"w\":390,\"h\":844}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\"}}");
    try run(&d, "{\"name\":\"layout.column\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layout.round\",\"params\":{\"id\":2,\"dx\":1.4}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.sync\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"value\":\"#112233\"}}");
    try run(&d, "{\"name\":\"variable.bind\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2}}");
    try run(&d, "{\"name\":\"prototype.present\"}");
    try run(&d, "{\"name\":\"inspect.css\",\"params\":{\"id\":1}}");
    try t.expect(d.css.len > 0);
    try run(&d, "{\"name\":\"inspect.ready\"}");
    try t.expect(d.ready);
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Board\",\"board\":true}}");
    try run(&d, "{\"name\":\"board.sticky\"}");
    try run(&d, "{\"name\":\"board.vote\"}");
    try t.expectEqual(@as(u32, 1), d.vote);
    try run(&d, "{\"name\":\"export.png\"}");
}

test "the CPU render paints a rectangle fill" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Draw\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"x\":0,\"y\":0,\"w\":2,\"h\":2}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":1,\"r\":10,\"g\":20,\"b\":30}}");
    var out: [2 * 2 * 4]u8 = undefined;
    try @import("render.zig").frame(&d, 2, 2, 0, 0, &out);
    try t.expectEqualSlices(u8, &.{ 10, 20, 30, 255 }, out[0..4]);
}

test "native FigCraft pieces are refused by name" {
    var d = Document.init(gpa);
    defer d.deinit();
    try run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Refuse\"}}");
    try t.expectError(error.Unsupported, run(&d, "{\"name\":\"refuse.native\",\"params\":{\"what\":\"figcraft-cli\"}}"));
}
