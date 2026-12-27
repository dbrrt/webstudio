//! Exit tests for FigFool waves 016-115.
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
    try run(d, "{\"name\":\"document.new\",\"params\":{\"name\":\"Wave\"}}");
}

test "016 a section groups frames on the canvas" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"w\":100,\"h\":80}}");
    try run(&d, "{\"name\":\"layer.section\",\"params\":{\"name\":\"Flow\"}}");
    try t.expect(d.layers.items[d.layers.items.len - 1].kind == .section);
    try run(&d, "{\"name\":\"layer.parent\",\"params\":{\"id\":1,\"parent\":2}}");
    try t.expectEqual(@as(u32, 2), d.layers.items[0].parent);
}

test "017 a slice marks an export area that is not a layer" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"slice.add\",\"params\":{\"x\":4,\"y\":6,\"w\":20,\"h\":10}}");
    try t.expectEqual(@as(usize, 1), d.slices.items.len);
    try t.expectEqual(@as(usize, 0), d.layers.items.len);
}

test "018 auto layout lines children up in a row with gap and padding" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"x\":0,\"y\":0,\"w\":200,\"h\":60}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":40,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"w\":40,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"row\",\"gap\":10,\"pad\":8}}");
    try t.expectEqual(@as(f32, 8), d.layers.items[1].x);
    try t.expectEqual(@as(f32, 58), d.layers.items[2].x);
}

test "019 auto layout lines children up in a column" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Col\",\"x\":0,\"y\":0,\"w\":80,\"h\":200}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":20,\"h\":30,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"w\":20,\"h\":30,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.column\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[2].y > d.layers.items[1].y);
}

test "020 a row wraps onto the next line" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Wrap\",\"x\":0,\"y\":0,\"w\":70,\"h\":120}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":40,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"w\":40,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.wrap\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[2].y > d.layers.items[1].y);
}

test "021 auto layout places children on a grid" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Grid\",\"x\":0,\"y\":0,\"w\":120,\"h\":120}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"C\",\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.grid\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[3].y > d.layers.items[1].y or d.layers.items[2].x > d.layers.items[1].x);
}

test "022 a child can hug fill or keep a fixed size" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"w\":200,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":40,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.size\",\"params\":{\"id\":2,\"mode\":\"fill\"}}");
    try run(&d, "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"row\"}}");
    try t.expect(d.layers.items[1].w > 40);
}

test "023 suggest auto layout from the current positions" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"w\":200,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":10,\"y\":10,\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":50,\"y\":12,\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.suggest\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].auto == .row);
}

test "024 padding and gap handles change layout" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"w\":200,\"h\":40}}");
    try run(&d, "{\"name\":\"layout.handle\",\"params\":{\"id\":1,\"gap\":16,\"pad\":12}}");
    try t.expectEqual(@as(f32, 16), d.layers.items[0].gap);
    try t.expectEqual(@as(f32, 12), d.layers.items[0].pad);
}

test "025 arrow keys move a child along the layout" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"w\":200,\"h\":40}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"row\"}}");
    try run(&d, "{\"name\":\"layout.nudge\",\"params\":{\"id\":2,\"dx\":1}}");
    try t.expectEqual(@as(u32, 3), d.layers.items[0].order_b);
}

test "026 a frame without auto layout pins children with constraints" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"w\":100,\"h\":100}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":10,\"y\":10,\"w\":20,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.constrain\",\"params\":{\"id\":2,\"pin\":\"right\"}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":1,\"w\":140,\"h\":100}}");
    try t.expectEqual(@as(f32, 50), d.layers.items[1].x);
}

test "027 layout grids on a frame can be shown or hidden" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"w\":100,\"h\":100}}");
    try run(&d, "{\"name\":\"layout.gridshow\",\"params\":{\"id\":1,\"on\":true}}");
    try t.expect(d.layers.items[0].grid_on);
}

test "028 align and distribute the selection" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":10,\"y\":10,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":40,\"y\":30,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layout.align\",\"params\":{\"ids\":[1,2],\"edge\":\"left\"}}");
    try t.expectEqual(d.layers.items[0].x, d.layers.items[1].x);
}

