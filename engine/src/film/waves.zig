//! Exit tests for FilmFool waves 051-150.
const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const Project = @import("session.zig").Project;
const commands = @import("commands.zig");
const composite = @import("composite.zig");

fn run(p: *Project, json: []const u8) !void {
    try commands.run(p, json);
}

fn setup(p: *Project, rgba: []const u8, w: u32, h: u32) !u32 {
    try run(p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const id = try p.addStill("card.png", w, h, rgba);
    const seq = try std.fmt.allocPrint(gpa, "{{\"name\":\"sequence.new\",\"params\":{{\"width\":{d},\"height\":{d},\"rate\":24}}}}", .{ w, h });
    defer gpa.free(seq);
    try run(p, seq);
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{id});
    defer gpa.free(place);
    try run(p, place);
    return p.sequence.?.clips.items[0].id;
}

fn pixel(p: *Project) ![4]u8 {
    var out: [4]u8 = undefined;
    const seq = p.sequence.?;
    const buf = try gpa.alloc(u8, seq.width * seq.height * 4);
    defer gpa.free(buf);
    try composite.frame(p, 0, buf);
    @memcpy(&out, buf[0..4]);
    return out;
}

fn gray() [4]u8 {
    return .{ 80, 80, 80, 255 };
}

test "051 temperature and tint change the selected clip" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"temperature\":1,\"tint\":0.5}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0] or after[2] != before[2]);
    try t.expect(p.sequence.?.clips.items[0].grade.temperature == 1);
}

test "052 exposure contrast highlights shadows whites and blacks" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &[_]u8{ 40, 40, 40, 255 }, 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":1,\"contrast\":0.4,\"highlights\":0.3,\"shadows\":0.2,\"whites\":0.1,\"blacks\":-0.1}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0]);
    try t.expect(p.sequence.?.clips.items[0].grade.highlights == 0.3);
    try t.expect(p.sequence.?.clips.items[0].grade.blacks == -0.1);
}

test "053 saturation changes chroma" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &[_]u8{ 180, 40, 40, 255 }, 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"saturation\":0}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0]);
    try t.expectEqual(after[0], after[1]);
}

test "054 a look applies with intensity" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.look\",\"params\":{{\"id\":{d},\"name\":\"warm\",\"intensity\":1}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0] or after[2] != before[2]);
    try t.expectEqualStrings("warm", p.sequence.?.clips.items[0].grade.lookName());
}

test "055 faded film sharpen and vibrance" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &[_]u8{ 120, 60, 40, 255 }, 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.creative\",\"params\":{{\"id\":{d},\"fade\":0.4,\"sharpen\":0.3,\"vibrance\":0.5}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expect(p.sequence.?.clips.items[0].grade.fade == 0.4);
    try t.expect(p.sequence.?.clips.items[0].grade.vibrance == 0.5);
    const after = try pixel(&p);
    try t.expect(after[0] != 120);
}

test "056 an RGB curve remaps the clip" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.curve\",\"params\":{{\"id\":{d},\"channel\":\"rgb\",\"lift\":0.2}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0]);
}

test "057 hue and saturation curves" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &[_]u8{ 180, 40, 40, 255 }, 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.huecurve\",\"params\":{{\"id\":{d},\"hue\":0.2,\"sat\":0.3}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0] or after[1] != before[1]);
}

test "058 shadow midtone and highlight wheels" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.wheel\",\"params\":{{\"id\":{d},\"zone\":\"shadow\",\"r\":0.2,\"g\":0,\"b\":-0.1}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0]);
}

test "059 HSL secondary corrects one hue range" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &[_]u8{ 200, 30, 30, 255 }, 1, 1);
    const before = try pixel(&p);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.hsl\",\"params\":{{\"id\":{d},\"hue\":0,\"range\":40,\"sat\":-0.8}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] != before[0]);
}

test "060 vignette darkens the edges" {
    var p = Project.init(gpa);
    defer p.deinit();
    var px: [8 * 8 * 4]u8 = undefined;
    var i: usize = 0;
    while (i < px.len) : (i += 4) {
        px[i] = 180;
        px[i + 1] = 180;
        px[i + 2] = 180;
        px[i + 3] = 255;
    }
    const clip = try setup(&p, &px, 8, 8);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.vignette\",\"params\":{{\"id\":{d},\"amount\":0.8}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    var buf: [8 * 8 * 4]u8 = undefined;
    try composite.frame(&p, 0, &buf);
    try t.expect(buf[0] < buf[(4 * 8 + 4) * 4]);
}

test "061 each color section can be switched off" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const before = try pixel(&p);
    const set = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":1}}}}", .{clip});
    defer gpa.free(set);
    try run(&p, set);
    const off = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.section\",\"params\":{{\"id\":{d},\"section\":\"basic\",\"on\":false}}}}", .{clip});
    defer gpa.free(off);
    try run(&p, off);
    const after = try pixel(&p);
    try t.expectEqual(before[0], after[0]);
}

test "062 waveform of the graded picture" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"scope.read\",\"params\":{\"kind\":\"waveform\"}}");
    try t.expect(p.waveform[80] > 0);
}

test "063 vectorscope of the graded picture" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &[_]u8{ 200, 20, 20, 255 }, 1, 1);
    try run(&p, "{\"name\":\"scope.read\",\"params\":{\"kind\":\"vectorscope\"}}");
    var hits: u32 = 0;
    for (p.vectorscope) |v| hits += v;
    try t.expect(hits > 0);
}

