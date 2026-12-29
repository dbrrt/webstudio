//! Exit tests for FigFool waves 116-130: a file keeps everything that was drawn.
const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const Document = @import("session.zig").Document;
const commands = @import("commands.zig");

fn start(cmds: []const []const u8) !Document {
    var d = Document.init(gpa);
    errdefer d.deinit();
    try commands.run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Wave\"}}");
    for (cmds) |json| try commands.run(&d, json);
    return d;
}

fn reopen(d: *Document) !Document {
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    errdefer e.deinit();
    try e.openBytes(saved);
    return e;
}

const frame = "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"x\":0,\"y\":0,\"w\":200,\"h\":100}}";
const card = "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Card\",\"w\":40,\"h\":20}}";
const text = "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hello\"}}";

test "116 a file keeps auto layout gap padding sizing and pins" {
    var d = try start(&.{
        frame,
        "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"column\",\"gap\":11,\"pad\":7}}",
        "{\"name\":\"layout.size\",\"params\":{\"id\":1,\"mode\":\"hug\"}}",
        "{\"name\":\"layout.constrain\",\"params\":{\"id\":1,\"pin\":\"right\"}}",
        "{\"name\":\"layout.gridshow\",\"params\":{\"id\":1,\"on\":true}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    const l = e.layers.items[0];
    try t.expect(l.auto == .column);
    try t.expectEqual(@as(f32, 11), l.gap);
    try t.expectEqual(@as(f32, 7), l.pad);
    try t.expect(l.size_mode == .hug);
    try t.expectEqualStrings("right", l.pin[0..l.pin_len]);
    try t.expect(l.grid_on);
}

test "117 a file keeps opacity blend stroke and effects" {
    var d = try start(&.{
        card,
        "{\"name\":\"layer.blend\",\"params\":{\"id\":1,\"mode\":\"multiply\",\"opacity\":0.35}}",
        "{\"name\":\"layer.stroke\",\"params\":{\"id\":1,\"w\":3}}",
        "{\"name\":\"paint.shadow\",\"params\":{\"id\":1,\"inner\":true}}",
        "{\"name\":\"paint.blur\",\"params\":{\"id\":1,\"amount\":4}}",
        "{\"name\":\"paint.noise\",\"params\":{\"id\":1,\"amount\":0.3}}",
        "{\"name\":\"paint.glass\",\"params\":{\"id\":1,\"amount\":0.2}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    const l = e.layers.items[0];
    try t.expectEqual(@as(f32, 0.35), l.opacity);
    try t.expectEqualStrings("multiply", l.blend[0..l.blend_len]);
    try t.expectEqual(@as(f32, 3), l.stroke);
    try t.expect(l.shadow and l.inner_shadow);
    try t.expectEqual(@as(f32, 4), l.blur);
    try t.expectEqual(@as(f32, 0.3), l.noise);
    try t.expectEqual(@as(f32, 0.2), l.glass);
}

test "118 a file keeps both ends of a gradient" {
    var d = try start(&.{
        card,
        "{\"name\":\"paint.gradient\",\"params\":{\"id\":1,\"r\":1,\"g\":2,\"b\":3,\"r2\":4,\"g2\":5,\"b2\":6}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    const l = e.layers.items[0];
    try t.expect(l.gradient);
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, l.fill);
    try t.expectEqual([4]u8{ 4, 5, 6, 255 }, l.fill2);
}

test "119 a file keeps text and how it is set" {
    var d = try start(&.{
        text,
        "{\"name\":\"layer.text\",\"params\":{\"id\":1,\"text\":\"Gr\\u00fc\\u00dfe \\\"now\\\"\\nline\"}}",
        "{\"name\":\"text.mixed\",\"params\":{\"id\":1,\"weight\":700}}",
        "{\"name\":\"text.list\",\"params\":{\"id\":1,\"kind\":\"number\"}}",
        "{\"name\":\"text.opentype\",\"params\":{\"id\":1,\"liga\":true}}",
        "{\"name\":\"text.rtl\",\"params\":{\"id\":1,\"on\":true}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    const l = e.layers.items[0];
    try t.expectEqualStrings("Gr\u{fc}\u{df}e \"now\"\nline", l.text);
    try t.expectEqual(@as(u32, 700), l.weight);
    try t.expectEqualStrings("number", l.listName());
    try t.expect(l.liga and l.rtl);
}

test "120 every kind of layer reopens as the same kind" {
    var d = try start(&.{
        frame,                                                 card,                                                    text,
        "{\"name\":\"layer.add.ellipse\"}",                    "{\"name\":\"layer.add.sticky\"}",                       "{\"name\":\"layer.section\",\"params\":{}}",
        "{\"name\":\"layer.group\",\"params\":{\"ids\":[2]}}", "{\"name\":\"layer.slice\"}",                            "{\"name\":\"boolean.union\",\"params\":{\"ids\":[4]}}",
        "{\"name\":\"vector.pen\",\"params\":{}}",             "{\"name\":\"component.create\",\"params\":{\"id\":1}}", "{\"name\":\"component.instance\",\"params\":{\"id\":1}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    try t.expectEqual(d.layers.items.len, e.layers.items.len);
    for (d.layers.items, e.layers.items) |a, b| try t.expectEqual(a.kind, b.kind);
}

test "121 a path keeps its points and a layer stays hidden or locked" {
    var d = try start(&.{
        "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,10.5,0,10,-4],\"close\":true}}",
        "{\"name\":\"vector.line\",\"params\":{\"arrow\":true}}",
    });
    defer d.deinit();
    d.layers.items[0].hidden = true;
    d.layers.items[1].locked = true;
    var e = try reopen(&d);
    defer e.deinit();
    const l = e.layers.items[0];
    try t.expectEqual(@as(u8, 3), l.point_count);
    try t.expectEqual(@as(f32, 10.5), l.pts[2]);
    try t.expectEqual(@as(f32, -4), l.pts[5]);
    try t.expect(l.closed and l.hidden);
    try t.expect(e.layers.items[1].arrow and e.layers.items[1].locked);
}

test "122 an instance keeps its main and its own fill" {
    var d = try start(&.{
        card,
        "{\"name\":\"component.create\",\"params\":{\"id\":1}}",
        "{\"name\":\"component.prop\",\"params\":{\"id\":1,\"value\":\"Go\"}}",
        "{\"name\":\"component.hide\",\"params\":{\"id\":1}}",
        "{\"name\":\"component.instance\",\"params\":{\"id\":1}}",
        "{\"name\":\"layer.fill\",\"params\":{\"id\":2,\"r\":1,\"g\":2,\"b\":3}}",
        "{\"name\":\"component.fillslot\",\"params\":{\"id\":1,\"instance\":2}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    try t.expectEqualStrings("Go", e.layers.items[0].propName());
    try t.expect(e.layers.items[0].hidden_lib);
    try t.expectEqual(@as(u32, 2), e.layers.items[0].slot);
    try t.expectEqual(@as(u32, 1), e.layers.items[1].main);
    try commands.run(&e, "{\"name\":\"component.sync\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(u8, 1), e.layers.items[1].fill[0]);
}

test "123 a file keeps prototype links and the starting screen" {
    var d = try start(&.{
        frame,
        frame,
        "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2,\"trigger\":\"hover\",\"action\":\"overlay\",\"transition\":\"slide\",\"when\":\"open\"}}",
        "{\"name\":\"prototype.start\",\"params\":{\"id\":2}}",
        "{\"name\":\"prototype.device\",\"params\":{\"name\":\"phone\"}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    try t.expectEqual(@as(usize, 1), e.links.items.len);
    const link = e.links.items[0];
    try t.expectEqual(@as(u32, 1), link.from);
    try t.expectEqual(@as(u32, 2), link.to);
    try t.expectEqualStrings("hover", link.triggerName());
    try t.expectEqualStrings("overlay", link.actionName());
    try t.expectEqualStrings("slide", link.transName());
    try t.expectEqualStrings("open", link.when[0..link.when_len]);
    try t.expectEqual(@as(u32, 2), e.start_frame);
    try t.expectEqualStrings("phone", e.deviceName());
}

test "124 a file keeps variables modes and styles" {
    var d = try start(&.{
        card,
        "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"value\":\"#112233\"}}",
        "{\"name\":\"variable.modevalue\",\"params\":{\"value\":\"#abcdef\"}}",
        "{\"name\":\"variable.mode\",\"params\":{\"name\":\"Dark\"}}",
        "{\"name\":\"style.color\",\"params\":{\"name\":\"Accent\",\"r\":9,\"g\":8,\"b\":7}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    try t.expectEqualStrings("accent=#112233", e.variable);
    try t.expectEqualStrings("color", e.varKind());
    try t.expectEqualStrings("Dark", e.modeName());
    try commands.run(&e, "{\"name\":\"frame.mode\",\"params\":{\"id\":1,\"mode\":\"Dark\"}}");
    try t.expectEqual(@as(u8, 0xab), e.layers.items[0].fill[0]);
    try commands.run(&e, "{\"name\":\"style.apply\",\"params\":{\"id\":1,\"name\":\"Accent\"}}");
    try t.expectEqual(@as(u8, 9), e.layers.items[0].fill[0]);
}

test "125 a file keeps guides slices and notes" {
    var d = try start(&.{
        "{\"name\":\"guide.add\",\"params\":{\"axis\":\"y\",\"at\":40.5}}",
        "{\"name\":\"slice.add\",\"params\":{\"x\":4,\"y\":6,\"w\":20,\"h\":10}}",
        "{\"name\":\"snap.set\",\"params\":{\"on\":true}}",
    });
    defer d.deinit();
    try d.notes.append(gpa, .{ .text = try gpa.dupe(u8, "Check"), .x = 1, .y = 2 });
    var e = try reopen(&d);
    defer e.deinit();
    try t.expectEqual(d.guides.items[0], e.guides.items[0]);
    try t.expectEqual(d.slices.items[0], e.slices.items[0]);
    try t.expectEqualStrings("Check", e.notes.items[0].text);
    try t.expectEqual(@as(f32, 2), e.notes.items[0].y);
    try t.expect(e.snap);
}

test "126 nesting survives a deletion and a deleted frame takes its layers along" {
    var d = try start(&.{
        card,
        frame,
        "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"In\",\"parent\":2}}",
        "{\"name\":\"layer.remove\",\"params\":{\"id\":1}}",
    });
    defer d.deinit();
    var e = try reopen(&d);
    defer e.deinit();
    try t.expectEqual(@as(u32, 2), e.layers.items[0].id);
    try t.expectEqual(@as(u32, 2), e.layers.items[1].parent);
    try commands.run(&e, card);
    try t.expectEqual(@as(u32, 4), e.layers.items[2].id);
    try commands.run(&e, "{\"name\":\"prototype.link\",\"params\":{\"from\":3,\"to\":4}}");
    try commands.run(&e, "{\"name\":\"layer.remove\",\"params\":{\"id\":2}}");
    try t.expectEqual(@as(usize, 1), e.layers.items.len);
    try t.expectEqual(@as(usize, 0), e.links.items.len);
    try commands.run(&e, "{\"name\":\"edit.undo\"}");
    try t.expectEqual(@as(usize, 3), e.layers.items.len);
    try t.expectEqual(@as(usize, 1), e.links.items.len);
}

test "127 a file from the first version opens with its nesting" {
    var d = Document.init(gpa);
    defer d.deinit();
    try d.openBytes("FIGFOOL1\n{\"name\":\"Old\",\"board\":false,\"layers\":[" ++
        "{\"id\":4,\"name\":\"Phone\",\"kind\":\"frame\",\"x\":0,\"y\":0,\"w\":200,\"h\":100,\"text\":\"\",\"parent\":0,\"fill\":[1,2,3]}," ++
        "{\"id\":7,\"name\":\"Card\",\"kind\":\"rectangle\",\"x\":1.5,\"y\":2,\"w\":3,\"h\":4,\"text\":\"\",\"parent\":4,\"fill\":[4,5,6]}," ++
        "{\"id\":9,\"name\":\"Lost\",\"kind\":\"rectangle\",\"x\":0,\"y\":0,\"w\":3,\"h\":4,\"text\":\"\",\"parent\":5,\"fill\":[4,5,6]}]}");
    try t.expectEqual(@as(u32, 4), d.layers.items[1].parent);
    try t.expectEqual([4]u8{ 4, 5, 6, 255 }, d.layers.items[1].fill);
    try t.expectEqual(@as(u32, 0), d.layers.items[2].parent);
}

test "128 a damaged file is refused and the open file stays" {
    var d = try start(&.{card});
    defer d.deinit();
    const bad = [_][]const u8{
        "FIGFOOL9\n{\"name\":\"A\"}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[",
        "FIGFOOL2\n{\"name\":1}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":4}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[4]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"name\":\"No id\"}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":-1}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":4294967295}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1},{\"id\":1}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1,\"kind\":\"ghost\"}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1,\"parent\":-3}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1,\"x\":1e999}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1,\"fill\":[300,0,0]}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1,\"point_count\":200}]}",
        "FIGFOOL2\n{\"name\":\"A\",\"layers\":[{\"id\":1,\"pin\":\"far too long for this\"}]}",
    };
    for (bad) |bytes| {
        try t.expectError(error.BadFile, d.openBytes(bytes));
        try t.expectEqualStrings("Wave", d.name);
        try t.expectEqual(@as(usize, 1), d.layers.items.len);
    }
    // Two layers inside each other would never be drawn, so they move to the page.
    try d.openBytes("FIGFOOL2\n{\"name\":\"Loop\",\"layers\":[{\"id\":1,\"parent\":2},{\"id\":2,\"parent\":1}]}");
    try t.expect(d.layers.items[0].parent == 0 or d.layers.items[1].parent == 0);
}

test "129 undo keeps variables and a refused command changes nothing" {
    var d = try start(&.{
        frame,
        "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"In\",\"parent\":1}}",
        "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"value\":\"#112233\"}}",
        "{\"name\":\"layer.move\",\"params\":{\"id\":2,\"x\":5,\"y\":5}}",
        "{\"name\":\"edit.undo\"}",
    });
    defer d.deinit();
    try t.expectEqualStrings("accent=#112233", d.variable);
    try t.expectError(error.NoSuchLayer, commands.run(&d, "{\"name\":\"layer.move\",\"params\":{\"id\":99,\"x\":5,\"y\":5}}"));
    try t.expectError(error.InvalidParams, commands.run(&d, "{\"name\":\"layer.move\",\"params\":{\"id\":2,\"x\":1e30,\"y\":5}}"));
    try t.expectError(error.InvalidParams, commands.run(&d, "{\"name\":\"layer.parent\",\"params\":{\"id\":1,\"parent\":2}}"));
    try commands.run(&d, "{\"name\":\"edit.redo\"}");
    try t.expectEqual(@as(f32, 5), d.layers.items[1].x);
    try commands.run(&d, "{\"name\":\"edit.undo\"}");
    try commands.run(&d, "{\"name\":\"edit.undo\"}");
    try t.expectEqualStrings("", d.variable);
}

test "130 files gate a reopened file saves the same bytes and a new file starts clean" {
    var d = try start(&.{
        frame,
        card,
        text,
        "{\"name\":\"layer.parent\",\"params\":{\"id\":2,\"parent\":1}}",
        "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"row\",\"gap\":3.25}}",
        "{\"name\":\"paint.shadow\",\"params\":{\"id\":2}}",
        "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"value\":\"#112233\"}}",
        "{\"name\":\"style.color\",\"params\":{\"name\":\"Accent\",\"r\":9,\"g\":8,\"b\":7}}",
        "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":3}}",
    });
    defer d.deinit();
    const first = try d.save(gpa);
    defer gpa.free(first);
    try d.openBytes(first);
    const second = try d.save(gpa);
    defer gpa.free(second);
    try t.expectEqualStrings(first, second);

    try commands.run(&d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Wave\"}}");
    const clean = try d.save(gpa);
    defer gpa.free(clean);
    var fresh = try start(&.{});
    defer fresh.deinit();
    const expected = try fresh.save(gpa);
    defer gpa.free(expected);
    try t.expectEqualStrings(expected, clean);
}