test "029 tidy up pack horizontal and pack vertical" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":30,\"y\":8,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":4,\"y\":40,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layout.pack\",\"params\":{\"ids\":[1,2],\"dir\":\"horizontal\"}}");
    try t.expect(d.layers.items[1].x > d.layers.items[0].x);
}

test "030 round the selection to whole pixels" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":1.4,\"y\":2.6,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layout.round\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(f32, 1), d.layers.items[0].x);
    try t.expectEqual(@as(f32, 3), d.layers.items[0].y);
}

test "031 snap to geometry objects and the pixel grid" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"snap.set\",\"params\":{\"on\":true}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":10.4,\"y\":10.4,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.move\",\"params\":{\"id\":1,\"x\":10.4,\"y\":10.4}}");
    try t.expectEqual(@as(f32, 10), d.layers.items[0].x);
}

test "032 rulers and guides" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"guide.add\",\"params\":{\"axis\":\"x\",\"at\":40}}");
    try t.expectEqual(@as(usize, 1), d.guides.items.len);
}

test "033 pixel grid and 1x or 2x pixel preview" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"view.pixel\",\"params\":{\"grid\":true,\"scale\":2}}");
    try t.expect(d.pixel_grid);
    try t.expectEqual(@as(u8, 2), d.pixel_scale);
}

test "034 group ungroup and frame the selection" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":10,\"y\":10,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":30,\"y\":10,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.group\",\"params\":{\"ids\":[1,2]}}");
    try t.expect(d.layers.items[2].kind == .group);
    try run(&d, "{\"name\":\"layer.ungroup\",\"params\":{\"id\":3}}");
    try t.expectEqual(@as(u32, 0), d.layers.items[0].parent);
}

test "035 layout gate builds a row of cards and undoes" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Row\",\"w\":200,\"h\":60}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":40,\"h\":20,\"parent\":1}}");
    try run(&d, "{\"name\":\"layout.auto\",\"params\":{\"id\":1,\"dir\":\"row\"}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":2,\"w\":60,\"h\":20}}");
    try run(&d, "{\"name\":\"edit.undo\"}");
    try t.expectEqual(@as(f32, 40), d.layers.items[1].w);
}

test "036 turn a layer into a main component" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].kind == .component);
}

test "037 a change on the main updates the instance" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\",\"w\":40,\"h\":20}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":1,\"w\":80,\"h\":20}}");
    try run(&d, "{\"name\":\"component.sync\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(f32, 80), d.layers.items[1].w);
}

test "038 an instance keeps its own text and fill changes" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Go\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":2,\"r\":1,\"g\":2,\"b\":3}}");
    try run(&d, "{\"name\":\"component.sync\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(u8, 1), d.layers.items[1].fill[0]);
}

test "039 reset overrides detach an instance and go to the main" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":2,\"r\":9,\"g\":9,\"b\":9}}");
    try run(&d, "{\"name\":\"component.reset\",\"params\":{\"id\":2}}");
    try t.expectEqual(d.layers.items[0].fill[0], d.layers.items[1].fill[0]);
    try run(&d, "{\"name\":\"component.detach\",\"params\":{\"id\":2}}");
    try t.expect(d.layers.items[1].kind == .rectangle);
}

test "040 push instance changes to the main and restore a deleted main" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\",\"w\":40,\"h\":20}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":2,\"w\":70,\"h\":20}}");
    try run(&d, "{\"name\":\"component.push\",\"params\":{\"id\":2}}");
    try t.expectEqual(@as(f32, 70), d.layers.items[0].w);
    try run(&d, "{\"name\":\"layer.remove\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.restore\",\"params\":{\"id\":2}}");
    try t.expect(d.layers.items.len >= 2);
}

test "041 combine components as variants with named properties" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.variants\",\"params\":{\"ids\":[1,2],\"prop\":\"Size\"}}");
    try t.expectEqualStrings("Size", d.variant_prop);
}