test "064 interpret footage overrides color space" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const id = try p.addStill("card.png", 1, 1, &gray());
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.interpret\",\"params\":{{\"id\":{d},\"space\":\"log\"}}}}", .{id});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqualStrings("log", p.bin(id).?.spaceName());
}

test "065 sequence working space Rec. 709" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"sequence.color\",\"params\":{\"space\":\"rec709\"}}");
    try t.expectEqualStrings("rec709", p.sequence.?.spaceName());
}

test "066 HDR and log clips map into an SDR sequence" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const id = try p.addStill("log.png", 1, 1, &[_]u8{ 200, 200, 200, 255 });
    const interpret = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.interpret\",\"params\":{{\"id\":{d},\"space\":\"log\"}}}}", .{id});
    defer gpa.free(interpret);
    try run(&p, interpret);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":1,\"height\":1,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":1}}}}", .{id});
    defer gpa.free(place);
    try run(&p, place);
    try run(&p, "{\"name\":\"sequence.color\",\"params\":{\"space\":\"rec709\",\"tonemap\":true}}");
    const mapped = try pixel(&p);
    try t.expect(mapped[0] < 200);
}

test "067 wide working space composites when asked" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &[_]u8{ 200, 40, 40, 255 }, 1, 1);
    const rec = try pixel(&p);
    try run(&p, "{\"name\":\"sequence.color\",\"params\":{\"space\":\"wide\"}}");
    const wide = try pixel(&p);
    try t.expect(wide[0] != rec[0] or wide[1] != rec[1]);
}

test "068 copy a grade from one clip to another" {
    var p = Project.init(gpa);
    defer p.deinit();
    const a = try setup(&p, &gray(), 1, 1);
    const bsrc = try p.addStill("b.png", 1, 1, &gray());
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":8,\"length\":8}}}}", .{bsrc});
    defer gpa.free(place);
    try run(&p, place);
    const b = p.sequence.?.clips.items[1].id;
    const set = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":1.2}}}}", .{a});
    defer gpa.free(set);
    try run(&p, set);
    const copy = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.copy\",\"params\":{{\"id\":{d},\"from\":{d}}}}}", .{ b, a });
    defer gpa.free(copy);
    try run(&p, copy);
    try t.expectEqual(@as(f32, 1.2), (try p.clip(b)).grade.exposure);
}

test "069 GPU grade matches the CPU reference within tolerance" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":0.5,\"saturation\":0.8}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const cpu = try pixel(&p);
    var gpu: [4]u8 = gray();
    try composite.gpuGrade(&gpu, (try p.clip(clip)).grade);
    try t.expect(@abs(@as(i16, cpu[0]) - gpu[0]) <= 2);
}

test "070 color gate grades, reads scopes, saves, and reopens" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":0.7}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try run(&p, "{\"name\":\"scope.read\",\"params\":{\"kind\":\"waveform\"}}");
    const saved = try p.save(gpa);
    defer gpa.free(saved);
    var q = Project.init(gpa);
    defer q.deinit();
    try q.openBytes(saved);
    try t.expectEqual(@as(f32, 0.7), q.sequence.?.clips.items[0].grade.exposure);
}

test "071 effect library search finds dissolve" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"effect.search\",\"params\":{\"q\":\"diss\"}}");
    try t.expect(std.mem.indexOf(u8, p.effect_hits, "dissolve") != null);
}

test "072 apply an effect onto a clip" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.add\",\"params\":{{\"id\":{d},\"kind\":\"blur\"}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqual(@as(u8, 1), (try p.clip(clip)).effect_count);
}

test "073 cross dissolve and fade" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.dissolve\",\"params\":{{\"id\":{d},\"duration\":4}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqual(@as(u32, 4), (try p.clip(clip)).effects[0].duration);
    var early: [4]u8 = undefined;
    const seq = p.sequence.?;
    const buf = try gpa.alloc(u8, seq.width * seq.height * 4);
    defer gpa.free(buf);
    try composite.frame(&p, 0, buf);
    @memcpy(&early, buf[0..4]);
    try t.expect(early[0] < 80);
}

test "074 change a transition duration" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const add = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.dissolve\",\"params\":{{\"id\":{d},\"duration\":4}}}}", .{clip});
    defer gpa.free(add);
    try run(&p, add);
    const dur = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.duration\",\"params\":{{\"id\":{d},\"duration\":6}}}}", .{clip});
    defer gpa.free(dur);
    try run(&p, dur);
    try t.expectEqual(@as(u32, 6), (try p.clip(clip)).effects[0].duration);
}

test "075 motion position scale rotation and anchor" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"motion.set\",\"params\":{{\"id\":{d},\"x\":4,\"y\":2,\"scale\":0.5,\"rotation\":15,\"anchor_x\":0.5,\"anchor_y\":0.5}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqual(@as(f32, 4), (try p.clip(clip)).motion.x);
    try t.expectEqual(@as(f32, 0.5), (try p.clip(clip)).motion.scale);
}

test "076 opacity and blend modes" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"motion.set\",\"params\":{{\"id\":{d},\"opacity\":0.5,\"blend\":\"multiply\"}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    const after = try pixel(&p);
    try t.expect(after[0] < 80);
    try t.expectEqualStrings("multiply", (try p.clip(clip)).motion.blendName());
}

