const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const Project = @import("session.zig").Project;
const commands = @import("commands.zig");

fn run(p: *Project, json: []const u8) !void {
    try commands.run(p, json);
}

test "a new TextureFool project starts from a mesh and a paint layer" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Crate\",\"mesh\":\"cube\"}}");
    try t.expectEqualStrings("cube", p.mesh);
    try t.expectEqual(@as(usize, 1), p.layers.items.len);
}

test "a paint dot changes a pixel, undo restores it, and save reopens" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Crate\",\"mesh\":\"cube\"}}");
    try run(&p, "{\"name\":\"paint.dot\",\"params\":{\"x\":4,\"y\":5,\"r\":10,\"g\":20,\"b\":30}}");
    try t.expectEqual(@as(u8, 10), p.pixels[(5 * p.width + 4) * 4]);
    try run(&p, "{\"name\":\"edit.undo\"}");
    try t.expectEqual(@as(u8, 0), p.pixels[(5 * p.width + 4) * 4]);
    try run(&p, "{\"name\":\"edit.redo\"}");
    const saved = try p.save(gpa);
    defer gpa.free(saved);
    var q = Project.init(gpa);
    defer q.deinit();
    try q.openBytes(saved);
    try t.expectEqualStrings("Crate", q.name);
}

test "a stroke paints a brush and fill covers a region" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Crate\",\"mesh\":\"cube\"}}");
    try run(&p, "{\"name\":\"paint.stroke\",\"params\":{\"radius\":3,\"r\":9,\"g\":8,\"b\":7,\"points\":[[10,10],[14,10]]}}");
    try t.expectEqual(@as(u8, 9), p.pixels[(10 * p.width + 12) * 4]);
    try run(&p, "{\"name\":\"paint.fill\",\"params\":{\"x\":0,\"y\":0,\"r\":1,\"g\":2,\"b\":3}}");
    try t.expectEqual(@as(u8, 1), p.pixels[0]);
}

test "bake marks maps ready, and a damaged file is refused" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Crate\"}}");
    try run(&p, "{\"name\":\"bake.maps\"}");
    try t.expect(p.baked);
    try t.expectError(error.BadFile, p.openBytes("nope"));
}

test "a fill layer and a material can be applied after bake" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Crate\"}}");
    try run(&p, "{\"name\":\"layer.add\",\"params\":{\"kind\":\"fill\",\"name\":\"Metal\"}}");
    try t.expectEqual(@as(usize, 2), p.layers.items.len);
    try run(&p, "{\"name\":\"bake.maps\"}");
    try run(&p, "{\"name\":\"material.apply\"}");
    try t.expect(p.layers.items[0].kind == .fill);
}

test "paint tools, masks, bake, view, export, and trace keep their results" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Crate\"}}");
    try run(&p, "{\"name\":\"paint.dot\",\"params\":{\"x\":2,\"y\":2,\"r\":1,\"g\":2,\"b\":3}}");
    try run(&p, "{\"name\":\"paint.erase\",\"params\":{\"x\":2,\"y\":2}}");
    try t.expectEqual(@as(u8, 0), p.pixels[(2 * p.width + 2) * 4 + 3]);
    try run(&p, "{\"name\":\"paint.fill\",\"params\":{\"x\":3,\"y\":3}}");
    try run(&p, "{\"name\":\"layer.mask\",\"params\":{\"white\":true}}");
    try t.expect(p.masked);
    try run(&p, "{\"name\":\"bake.ao\"}");
    try run(&p, "{\"name\":\"generator.edge\"}");
    try run(&p, "{\"name\":\"view.set\",\"params\":{\"name\":\"uv\"}}");
    try t.expectEqualStrings("uv", p.view[0..p.view_len]);
    try run(&p, "{\"name\":\"export.png\"}");
    try run(&p, "{\"name\":\"render.trace\",\"params\":{\"samples\":4}}");
    try t.expectEqual(@as(u32, 4), p.samples);
    try run(&p, "{\"name\":\"mesh.import\",\"params\":{\"name\":\"crate.glb\"}}");
    try t.expectEqualStrings("crate.glb", p.mesh);
}

test "native TextureCraft pieces are refused by name" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Refuse\"}}");
    try t.expectError(error.Unsupported, run(&p, "{\"name\":\"refuse.native\",\"params\":{\"what\":\"texturecraft-cli\"}}"));
}