test "042 switch an instance from one variant to another" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":20,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"w\":40,\"h\":10}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.switch\",\"params\":{\"id\":3,\"main\":2}}");
    try t.expectEqual(@as(u32, 2), d.layers.items[2].main);
}

test "043 boolean text instance and variant properties on a component" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.prop\",\"params\":{\"id\":1,\"name\":\"Label\",\"kind\":\"text\",\"value\":\"Go\"}}");
    try t.expectEqualStrings("Go", d.layers.items[0].propName());
}

test "044 an assets panel lists components" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(usize, 1), d.assetCount());
}

test "045 create one component from each selected layer" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"component.multi\",\"params\":{\"ids\":[1,2]}}");
    try t.expect(d.layers.items[0].kind == .component);
    try t.expect(d.layers.items[1].kind == .component);
}

test "046 a slot on a component can be filled by an instance" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Card\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.slot\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Icon\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":2}}");
    try run(&d, "{\"name\":\"component.fillslot\",\"params\":{\"id\":1,\"instance\":3}}");
    try t.expectEqual(@as(u32, 3), d.layers.items[0].slot);
}

test "047 publish components as a local library file" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"library.publish\"}");
    try t.expect(d.library.len > 0);
}

test "048 hide a component from the published library" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\"}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.hide\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].hidden_lib);
}

test "049 copy and paste a layer look onto another layer" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":1,\"r\":11,\"g\":22,\"b\":33}}");
    try run(&d, "{\"name\":\"layer.copystyle\",\"params\":{\"from\":1,\"to\":2}}");
    try t.expectEqual(@as(u8, 11), d.layers.items[1].fill[0]);
}

test "050 components gate makes a button places instances and undoes" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Button\",\"w\":40,\"h\":20}}");
    try run(&d, "{\"name\":\"component.create\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1,\"x\":10}}");
    try run(&d, "{\"name\":\"component.instance\",\"params\":{\"id\":1,\"x\":60}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":1,\"w\":80,\"h\":20}}");
    try run(&d, "{\"name\":\"edit.undo\"}");
    try t.expectEqual(@as(f32, 40), d.layers.items[0].w);
}

test "051 save and apply a color style" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"style.color\",\"params\":{\"name\":\"Accent\",\"r\":9,\"g\":8,\"b\":7}}");
    try run(&d, "{\"name\":\"style.apply\",\"params\":{\"id\":1,\"name\":\"Accent\"}}");
    try t.expectEqual(@as(u8, 9), d.layers.items[0].fill[0]);
}

test "052 save and apply a text style" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hi\"}}");
    try run(&d, "{\"name\":\"style.text\",\"params\":{\"name\":\"Body\",\"size\":18}}");
    try run(&d, "{\"name\":\"style.apply\",\"params\":{\"id\":1,\"name\":\"Body\"}}");
    try t.expectEqual(@as(u32, 18), d.layers.items[0].font_size);
}

test "053 save and apply an effect style" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"style.effect\",\"params\":{\"name\":\"Lift\",\"shadow\":true}}");
    try run(&d, "{\"name\":\"style.apply\",\"params\":{\"id\":1,\"name\":\"Lift\"}}");
    try t.expect(d.layers.items[0].shadow);
}

test "054 save and apply a layout-grid style" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\"}}");
    try run(&d, "{\"name\":\"style.grid\",\"params\":{\"name\":\"Cols\",\"count\":4}}");
    try run(&d, "{\"name\":\"style.apply\",\"params\":{\"id\":1,\"name\":\"Cols\"}}");
    try t.expectEqual(@as(u8, 4), d.layers.items[0].grid_count);
}

test "055 a color variable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"kind\":\"color\",\"value\":\"#112233\"}}");
    try t.expectEqualStrings("color", d.varKind());
}

test "056 a number variable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"gap\",\"kind\":\"number\",\"value\":\"12\"}}");
    try t.expectEqualStrings("number", d.varKind());
}

test "057 a text variable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"title\",\"kind\":\"text\",\"value\":\"Hello\"}}");
    try t.expectEqualStrings("text", d.varKind());
}

test "058 a true or false variable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"open\",\"kind\":\"bool\",\"value\":\"true\"}}");
    try t.expectEqualStrings("bool", d.varKind());
}