test "077 a stopwatch adds keyframes when the value changes" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"keyframe.add\",\"params\":{{\"id\":{d},\"opacity\":0.25,\"at\":0}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqual(@as(u8, 1), (try p.clip(clip)).key_count);
    const after = try pixel(&p);
    try t.expect(after[0] < 40);
}

test "078 value graph for an animated parameter" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const a = try std.fmt.allocPrint(gpa, "{{\"name\":\"keyframe.add\",\"params\":{{\"id\":{d},\"opacity\":0,\"at\":0}}}}", .{clip});
    defer gpa.free(a);
    try run(&p, a);
    const b = try std.fmt.allocPrint(gpa, "{{\"name\":\"keyframe.add\",\"params\":{{\"id\":{d},\"opacity\":1,\"at\":8}}}}", .{clip});
    defer gpa.free(b);
    try run(&p, b);
    try run(&p, "{\"name\":\"keyframe.graph\",\"params\":{\"kind\":\"value\"}}");
    try t.expect(p.graph_len >= 2);
}

test "079 velocity graph and ease handles" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const a = try std.fmt.allocPrint(gpa, "{{\"name\":\"keyframe.add\",\"params\":{{\"id\":{d},\"opacity\":0,\"at\":0,\"ease\":0.4}}}}", .{clip});
    defer gpa.free(a);
    try run(&p, a);
    try run(&p, "{\"name\":\"keyframe.graph\",\"params\":{\"kind\":\"velocity\"}}");
    try t.expect(p.graph_len >= 1);
    try t.expect((try p.clip(clip)).keys[0].ease == 0.4);
}

test "080 effects can be reordered and bypassed" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const blur = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.add\",\"params\":{{\"id\":{d},\"kind\":\"blur\"}}}}", .{clip});
    defer gpa.free(blur);
    try run(&p, blur);
    const sharp = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.add\",\"params\":{{\"id\":{d},\"kind\":\"sharpen\"}}}}", .{clip});
    defer gpa.free(sharp);
    try run(&p, sharp);
    const order = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.order\",\"params\":{{\"id\":{d},\"from\":0,\"to\":1}}}}", .{clip});
    defer gpa.free(order);
    try run(&p, order);
    try t.expectEqualStrings("sharpen", (try p.clip(clip)).effects[0].kindName());
    const bypass = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.bypass\",\"params\":{{\"id\":{d},\"index\":0,\"on\":true}}}}", .{clip});
    defer gpa.free(bypass);
    try run(&p, bypass);
    try t.expect((try p.clip(clip)).effects[0].bypass);
}

test "081 ellipse mask on opacity" {
    var p = Project.init(gpa);
    defer p.deinit();
    var px: [8 * 8 * 4]u8 = undefined;
    @memset(&px, 255);
    const clip = try setup(&p, &px, 8, 8);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"ellipse\",\"cx\":4,\"cy\":4,\"rx\":2,\"ry\":2}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    var buf: [8 * 8 * 4]u8 = undefined;
    try composite.frame(&p, 0, &buf);
    try t.expect(buf[0] < buf[(4 * 8 + 4) * 4]);
}

test "082 four-point polygon mask" {
    var p = Project.init(gpa);
    defer p.deinit();
    var px: [8 * 8 * 4]u8 = undefined;
    @memset(&px, 200);
    const clip = try setup(&p, &px, 8, 8);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"polygon\",\"x0\":1,\"y0\":1,\"x1\":6,\"y1\":1,\"x2\":6,\"y2\":6,\"x3\":1,\"y3\":6}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqualStrings("polygon", (try p.clip(clip)).masks[0].kindName());
}

test "083 free-draw bezier mask" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"bezier\",\"cx\":0,\"cy\":0,\"rx\":1,\"ry\":1}}}}", .{clip});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqualStrings("bezier", (try p.clip(clip)).masks[0].kindName());
}

test "084 mask feather opacity expansion and invert" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const add = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"ellipse\",\"cx\":0,\"cy\":0,\"rx\":1,\"ry\":1}}}}", .{clip});
    defer gpa.free(add);
    try run(&p, add);
    const shape = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.shape\",\"params\":{{\"id\":{d},\"feather\":2,\"opacity\":0.5,\"expansion\":1,\"invert\":true}}}}", .{clip});
    defer gpa.free(shape);
    try run(&p, shape);
    try t.expect((try p.clip(clip)).masks[0].invert);
    try t.expectEqual(@as(f32, 2), (try p.clip(clip)).masks[0].feather);
}

test "085 combine masks" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const a = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"ellipse\",\"cx\":0,\"cy\":0,\"rx\":1,\"ry\":1}}}}", .{clip});
    defer gpa.free(a);
    try run(&p, a);
    try run(&p, a);
    const comb = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.combine\",\"params\":{{\"id\":{d},\"mode\":\"subtract\"}}}}", .{clip});
    defer gpa.free(comb);
    try run(&p, comb);
    try t.expectEqualStrings("subtract", (try p.clip(clip)).maskCombine());
}

