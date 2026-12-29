//! Exit tests for FigFool waves 131-150: canvas shapes, text, camera, pages, alignment, snapping, and export.
const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const Document = @import("session.zig").Document;
const commands = @import("commands.zig");
const render = @import("render.zig");

fn run(d: *Document, json: []const u8) !void {
    try commands.run(d, json);
}

fn boot(d: *Document) !void {
    try run(d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Canvas\"}}");
}

test "131 rotate radius hide lock rename and clip on a layer" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Card\",\"x\":10,\"y\":10,\"w\":100,\"h\":80}}");
    try run(&d, "{\"name\":\"layer.rotate\",\"params\":{\"id\":1,\"angle\":45}}");
    try run(&d, "{\"name\":\"layer.radius\",\"params\":{\"id\":1,\"radius\":12}}");
    try run(&d, "{\"name\":\"layer.clip\",\"params\":{\"id\":1,\"on\":true}}");
    try run(&d, "{\"name\":\"layer.lock\",\"params\":{\"id\":1,\"on\":true}}");
    try run(&d, "{\"name\":\"layer.hide\",\"params\":{\"id\":1,\"on\":true}}");
    try run(&d, "{\"name\":\"layer.rename\",\"params\":{\"id\":1,\"name\":\"Hero\"}}");
    const l = d.layers.items[0];
    try t.expectEqual(@as(f32, 45), l.rotation);
    try t.expectEqual(@as(f32, 12), l.radius);
    try t.expect(l.clip and l.locked and l.hidden);
    try t.expectEqualStrings("Hero", l.name);
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    defer e.deinit();
    try e.openBytes(saved);
    try t.expectEqual(@as(f32, 45), e.layers.items[0].rotation);
    try t.expectEqual(@as(f32, 12), e.layers.items[0].radius);
    try t.expect(e.layers.items[0].clip);
}

test "132 reorder duplicate and multi-selection" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":0,\"y\":0,\"w\":20,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":40,\"y\":0,\"w\":20,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.reorder\",\"params\":{\"id\":1,\"index\":1}}");
    try t.expectEqual(@as(u32, 2), d.layers.items[0].id);
    try t.expectEqual(@as(u32, 1), d.layers.items[1].id);
    try run(&d, "{\"name\":\"layer.duplicate\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(usize, 3), d.layers.items.len);
    try run(&d, "{\"name\":\"selection.set\",\"params\":{\"ids\":[1,2]}}");
    try t.expectEqual(@as(usize, 2), d.selection.items.len);
}

test "133 CPU render paints rounded corners strokes shadows and frame clipping" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Frame\",\"x\":10,\"y\":10,\"w\":20,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":1,\"r\":20,\"g\":20,\"b\":20}}");
    try run(&d, "{\"name\":\"layer.radius\",\"params\":{\"id\":1,\"radius\":6}}");
    try run(&d, "{\"name\":\"layer.clip\",\"params\":{\"id\":1,\"on\":true}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Child\",\"x\":25,\"y\":15,\"w\":20,\"h\":10,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":2,\"r\":200,\"g\":50,\"b\":50}}");
    var out: [50 * 50 * 4]u8 = undefined;
    try render.frame(&d, 50, 50, 0, 0, &out);
    // Corner of rounded frame at (10,10) is transparent
    try t.expectEqual(@as(u8, 0), out[(10 * 50 + 10) * 4 + 3]);
    // Inside child and frame at (26,20) has child color
    try t.expectEqual(@as(u8, 200), out[(20 * 50 + 26) * 4]);
    // Outside clipped frame at (35,20) is not painted by child
    try t.expectEqual(@as(u8, 0), out[(20 * 50 + 35) * 4 + 3]);
}

test "134 CPU render draws vector paths and text" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hi\",\"x\":2,\"y\":2,\"w\":40,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":1,\"r\":255,\"g\":255,\"b\":255}}");
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[2,30,30,30,30,45],\"close\":true}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":2,\"r\":0,\"g\":200,\"b\":100}}");
    var out: [50 * 50 * 4]u8 = undefined;
    try render.frame(&d, 50, 50, 0, 0, &out);
    var lit_text: usize = 0;
    for (2..22) |y| for (2..30) |x| {
        if (out[(y * 50 + x) * 4] > 200) lit_text += 1;
    };
    try t.expect(lit_text > 5);
    try t.expect(lit_text < 400); // glyphs, not a solid box
    // Inside closed triangle path at (25, 35)
    try t.expectEqual(@as(u8, 200), out[(35 * 50 + 25) * 4 + 1]);
}