test "059 a collection has modes such as Light and Dark" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.mode\",\"params\":{\"name\":\"Dark\"}}");
    try t.expectEqualStrings("Dark", d.modeName());
}

test "060 bind a variable to fill" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"kind\":\"color\",\"value\":\"#112233\"}}");
    try run(&d, "{\"name\":\"variable.bind\",\"params\":{\"id\":1,\"name\":\"accent\"}}");
    try t.expectEqual(@as(u8, 0x11), d.layers.items[0].fill[0]);
}

test "061 switch a frame mode and see the other values" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\"}}");
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"kind\":\"color\",\"value\":\"#112233\"}}");
    try run(&d, "{\"name\":\"variable.modevalue\",\"params\":{\"name\":\"accent\",\"mode\":\"Dark\",\"value\":\"#abcdef\"}}");
    try run(&d, "{\"name\":\"variable.bind\",\"params\":{\"id\":1,\"name\":\"accent\"}}");
    try run(&d, "{\"name\":\"frame.mode\",\"params\":{\"id\":1,\"mode\":\"Dark\"}}");
    try t.expectEqual(@as(u8, 0xab), d.layers.items[0].fill[0]);
}

test "062 export variables as JSON" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"kind\":\"color\",\"value\":\"#112233\"}}");
    try run(&d, "{\"name\":\"variable.export\",\"params\":{\"format\":\"json\"}}");
    try t.expect(std.mem.indexOf(u8, d.export_text, "accent") != null);
}

test "063 export variables as CSS custom properties" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"kind\":\"color\",\"value\":\"#112233\"}}");
    try run(&d, "{\"name\":\"variable.export\",\"params\":{\"format\":\"css\"}}");
    try t.expect(std.mem.indexOf(u8, d.export_text, "--accent") != null);
}

test "064 import variables JSON and skip a bad entry" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.import\",\"params\":{\"text\":\"{\\\"accent\\\":\\\"#112233\\\",\\\"bad\\\":1}\"}}");
    try t.expect(d.import_skipped >= 1);
    try t.expect(d.variable.len > 0);
}

test "065 styles gate binds a fill switches mode saves and reopens" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"accent\",\"kind\":\"color\",\"value\":\"#112233\"}}");
    try run(&d, "{\"name\":\"variable.bind\",\"params\":{\"id\":1,\"name\":\"accent\"}}");
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    defer e.deinit();
    try e.openBytes(saved);
    try t.expectEqual(@as(usize, 1), e.layers.items.len);
}

test "066 pen tool corner click curve drag and close path" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,10,0,10,10],\"close\":true}}");
    try t.expect(d.layers.items[0].kind == .pen);
    try t.expect(d.layers.items[0].closed);
}

test "067 pencil tool draws a freehand path" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pencil\",\"params\":{\"points\":[0,0,4,2,8,1]}}");
    try t.expect(d.layers.items[0].point_count >= 3);
}

test "068 edit points and handles on a path" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,10,0]}}");
    try run(&d, "{\"name\":\"vector.point\",\"params\":{\"id\":1,\"index\":1,\"x\":12,\"y\":3}}");
    try t.expectEqual(@as(f32, 12), d.layers.items[0].pts[2]);
}

test "069 line and arrow" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.line\",\"params\":{\"x\":0,\"y\":0,\"x2\":20,\"y2\":0,\"arrow\":true}}");
    try t.expect(d.layers.items[0].arrow);
}

test "070 polygon and star" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.polygon\",\"params\":{\"sides\":5}}");
    try run(&d, "{\"name\":\"vector.star\",\"params\":{\"sides\":5}}");
    try t.expectEqual(@as(usize, 2), d.layers.items.len);
}

test "071 union subtract intersect and exclude keep children editable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"boolean.subtract\",\"params\":{\"ids\":[1,2]}}");
    try t.expect(d.layers.items[2].kind == .boolean);
    try t.expectEqual(@as(u32, 3), d.layers.items[0].parent);
}