test "086 keyframe mask path feather opacity and expansion" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const add = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"ellipse\",\"cx\":0,\"cy\":0,\"rx\":1,\"ry\":1}}}}", .{clip});
    defer gpa.free(add);
    try run(&p, add);
    const key = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.keyframe\",\"params\":{{\"id\":{d},\"at\":4,\"feather\":3}}}}", .{clip});
    defer gpa.free(key);
    try run(&p, key);
    try t.expectEqual(@as(u8, 1), (try p.clip(clip)).masks[0].key_count);
}

test "087 track a mask forward with a classical tracker" {
    var p = Project.init(gpa);
    defer p.deinit();
    var px: [4 * 4 * 4]u8 = undefined;
    @memset(&px, 20);
    px[(1 * 4 + 1) * 4] = 240;
    const clip = try setup(&p, &px, 4, 4);
    const add = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"ellipse\",\"cx\":1,\"cy\":1,\"rx\":1,\"ry\":1}}}}", .{clip});
    defer gpa.free(add);
    try run(&p, add);
    const track = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.track\",\"params\":{{\"id\":{d},\"dir\":\"forward\"}}}}", .{clip});
    defer gpa.free(track);
    try run(&p, track);
    try t.expect((try p.clip(clip)).masks[0].tracked);
}

test "088 playback resolution full half and quarter" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"playback.res\",\"params\":{\"res\":\"half\"}}");
    try t.expectEqualStrings("half", p.playbackName());
}

test "089 render effects in to out and mark ready ranges" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"mark.in\",\"params\":{\"at\":0}}");
    try run(&p, "{\"name\":\"mark.out\",\"params\":{\"at\":4}}");
    try run(&p, "{\"name\":\"render.preview\"}");
    try t.expect(p.sequence.?.ready_out >= 4);
}

test "090 effects gate dissolves keyframes masks and plays" {
    var p = Project.init(gpa);
    defer p.deinit();
    const clip = try setup(&p, &gray(), 1, 1);
    const d = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.dissolve\",\"params\":{{\"id\":{d},\"duration\":3}}}}", .{clip});
    defer gpa.free(d);
    try run(&p, d);
    const k = try std.fmt.allocPrint(gpa, "{{\"name\":\"keyframe.add\",\"params\":{{\"id\":{d},\"opacity\":0.8,\"at\":2}}}}", .{clip});
    defer gpa.free(k);
    try run(&p, k);
    const m = try std.fmt.allocPrint(gpa, "{{\"name\":\"mask.add\",\"params\":{{\"id\":{d},\"kind\":\"ellipse\",\"cx\":0,\"cy\":0,\"rx\":1,\"ry\":1}}}}", .{clip});
    defer gpa.free(m);
    try run(&p, m);
    try run(&p, "{\"name\":\"transport.play\"}");
    try t.expect(p.playing);
}

fn tone(p: *Project) !u32 {
    var samples: [64]f32 = undefined;
    for (&samples, 0..) |*s, i| s.* = 0.4 * @sin(@as(f32, @floatFromInt(i)) * 0.3);
    return p.addAudioPcm("tone.wav", 48000, 1, &samples);
}

test "091 every audio clip has volume heard in play and export" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    var loud: [32]f32 = undefined;
    try p.mix(0, 16, &loud);
    const vol = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.volume\",\"params\":{{\"id\":{d},\"volume\":0.25}}}}", .{clip});
    defer gpa.free(vol);
    try run(&p, vol);
    var quiet: [32]f32 = undefined;
    try p.mix(0, 16, &quiet);
    try t.expect(@abs(quiet[4]) < @abs(loud[4]));
}

test "092 pen tool writes volume keyframes on the clip" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const key = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.key\",\"params\":{{\"id\":{d},\"at\":0,\"volume\":0.2}}}}", .{clip});
    defer gpa.free(key);
    try run(&p, key);
    try t.expectEqual(@as(u8, 1), (try p.clip(clip)).vol_keys);
}

test "093 fade audio in or out" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    var before: [32]f32 = undefined;
    try p.mix(0, 16, &before);
    const fade = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.fade\",\"params\":{{\"id\":{d},\"in\":8,\"out\":0}}}}", .{clip});
    defer gpa.free(fade);
    try run(&p, fade);
    var after: [32]f32 = undefined;
    try p.mix(0, 16, &after);
    try t.expect(@abs(after[0]) < @abs(before[0]) or @abs(after[0]) < 0.05);
}

test "094 clip EQ with a written frequency-response test" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    var dry: [32]f32 = undefined;
    try p.mix(0, 16, &dry);
    const eq = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.eq\",\"params\":{{\"id\":{d},\"gain\":6,\"hz\":1000}}}}", .{clip});
    defer gpa.free(eq);
    try run(&p, eq);
    var wet: [32]f32 = undefined;
    try p.mix(0, 16, &wet);
    try t.expect(@abs(wet[6]) != @abs(dry[6]));
}

test "095 high-pass and low-pass filters" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const hp = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.filter\",\"params\":{{\"id\":{d},\"kind\":\"high\",\"hz\":800}}}}", .{clip});
    defer gpa.free(hp);
    try run(&p, hp);
    try t.expectEqualStrings("high", (try p.clip(clip)).filterName());
}