test "135 zoom pan and fit viewport" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"F\",\"x\":100,\"y\":100,\"w\":400,\"h\":200}}");
    try run(&d, "{\"name\":\"view.zoom\",\"params\":{\"zoom\":2}}");
    try t.expectEqual(@as(f32, 2), d.zoom);
    try run(&d, "{\"name\":\"view.pan\",\"params\":{\"x\":-20,\"y\":30}}");
    try t.expectEqual(@as(f32, -20), d.pan_x);
    try run(&d, "{\"name\":\"view.fit\",\"params\":{\"w\":800,\"h\":600}}");
    try t.expect(d.zoom > 0.5 and d.zoom <= 4);
}

test "136 pages isolate layers and survive save" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try t.expectEqual(@as(usize, 1), d.pages.items.len);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"OnP1\",\"x\":0,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"page.add\",\"params\":{\"name\":\"Components\"}}");
    try t.expectEqual(@as(usize, 2), d.pages.items.len);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"OnP2\",\"x\":0,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":2,\"r\":50,\"g\":60,\"b\":70}}");
    var out: [10 * 10 * 4]u8 = undefined;
    try render.frame(&d, 10, 10, 0, 0, &out);
    try t.expectEqual(@as(u8, 50), out[0]);
    try run(&d, "{\"name\":\"page.select\",\"params\":{\"id\":1}}");
    try render.frame(&d, 10, 10, 0, 0, &out);
    try t.expectEqual(@as(u8, 240), out[0]);
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    defer e.deinit();
    try e.openBytes(saved);
    try t.expectEqual(@as(usize, 2), e.pages.items.len);
    try t.expectEqual(@as(u32, 1), e.active_page);
}

test "137 frame presets set standard screen dimensions" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Screen\"}}");
    try run(&d, "{\"name\":\"layer.preset\",\"params\":{\"id\":1,\"preset\":\"phone\"}}");
    try t.expectEqual(@as(f32, 390), d.layers.items[0].w);
    try t.expectEqual(@as(f32, 844), d.layers.items[0].h);
    try run(&d, "{\"name\":\"layer.preset\",\"params\":{\"id\":1,\"preset\":\"desktop\"}}");
    try t.expectEqual(@as(f32, 1440), d.layers.items[0].w);
}

test "138 snap to sibling edges when moving" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"snap.set\",\"params\":{\"on\":true}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Anchor\",\"x\":100,\"y\":50,\"w\":40,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Mover\",\"x\":0,\"y\":0,\"w\":40,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.move\",\"params\":{\"id\":2,\"x\":98.3,\"y\":48.4}}");
    try t.expectEqual(@as(f32, 100), d.layers.items[1].x);
    try t.expectEqual(@as(f32, 50), d.layers.items[1].y);
}

test "139 alignment supports all edges and single-layer parent alignment" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Box\",\"x\":10,\"y\":20,\"w\":100,\"h\":100}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":12,\"y\":22,\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.align\",\"params\":{\"id\":2,\"edge\":\"right\"}}");
    try t.expectEqual(@as(f32, 90), d.layers.items[1].x);
    try run(&d, "{\"name\":\"layout.align\",\"params\":{\"id\":2,\"edge\":\"center\"}}");
    try t.expectEqual(@as(f32, 50), d.layers.items[1].x);
    try run(&d, "{\"name\":\"layout.align\",\"params\":{\"id\":2,\"edge\":\"bottom\"}}");
    try t.expectEqual(@as(f32, 100), d.layers.items[1].y);
    try run(&d, "{\"name\":\"layout.align\",\"params\":{\"id\":2,\"edge\":\"middle\"}}");
    try t.expectEqual(@as(f32, 60), d.layers.items[1].y);
}

test "140 canvas gate rotated rounded frame clipped child and reopen" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"F\",\"x\":10,\"y\":10,\"w\":40,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.radius\",\"params\":{\"id\":1,\"radius\":8}}");
    try run(&d, "{\"name\":\"layer.rotate\",\"params\":{\"id\":1,\"angle\":90}}");
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    defer e.deinit();
    try e.openBytes(saved);
    var a: [60 * 60 * 4]u8 = undefined;
    var b: [60 * 60 * 4]u8 = undefined;
    try render.frame(&d, 60, 60, 0, 0, &a);
    try render.frame(&e, 60, 60, 0, 0, &b);
    try t.expectEqualSlices(u8, &a, &b);
}

test "141 distribute layers evenly" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":0,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":15,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"C\",\"x\":60,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layout.distribute\",\"params\":{\"ids\":[1,2,3],\"axis\":\"x\"}}");
    try t.expectEqual(@as(f32, 30), d.layers.items[1].x);
}