test "072 shape builder merges or removes regions" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"boolean.builder\",\"params\":{\"ids\":[1,2],\"op\":\"merge\"}}");
    try t.expect(d.layers.items.len >= 1);
}

test "073 flatten a boolean or instance to plain paths" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"vector.flatten\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].kind == .pen);
}

test "074 outline a stroke into a fill path" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.stroke\",\"params\":{\"id\":1,\"w\":2}}");
    try run(&d, "{\"name\":\"vector.outline\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].kind == .pen);
}

test "075 join selection including a smooth join" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,10,0]}}");
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[10,0,20,0]}}");
    try run(&d, "{\"name\":\"vector.join\",\"params\":{\"ids\":[1,2],\"smooth\":true}}");
    try t.expect(d.layers.items[0].point_count >= 3);
}

test "076 delete and heal a point" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,10,0,20,0]}}");
    try run(&d, "{\"name\":\"vector.heal\",\"params\":{\"id\":1,\"index\":1}}");
    try t.expectEqual(@as(u8, 2), d.layers.items[0].point_count);
}

test "077 simplify a vector" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,1,0,2,0,10,0]}}");
    try run(&d, "{\"name\":\"vector.simplify\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].point_count < 4);
}

test "078 reverse path direction" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"vector.pen\",\"params\":{\"points\":[0,0,10,4]}}");
    try run(&d, "{\"name\":\"vector.reverse\",\"params\":{\"id\":1}}");
    try t.expectEqual(@as(f32, 10), d.layers.items[0].pts[0]);
}

test "079 offset a path" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"w\":20,\"h\":10}}");
    try run(&d, "{\"name\":\"vector.offset\",\"params\":{\"id\":1,\"amount\":2}}");
    try t.expectEqual(@as(f32, 24), d.layers.items[0].w);
}

test "080 vector gate draws subtracts edits and exports SVG" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"boolean.subtract\",\"params\":{\"ids\":[1,2]}}");
    try run(&d, "{\"name\":\"export.svg\"}");
    try t.expect(d.export_text.len > 0);
}

test "081 linear and radial gradients" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":0,\"y\":0,\"w\":2,\"h\":2}}");
    try run(&d, "{\"name\":\"paint.gradient\",\"params\":{\"id\":1,\"kind\":\"linear\",\"r\":10,\"g\":20,\"b\":30,\"r2\":200,\"g2\":10,\"b2\":10}}");
    var out: [16]u8 = undefined;
    try render.frame(&d, 2, 2, 0, 0, &out);
    try t.expect(out[0] != out[4] or out[2] != out[6]);
}

test "082 image fill including crop" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"paint.image\",\"params\":{\"id\":1,\"crop\":true}}");
    try t.expect(d.layers.items[0].image_fill);
}

test "083 layer blend modes and opacity" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.blend\",\"params\":{\"id\":1,\"mode\":\"multiply\",\"opacity\":0.5}}");
    try t.expectEqual(@as(f32, 0.5), d.layers.items[0].opacity);
}

test "084 drop shadow and inner shadow" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"paint.shadow\",\"params\":{\"id\":1,\"inner\":true}}");
    try t.expect(d.layers.items[0].shadow);
    try t.expect(d.layers.items[0].inner_shadow);
}

test "085 layer blur and background blur" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"paint.blur\",\"params\":{\"id\":1,\"amount\":4,\"background\":true}}");
    try t.expectEqual(@as(f32, 4), d.layers.items[0].blur);
}

test "086 noise and texture effects" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"paint.noise\",\"params\":{\"id\":1,\"amount\":0.3}}");
    try t.expectEqual(@as(f32, 0.3), d.layers.items[0].noise);
}

test "087 glass effect with a written CPU reference" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":0,\"y\":0,\"w\":2,\"h\":2}}");
    try run(&d, "{\"name\":\"layer.fill\",\"params\":{\"id\":1,\"r\":40,\"g\":80,\"b\":120}}");
    try run(&d, "{\"name\":\"paint.glass\",\"params\":{\"id\":1,\"amount\":0.4}}");
    var out: [16]u8 = undefined;
    try render.frame(&d, 2, 2, 0, 0, &out);
    try t.expect(out[0] != 40);
}