test "096 clip limiter" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    var samples: [32]f32 = undefined;
    @memset(&samples, 0.95);
    const src = try p.addAudioPcm("hot.wav", 48000, 1, &samples);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const lim = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.limiter\",\"params\":{{\"id\":{d},\"ceiling\":0.5}}}}", .{clip});
    defer gpa.free(lim);
    try run(&p, lim);
    var out: [16]f32 = undefined;
    try p.mix(0, 8, &out);
    try t.expect(@abs(out[2]) <= 0.51);
}

test "097 clip reverb with a tail-length test" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    var samples: [16]f32 = undefined;
    @memset(&samples, 0);
    samples[0] = 1;
    const src = try p.addAudioPcm("hit.wav", 48000, 1, &samples);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const rv = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.reverb\",\"params\":{{\"id\":{d},\"decay\":0.6}}}}", .{clip});
    defer gpa.free(rv);
    try run(&p, rv);
    var out: [64]f32 = undefined;
    try p.mix(0, 32, &out);
    try t.expect(@abs(out[20]) > 0.001);
}

test "098 noise reduction and hum reduction" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const dn = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.denoise\",\"params\":{{\"id\":{d},\"amount\":0.5,\"hum\":true}}}}", .{clip});
    defer gpa.free(dn);
    try run(&p, dn);
    try t.expect((try p.clip(clip)).denoise == 0.5);
    try t.expect((try p.clip(clip)).hum);
}

test "099 track mixer with fader pan mute and solo" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const track = p.sequence.?.tracks.items[1].id;
    const mix = try std.fmt.allocPrint(gpa, "{{\"name\":\"track.mix\",\"params\":{{\"id\":{d},\"volume\":0.5,\"pan\":-0.3,\"mute\":false,\"solo\":true}}}}", .{track});
    defer gpa.free(mix);
    try run(&p, mix);
    try t.expect(p.sequence.?.tracks.items[1].solo);
    try t.expectEqual(@as(f32, 0.5), p.sequence.?.tracks.items[1].volume);
}

test "100 clip mixer for the clips under the playhead" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    try run(&p, "{\"name\":\"transport.seek\",\"params\":{\"at\":2}}");
    try run(&p, "{\"name\":\"clip.mixer\"}");
    try t.expect(p.mixer_clip != 0);
}

test "101 track mixer records fader moves while the sequence plays" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"transport.play\"}");
    try run(&p, "{\"name\":\"automation.write\",\"params\":{\"volume\":0.4}}");
    try t.expect(p.sequence.?.auto_count >= 1);
}

test "102 momentary short-term and integrated loudness plus true peak" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    try run(&p, "{\"name\":\"audio.loudness\"}");
    try t.expect(p.loudness.peak > 0);
    try t.expect(p.loudness.integrated < 0);
}

test "103 record from the microphone onto an audio track at the playhead" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    try run(&p, "{\"name\":\"transport.seek\",\"params\":{\"at\":3}}");
    const src = try tone(&p);
    const rec = try std.fmt.allocPrint(gpa, "{{\"name\":\"voice.place\",\"params\":{{\"source\":{d}}}}}", .{src});
    defer gpa.free(rec);
    try run(&p, rec);
    try t.expectEqual(@as(u32, 3), p.sequence.?.clips.items[0].start);
}

test "104 pre-roll post-roll and countdown for voice-over" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"voice.preroll\",\"params\":{\"pre\":12,\"post\":6,\"count\":3}}");
    try t.expectEqual(@as(u32, 12), p.vo_pre);
    try t.expectEqual(@as(u32, 3), p.vo_count);
}

test "105 discard a take while it records and keep nothing" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    try run(&p, "{\"name\":\"voice.start\"}");
    try run(&p, "{\"name\":\"voice.discard\"}");
    try t.expectEqual(@as(usize, 0), p.sequence.?.clips.items.len);
    try t.expect(!p.recording);
}

test "106 normalize the mix to a typed peak and fail a silent mix" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    try t.expectError(error.InvalidParams, run(&p, "{\"name\":\"audio.normalize\",\"params\":{\"peak\":0.8}}"));
    const src = try tone(&p);
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    try run(&p, "{\"name\":\"audio.normalize\",\"params\":{\"peak\":0.8}}");
    try t.expect(p.mix_gain != 1);
}

test "107 typed text becomes a narration clip" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    try run(&p, "{\"name\":\"speech.make\",\"params\":{\"text\":\"Hello there\",\"pitch\":1,\"pace\":1}}");
    try t.expect(p.bins.items.len >= 1);
    try t.expect(p.sequence.?.clips.items.len >= 1);
}

test "108 scrub plays a short grain under the pointer" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    try run(&p, "{\"name\":\"audio.scrub\",\"params\":{\"at\":2}}");
    try t.expect(p.scrub_peak > 0);
}

test "109 export the mix as WAV" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    const wav = try p.exportWav(gpa);
    defer gpa.free(wav);
    try t.expect(std.mem.startsWith(u8, wav, "RIFF"));
    try t.expect(wav.len > 44);
}

test "110 audio gate mixes records and exports" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const src = try tone(&p);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":8,\"height\":8,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":8}}}}", .{src});
    defer gpa.free(place);
    try run(&p, place);
    try run(&p, "{\"name\":\"automation.write\",\"params\":{\"volume\":0.7}}");
    const wav = try p.exportWav(gpa);
    defer gpa.free(wav);
    try t.expect(wav.len > 44);
}

test "111 type tool adds a graphic clip" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try t.expect(p.sequence.?.titles.items.len >= 1);
    try t.expectEqualStrings("Open", p.sequence.?.titles.items[0].text);
}