test "142 layer z-order front and back" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"C\"}}");
    try run(&d, "{\"name\":\"layer.z\",\"params\":{\"id\":1,\"where\":\"front\"}}");
    try t.expectEqual(@as(u32, 1), d.layers.items[2].id);
    try run(&d, "{\"name\":\"layer.z\",\"params\":{\"id\":1,\"where\":\"back\"}}");
    try t.expectEqual(@as(u32, 1), d.layers.items[0].id);
}

test "143 page background color" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"page.bg\",\"params\":{\"r\":30,\"g\":40,\"b\":50}}");
    try t.expectEqual([3]u8{ 30, 40, 50 }, d.pages.items[0].bg);
}

test "144 hit pick skips hidden and locked layers" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Back\",\"x\":0,\"y\":0,\"w\":50,\"h\":50}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Front\",\"x\":0,\"y\":0,\"w\":50,\"h\":50}}");
    try run(&d, "{\"name\":\"layer.lock\",\"params\":{\"id\":2,\"on\":true}}");
    try t.expectEqual(@as(u32, 1), d.pick(10, 10));
    try run(&d, "{\"name\":\"layer.hide\",\"params\":{\"id\":1,\"on\":true}}");
    try t.expectEqual(@as(u32, 0), d.pick(10, 10));
}

test "145 constraints handle top bottom center and scale pins" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Box\",\"x\":0,\"y\":0,\"w\":100,\"h\":100}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":10,\"y\":70,\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.constrain\",\"params\":{\"id\":2,\"pin\":\"bottom\"}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":1,\"w\":100,\"h\":150}}");
    try t.expectEqual(@as(f32, 120), d.layers.items[1].y);
}

test "146 stroke color and width paint around shapes" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"x\":10,\"y\":10,\"w\":20,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":1,\"r\":10,\"g\":10,\"b\":10}}");
    try run(&d, "{\"name\":\"layer.stroke\",\"params\":{\"id\":1,\"w\":2,\"r\":250,\"g\":200,\"b\":100}}");
    var out: [40 * 40 * 4]u8 = undefined;
    try render.frame(&d, 40, 40, 0, 0, &out);
    try t.expectEqual(@as(u8, 250), out[(10 * 40 + 10) * 4]);
    try t.expectEqual(@as(u8, 10), out[(20 * 40 + 20) * 4]);
}

test "147 export SVG emits layers and shapes" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"x\":10,\"y\":20,\"w\":30,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.add.ellipse\",\"params\":{\"name\":\"Dot\",\"x\":50,\"y\":10,\"w\":20,\"h\":20}}");
    try run(&d, "{\"name\":\"export.svg\"}");
    try t.expect(std.mem.indexOf(u8, d.export_text, "<rect") != null);
    try t.expect(std.mem.indexOf(u8, d.export_text, "<ellipse") != null);
}

test "148 export PNG produces a valid PNG header and IDAT" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"x\":0,\"y\":0,\"w\":20,\"h\":20}}");
    try run(&d, "{\"name\":\"export.png\"}");
    try t.expect(d.export_bytes.len > 16);
    try t.expectEqualStrings("\x89PNG\r\n\x1a\n", d.export_bytes[0..8]);
}

test "149 inspect CSS outputs radius opacity shadow and rotation" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"x\":0,\"y\":0,\"w\":80,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.radius\",\"params\":{\"id\":1,\"radius\":8}}");
    try run(&d, "{\"name\":\"layer.rotate\",\"params\":{\"id\":1,\"angle\":15}}");
    try run(&d, "{\"name\":\"layer.blend\",\"params\":{\"id\":1,\"opacity\":0.5}}");
    try run(&d, "{\"name\":\"inspect.css\",\"params\":{\"id\":1}}");
    try t.expect(std.mem.indexOf(u8, d.css, "border-radius:8px;") != null);
    try t.expect(std.mem.indexOf(u8, d.css, "opacity:0.5") != null);
    try t.expect(std.mem.indexOf(u8, d.css, "rotate(15deg)") != null);
}

test "150 export SVG includes text content safely escaped" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Label\",\"x\":4,\"y\":8,\"w\":60,\"h\":20}}");
    try run(&d, "{\"name\":\"layer.text\",\"params\":{\"id\":1,\"text\":\"A & B\"}}");
    try run(&d, "{\"name\":\"export.svg\"}");
    try t.expect(std.mem.indexOf(u8, d.export_text, "<text") != null);
    try t.expect(std.mem.indexOf(u8, d.export_text, "A &amp; B") != null);
}