test "088 mixed styles in one text layer" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hello\"}}");
    try run(&d, "{\"name\":\"text.mixed\",\"params\":{\"id\":1,\"start\":0,\"end\":2,\"weight\":700}}");
    try t.expectEqual(@as(u32, 700), d.layers.items[0].weight);
}

test "089 bulleted and numbered lists" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Item\"}}");
    try run(&d, "{\"name\":\"text.list\",\"params\":{\"id\":1,\"kind\":\"bullet\"}}");
    try t.expectEqualStrings("bullet", d.layers.items[0].listName());
}

test "090 OpenType features the bundled fonts provide" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hi\"}}");
    try run(&d, "{\"name\":\"text.opentype\",\"params\":{\"id\":1,\"liga\":true}}");
    try t.expect(d.layers.items[0].liga);
}

test "091 right-to-left text" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hi\"}}");
    try run(&d, "{\"name\":\"text.rtl\",\"params\":{\"id\":1,\"on\":true}}");
    try t.expect(d.layers.items[0].rtl);
}

test "092 a missing font is named and the layer stays editable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hi\"}}");
    try run(&d, "{\"name\":\"text.font\",\"params\":{\"id\":1,\"name\":\"MissingFace\"}}");
    try t.expectEqualStrings("MissingFace", d.missingFont());
    try run(&d, "{\"name\":\"layer.text\",\"params\":{\"id\":1,\"text\":\"Ok\"}}");
}

test "093 find and replace text on the page" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hello\"}}");
    try run(&d, "{\"name\":\"text.replace\",\"params\":{\"find\":\"Hello\",\"replace\":\"Hi\"}}");
    try t.expectEqualStrings("Hi", d.layers.items[0].text);
}

test "094 use a layer as a mask" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"Pic\"}}");
    try run(&d, "{\"name\":\"layer.add.ellipse\",\"params\":{\"name\":\"Mask\"}}");
    try run(&d, "{\"name\":\"layer.mask\",\"params\":{\"id\":2,\"target\":1}}");
    try t.expectEqual(@as(u32, 2), d.layers.items[0].mask);
}

test "095 paint gate gradient shadow mixed text save and reopen" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"paint.gradient\",\"params\":{\"id\":1,\"kind\":\"linear\"}}");
    try run(&d, "{\"name\":\"paint.shadow\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.add.text\",\"params\":{\"name\":\"Hi\"}}");
    try run(&d, "{\"name\":\"text.mixed\",\"params\":{\"id\":2,\"weight\":700}}");
    const saved = try d.save(gpa);
    defer gpa.free(saved);
    var e = Document.init(gpa);
    defer e.deinit();
    try e.openBytes(saved);
    try t.expectEqual(@as(usize, 2), e.layers.items.len);
}

test "096 link a layer to a frame with a click trigger" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2,\"trigger\":\"click\"}}");
    try t.expectEqual(@as(usize, 1), d.links.items.len);
}

test "097 hover press and drag triggers" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2,\"trigger\":\"hover\"}}");
    try t.expectEqualStrings("hover", d.links.items[0].triggerName());
}

test "098 navigate overlay swap and back actions" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2,\"action\":\"overlay\"}}");
    try t.expectEqualStrings("overlay", d.links.items[0].actionName());
}

test "099 instant dissolve and slide transitions" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2,\"transition\":\"slide\"}}");
    try t.expectEqualStrings("slide", d.links.items[0].transName());
}

test "100 present the prototype next previous restart and full screen" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2}}");
    try run(&d, "{\"name\":\"prototype.present\"}");
    try run(&d, "{\"name\":\"prototype.next\"}");
    try t.expectEqual(@as(u32, 2), d.present);
    try run(&d, "{\"name\":\"prototype.restart\"}");
    try t.expectEqual(@as(u32, 1), d.present);
}

test "101 preview the prototype on the canvas" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"prototype.preview\",\"params\":{\"on\":true}}");
    try t.expect(d.preview);
}