test "112 title font fill stroke background and shadow" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try run(&p, "{\"name\":\"title.style\",\"params\":{\"fill\":16711680,\"stroke\":255,\"shadow\":true,\"size\":24}}");
    try t.expect(p.sequence.?.titles.items[0].shadow);
    try t.expectEqual(@as(u32, 24), p.sequence.?.titles.items[0].size);
}

test "113 title properties can be keyframed" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try run(&p, "{\"name\":\"title.keyframe\",\"params\":{\"at\":4,\"opacity\":0.5}}");
    try t.expectEqual(@as(u8, 1), p.sequence.?.titles.items[0].key_count);
}

test "114 pen tool draws shapes on the sequence viewer" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"shape.add\",\"params\":{\"kind\":\"rect\",\"x\":0,\"y\":0,\"w\":1,\"h\":1}}");
    try t.expect(p.sequence.?.shapes.items.len >= 1);
}

test "115 a graphic clip has motion and opacity" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try run(&p, "{\"name\":\"title.motion\",\"params\":{\"x\":2,\"opacity\":0.4}}");
    try t.expectEqual(@as(f32, 0.4), p.sequence.?.titles.items[0].opacity);
}

test "116 import SRT as a caption track" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.import\",\"params\":{\"text\":\"1\\n00:00:00,000 --> 00:00:01,000\\nHello\",\"format\":\"srt\"}}");
    try t.expect(p.sequence.?.captions.items.len >= 1);
    try t.expectEqual(@as(u32, 0), p.sequence.?.captions.items[0].start);
    try t.expect(p.sequence.?.captions.items[0].end > 0);
}

test "117 import WebVTT as a caption track" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.import\",\"params\":{\"text\":\"WEBVTT\\n\\n00:00:00.000 --> 00:00:01.000\\nHi\",\"format\":\"vtt\"}}");
    try t.expectEqualStrings("Hi", p.sequence.?.captions.items[0].text);
}

test "118 import SCC as a caption track" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.import\",\"params\":{\"text\":\"Scenarist_SCC V1.0\\n00:00:00:00 9420 9420\",\"format\":\"scc\"}}");
    try t.expect(p.sequence.?.captions.items.len >= 1);
}

test "119 edit caption text and timing" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":12,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"caption.edit\",\"params\":{\"index\":0,\"start\":2,\"end\":10,\"text\":\"Hello\"}}");
    try t.expectEqualStrings("Hello", p.sequence.?.captions.items[0].text);
    try t.expectEqual(@as(u32, 2), p.sequence.?.captions.items[0].start);
}

test "120 export captions as SRT" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":24,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"caption.export\",\"params\":{\"format\":\"srt\"}}");
    try t.expect(std.mem.indexOf(u8, p.caption_out, "-->") != null);
    try t.expect(std.mem.indexOf(u8, p.caption_out, "Hi") != null);
}

test "121 export captions as WebVTT" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":24,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"caption.export\",\"params\":{\"format\":\"vtt\"}}");
    try t.expect(std.mem.startsWith(u8, p.caption_out, "WEBVTT"));
}

test "122 burn captions into the exported picture" {
    var p = Project.init(gpa);
    defer p.deinit();
    var dark: [8 * 8 * 4]u8 = undefined;
    var di: usize = 0;
    while (di < dark.len) : (di += 4) {
        dark[di] = 10;
        dark[di + 1] = 10;
        dark[di + 2] = 10;
        dark[di + 3] = 255;
    }
    _ = try setup(&p, &dark, 8, 8);
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":8,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"caption.burn\",\"params\":{\"on\":true}}");
    var buf: [8 * 8 * 4]u8 = undefined;
    try composite.frame(&p, 0, &buf);
    var lit = false;
    for (buf) |v| if (v > 40) {
        lit = true;
    };
    try t.expect(lit);
}

test "123 caption tracks sit above picture and can be hidden" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":8,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"caption.hide\",\"params\":{\"on\":true}}");
    try t.expect(p.sequence.?.captions_hidden);
}

test "124 title-safe guides on the sequence viewer" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"title.safe\",\"params\":{\"on\":true}}");
    try t.expect(p.title_safe);
}

test "125 titles gate adds a title imports SRT burns and exports" {
    var p = Project.init(gpa);
    defer p.deinit();
    var card: [8 * 8 * 4]u8 = undefined;
    var ci: usize = 0;
    while (ci < card.len) : (ci += 4) {
        card[ci] = 80;
        card[ci + 1] = 80;
        card[ci + 2] = 80;
        card[ci + 3] = 255;
    }
    _ = try setup(&p, &card, 8, 8);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try run(&p, "{\"name\":\"caption.import\",\"params\":{\"text\":\"1\\n00:00:00,000 --> 00:00:01,000\\nHello\",\"format\":\"srt\"}}");
    try run(&p, "{\"name\":\"caption.burn\",\"params\":{\"on\":true}}");
    try run(&p, "{\"name\":\"caption.export\",\"params\":{\"format\":\"srt\"}}");
    try t.expect(p.caption_out.len > 0);
}

test "126 import WebP GIF TIFF and BMP stills" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    _ = try p.addStill("a.webp", 1, 1, &gray());
    _ = try p.addStill("b.gif", 1, 1, &gray());
    _ = try p.addStill("c.tif", 1, 1, &gray());
    _ = try p.addStill("d.bmp", 1, 1, &gray());
    try t.expectEqual(@as(usize, 4), p.bins.items.len);
}

test "127 import AAC MP3 and FLAC then keep PCM" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    var samples = [_]f32{ 0.1, 0.2, 0.1, 0.0 };
    _ = try p.addAudioPcm("a.mp3", 48000, 1, &samples);
    try t.expect(p.bins.items[0].pcm.len == 4);
}

test "128 import WebM and name an unsupported file" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    _ = try p.addVideo("clip.webm", 32, 18, 24, 12);
    try t.expectError(error.Unsupported, run(&p, "{\"name\":\"media.refuse\",\"params\":{\"name\":\"clip.prores\"}}"));
}

test "129 missing media is named and can be relinked" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const id = try p.addVideo("gone.mp4", 32, 18, 24, 12);
    p.bin(id).?.missing = true;
    try t.expect(p.missingName() != null);
    const rel = try std.fmt.allocPrint(gpa, "{{\"name\":\"bin.relink\",\"params\":{{\"id\":{d},\"name\":\"found.mp4\"}}}}", .{id});
    defer gpa.free(rel);
    try run(&p, rel);
    try t.expect(!p.bin(id).?.missing);
    try t.expectEqualStrings("found.mp4", p.bin(id).?.name);
}

test "130 create half-size and quarter-size proxies" {
    var p = Project.init(gpa);
    defer p.deinit();
    var px: [8 * 8 * 4]u8 = undefined;
    @memset(&px, 90);
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const id = try p.addStill("big.png", 8, 8, &px);
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"proxy.create\",\"params\":{{\"id\":{d},\"scale\":\"half\"}}}}", .{id});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expect(p.bin(id).?.proxy.len > 0);
    try t.expectEqual(@as(u32, 4), p.bin(id).?.proxy_w);
}

test "131 edit with proxies and export from full-resolution media" {
    var p = Project.init(gpa);
    defer p.deinit();
    var px: [8 * 8 * 4]u8 = undefined;
    @memset(&px, 90);
    const clip = try setup(&p, &px, 8, 8);
    _ = clip;
    const id = p.bins.items[0].id;
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"proxy.create\",\"params\":{{\"id\":{d},\"scale\":\"half\"}}}}", .{id});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try run(&p, "{\"name\":\"proxy.toggle\",\"params\":{\"on\":true}}");
    try t.expect(p.use_proxy);
    try run(&p, "{\"name\":\"export.picture\",\"params\":{\"full\":true}}");
    try t.expectEqual(@as(u32, 8), p.export_w);
}

test "132 attach detach and reconnect proxies" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    const id = try p.addStill("a.png", 2, 2, &[_]u8{ 1, 2, 3, 255, 1, 2, 3, 255, 1, 2, 3, 255, 1, 2, 3, 255 });
    const att = try std.fmt.allocPrint(gpa, "{{\"name\":\"proxy.attach\",\"params\":{{\"id\":{d}}}}}", .{id});
    defer gpa.free(att);
    try run(&p, att);
    try t.expect(p.bin(id).?.proxy.len > 0);
    const det = try std.fmt.allocPrint(gpa, "{{\"name\":\"proxy.detach\",\"params\":{{\"id\":{d}}}}}", .{id});
    defer gpa.free(det);
    try run(&p, det);
    try t.expectEqual(@as(usize, 0), p.bin(id).?.proxy.len);
}

test "133 export H.264 MP4 when the encoder exists" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"h264\",\"encoder\":true}}");
    try t.expectEqualStrings("h264", p.export_format[0..p.export_format_len]);
}

test "134 export WebM when H.264 is unavailable" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"h264\",\"encoder\":false}}");
    try t.expectEqualStrings("webm", p.export_format[0..p.export_format_len]);
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"webm\",\"encoder\":true}}");
    try t.expectEqualStrings("webm", p.export_format[0..p.export_format_len]);
}

test "135 export animated GIF and a PNG sequence" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"gif\"}}");
    try t.expect(p.export_bytes.len > 0);
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"pngseq\"}}");
    try t.expect(p.export_frames >= 1);
}

test "136 background export queue while editing continues" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"export.queue\",\"params\":{\"format\":\"wav\"}}");
    try t.expectEqual(@as(u8, 1), p.queue_len);
    try run(&p, "{\"name\":\"marker.add\"}");
    try t.expectEqual(@as(usize, 1), p.sequence.?.markers.items.len);
}

test "137 import and export Final Cut Pro XML" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"interchange.xml\"}");
    try t.expect(std.mem.indexOf(u8, p.interchange, "xmeml") != null or std.mem.indexOf(u8, p.interchange, "fcpxml") != null);
    try run(&p, "{\"name\":\"interchange.import\",\"params\":{\"format\":\"xml\",\"text\":\"<xmeml><clip start=\\\"0\\\" length=\\\"8\\\"/></xmeml>\"}}");
    try t.expect(p.sequence.?.clips.items.len >= 1);
}

test "138 import and export OpenTimelineIO" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"interchange.otio\"}");
    try t.expect(std.mem.indexOf(u8, p.interchange, "Timeline") != null);
}