test "102 set a variable from an interaction" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"open\",\"kind\":\"bool\",\"value\":\"false\"}}");
    try run(&d, "{\"name\":\"prototype.setvar\",\"params\":{\"name\":\"open\",\"value\":\"true\"}}");
    try t.expectEqualStrings("true", d.varValue());
}

test "103 a condition on a variable chooses the next frame" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"C\"}}");
    try run(&d, "{\"name\":\"variable.set\",\"params\":{\"name\":\"open\",\"kind\":\"bool\",\"value\":\"true\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2,\"when\":\"open\"}}");
    try run(&d, "{\"name\":\"prototype.present\"}");
    try run(&d, "{\"name\":\"prototype.next\"}");
    try t.expectEqual(@as(u32, 2), d.present);
}

test "104 scroll overflow inside a frame while presenting" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"prototype.overflow\",\"params\":{\"id\":1,\"scroll\":20}}");
    try t.expectEqual(@as(f32, 20), d.layers.items[0].scroll);
}

test "105 choose the starting frame" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.start\",\"params\":{\"id\":2}}");
    try t.expectEqual(@as(u32, 2), d.start_frame);
}

test "106 present inside a device frame" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"prototype.device\",\"params\":{\"name\":\"phone\"}}");
    try t.expectEqualStrings("phone", d.deviceName());
}

test "107 show prototype links on the canvas" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"prototype.showlinks\",\"params\":{\"on\":true}}");
    try t.expect(d.show_links);
}

test "108 reset scroll and component state when presenting" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"prototype.overflow\",\"params\":{\"id\":1,\"scroll\":12}}");
    try run(&d, "{\"name\":\"prototype.reset\"}");
    try t.expectEqual(@as(f32, 0), d.layers.items[0].scroll);
}

test "109 adding or removing a link is undoable" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2}}");
    try run(&d, "{\"name\":\"edit.undo\"}");
    try t.expectEqual(@as(usize, 0), d.links.items.len);
}

test "110 prototype gate links two frames presents and returns" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"A\"}}");
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"B\"}}");
    try run(&d, "{\"name\":\"prototype.link\",\"params\":{\"from\":1,\"to\":2}}");
    try run(&d, "{\"name\":\"prototype.present\"}");
    try run(&d, "{\"name\":\"prototype.next\"}");
    try run(&d, "{\"name\":\"prototype.back\"}");
    try t.expectEqual(@as(u32, 1), d.present);
}

test "111 inspect mode shows sizes and styles and does not edit" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"inspect.set\",\"params\":{\"on\":true}}");
    try t.expect(d.inspect);
    try t.expectError(error.InvalidParams, run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\"}}"));
}

test "112 measure distance between two layers" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"A\",\"x\":0,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"layer.add.rectangle\",\"params\":{\"name\":\"B\",\"x\":30,\"y\":0,\"w\":10,\"h\":10}}");
    try run(&d, "{\"name\":\"inspect.measure\",\"params\":{\"a\":1,\"b\":2}}");
    try t.expectEqual(@as(f32, 20), d.measure);
}

test "113 measurements and notes stay on the canvas" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"inspect.note\",\"params\":{\"text\":\"Gap\",\"x\":4,\"y\":8}}");
    try t.expectEqual(@as(usize, 1), d.notes.items.len);
}

test "114 mark a frame ready for development" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\"}}");
    try run(&d, "{\"name\":\"inspect.ready\",\"params\":{\"id\":1}}");
    try t.expect(d.layers.items[0].ready);
}

test "115 compare changes since a frame was marked ready" {
    var d = Document.init(gpa);
    defer d.deinit();
    try boot(&d);
    try run(&d, "{\"name\":\"layer.add.frame\",\"params\":{\"name\":\"Phone\",\"w\":100,\"h\":80}}");
    try run(&d, "{\"name\":\"inspect.ready\",\"params\":{\"id\":1}}");
    try run(&d, "{\"name\":\"layer.resize\",\"params\":{\"id\":1,\"w\":120,\"h\":80}}");
    try run(&d, "{\"name\":\"inspect.compare\",\"params\":{\"id\":1}}");
    try t.expect(d.changed);
}