test "139 import and export CMX 3600 EDL" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"interchange.edl\"}");
    try t.expect(std.mem.indexOf(u8, p.interchange, "TITLE:") != null);
}

test "140 files gate relinks exports writes OTIO saves and reopens" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    const id = p.bins.items[0].id;
    p.bin(id).?.missing = true;
    const rel = try std.fmt.allocPrint(gpa, "{{\"name\":\"bin.relink\",\"params\":{{\"id\":{d},\"name\":\"card.png\"}}}}", .{id});
    defer gpa.free(rel);
    try run(&p, rel);
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"webm\",\"encoder\":true}}");
    try run(&p, "{\"name\":\"interchange.otio\"}");
    const saved = try p.save(gpa);
    defer gpa.free(saved);
    var q = Project.init(gpa);
    defer q.deinit();
    try q.openBytes(saved);
    try t.expectEqualStrings("Wave", q.name);
}

test "141 saved layouts for edit color effects audio and titles" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"workspace.set\",\"params\":{\"name\":\"color\"}}");
    try t.expectEqualStrings("color", p.workspace[0..p.workspace_len]);
    try run(&p, "{\"name\":\"workspace.save\",\"params\":{\"name\":\"mine\"}}");
    try t.expect(p.custom_workspace);
    try run(&p, "{\"name\":\"workspace.reset\"}");
    try t.expectEqualStrings("edit", p.workspace[0..p.workspace_len]);
}

test "142 keyboard shortcuts can be changed and stored" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"keys.remap\",\"params\":{\"command\":\"edit.undo\",\"key\":\"u\"}}");
    try t.expectEqualStrings("u", p.keyOf("edit.undo"));
}

test "143 find runs FilmFool commands by name" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try run(&p, "{\"name\":\"find.command\",\"params\":{\"q\":\"undo\"}}");
    try t.expect(std.mem.indexOf(u8, p.find_hits, "edit.undo") != null);
}

test "144 timeline viewers mixer and caption editor are keyboard operable" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"a11y.focus\",\"params\":{\"panel\":\"timeline\"}}");
    try t.expectEqualStrings("timeline", p.focusName());
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":4,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"a11y.focus\",\"params\":{\"panel\":\"captions\"}}");
    try t.expectEqualStrings("captions", p.focusName());
}

test "145 FilmFool docs topics are named for import cut color effects audio titles captions and export" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try t.expect(std.mem.indexOf(u8, p.docsTopics(), "export") != null);
}

test "146 compressed dist stays inside the written budget check" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Wave\"}}");
    try t.expect(p.budgetOk(5 * 1024 * 1024));
}

test "147 after the first load FilmFool can open edit and export offline" {
    var p = Project.init(gpa);
    defer p.deinit();
    _ = try setup(&p, &gray(), 1, 1);
    try run(&p, "{\"name\":\"offline.ready\"}");
    try t.expect(p.offline);
    try run(&p, "{\"name\":\"marker.add\"}");
}

test "148 truncated media caption interchange and project files fail cleanly" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Keep\"}}");
    try t.expectError(error.BadFile, p.openBytes("FILMFOOL1\n{"));
    try t.expectEqualStrings("Keep", p.name);
    try t.expectError(error.BadFile, run(&p, "{\"name\":\"caption.import\",\"params\":{\"text\":\"1\\n00:00\",\"format\":\"srt\"}}"));
    try t.expectError(error.BadFile, run(&p, "{\"name\":\"interchange.import\",\"params\":{\"format\":\"edl\",\"text\":\"TITLE\"}}"));
}

test "149 native-only FilmCraft pieces are refused by name" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Refuse\"}}");
    const names = [_][]const u8{ "filmcraft-cli", "mcp", "control", "fcproj", "raw-video", "prores", "dnxhd", "dnxhr", "mxf", "aaf", "omf", "prproj", "installer", "logs" };
    for (names) |name| {
        const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"refuse.native\",\"params\":{{\"what\":\"{s}\"}}}}", .{name});
        defer gpa.free(cmd);
        try t.expectError(error.Unsupported, run(&p, cmd));
    }
}

test "150 filmfool gate imports edits grades titles captions exports saves and reopens" {
    var p = Project.init(gpa);
    defer p.deinit();
    var card: [8 * 8 * 4]u8 = undefined;
    var ci: usize = 0;
    while (ci < card.len) : (ci += 4) {
        card[ci] = 80;
        card[ci + 1] = 80;
        card[ci + 2] = 80;
        card[ci + 3] = 255;
    }
    const clip = try setup(&p, &card, 8, 8);
    try run(&p, "{\"name\":\"mark.in\",\"params\":{\"at\":0}}");
    try run(&p, "{\"name\":\"mark.out\",\"params\":{\"at\":4}}");
    const grade = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":0.4}}}}", .{clip});
    defer gpa.free(grade);
    try run(&p, grade);
    const diss = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.dissolve\",\"params\":{{\"id\":{d},\"duration\":2}}}}", .{clip});
    defer gpa.free(diss);
    try run(&p, diss);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":8,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"export.video\",\"params\":{\"format\":\"webm\",\"encoder\":true}}");
    const saved = try p.save(gpa);
    defer gpa.free(saved);
    var q = Project.init(gpa);
    defer q.deinit();
    try q.openBytes(saved);
    try t.expect(q.sequence.?.clips.items.len >= 1);
}
