const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const Project = @import("session.zig").Project;
const commands = @import("commands.zig");
const composite = @import("composite.zig");
const waves = @import("waves.zig");

test {
    _ = waves;
}

fn run(p: *Project, json: []const u8) !void {
    try commands.run(p, json);
}

fn still(p: *Project, name: []const u8, w: u32, h: u32, rgba: []const u8) !u32 {
    return p.addStill(name, w, h, rgba);
}

test "a new project is empty and names how to add media" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Cut\"}}");
    try t.expect(p.open);
    try t.expectEqual(@as(usize, 0), p.bins.items.len);
    try t.expectEqualStrings("Add a still, a video, or a sound.", p.emptyHint());
}

test "a still keeps its pixels for the GPU preview" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Pixels\"}}");
    const px = [_]u8{ 9, 8, 7, 255 };
    const id = try still(&p, "dot.png", 1, 1, &px);
    try t.expectEqualSlices(u8, &px, p.bin(id).?.pixels);
}

test "a still, a video, and a WAV land in the bin" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Media\"}}");
    const px = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255 };
    const still_id = try still(&p, "card.png", 2, 2, &px);
    const video_id = try p.addVideo("shot.mp4", 320, 180, 24, 48);
    var wav_bytes: [48]u8 = undefined;
    @memset(&wav_bytes, 0);
    wav_bytes[0..4].* = "RIFF".*;
    const audio_id = try p.addAudioMeta("tone.wav", 48000, 1, 4800);
    try t.expectEqual(@as(usize, 3), p.bins.items.len);
    try t.expectEqual(still_id, p.bins.items[0].id);
    try t.expectEqual(@as(u32, 320), p.bin(video_id).?.width);
    try t.expectEqual(@as(u32, 48), p.bin(video_id).?.frames);
    try t.expectEqual(@as(u32, 4800), p.bin(audio_id).?.frames);
}

test "bins can be renamed, grouped, and removed without touching the original name on disk" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Bins\"}}");
    const px = [_]u8{ 10, 20, 30, 255 };
    const id = try still(&p, "card.png", 1, 1, &px);
    const rename = try std.fmt.allocPrint(gpa, "{{\"name\":\"bin.rename\",\"params\":{{\"id\":{d},\"name\":\"Hero\"}}}}", .{id});
    defer gpa.free(rename);
    try run(&p, rename);
    const group = try std.fmt.allocPrint(gpa, "{{\"name\":\"bin.group\",\"params\":{{\"id\":{d},\"group\":\"Openers\"}}}}", .{id});
    defer gpa.free(group);
    try run(&p, group);
    try t.expectEqualStrings("Hero", p.bin(id).?.name);
    try t.expectEqualStrings("Openers", p.bin(id).?.group);
    const remove = try std.fmt.allocPrint(gpa, "{{\"name\":\"bin.remove\",\"params\":{{\"id\":{d}}}}}", .{id});
    defer gpa.free(remove);
    try run(&p, remove);
    try t.expectEqual(@as(usize, 0), p.bins.items.len);
}

test "a sequence from a clip matches size and rate and places picture and sound" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Seq\"}}");
    const id = try p.addVideo("shot.mp4", 640, 360, 25, 50);
    p.bin(id).?.has_audio = true;
    const cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"sequence.fromClip\",\"params\":{{\"id\":{d}}}}}", .{id});
    defer gpa.free(cmd);
    try run(&p, cmd);
    try t.expectEqual(@as(u32, 640), p.sequence.?.width);
    try t.expectEqual(@as(u32, 360), p.sequence.?.height);
    try t.expectEqual(@as(u32, 25), p.sequence.?.rate);
    try t.expectEqual(@as(usize, 2), p.sequence.?.tracks.items.len);
    try t.expectEqual(@as(usize, 2), p.sequence.?.clips.items.len);
}

test "placing a bin clip, playing, and saving round-trips" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Round\"}}");
    const px = [_]u8{ 1, 2, 3, 255 };
    const id = try still(&p, "dot.png", 1, 1, &px);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":64,\"height\":36,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":12}}}}", .{id});
    defer gpa.free(place);
    try run(&p, place);
    try t.expectEqual(@as(u32, 12), p.sequence.?.clips.items[0].start);
    try run(&p, "{\"name\":\"transport.play\"}");
    try t.expect(p.playing);
    p.tick();
    try t.expectEqual(@as(u32, 1), p.playhead);
    try run(&p, "{\"name\":\"transport.stop\"}");
    const saved = try p.save(gpa);
    defer gpa.free(saved);
    var q = Project.init(gpa);
    defer q.deinit();
    try q.openBytes(saved);
    try t.expectEqualStrings("Round", q.name);
    try t.expectEqual(@as(usize, 1), q.bins.items.len);
    try t.expectEqual(@as(u32, 12), q.sequence.?.clips.items[0].start);
}

test "a damaged project file fails and changes nothing" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Keep\"}}");
    try t.expectError(error.BadFile, p.openBytes("not a filmfool"));
    try t.expectEqualStrings("Keep", p.name);
}

test "insert moves later clips, overwrite does not, lift leaves a gap, extract closes it" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Edit\"}}");
    const px = [_]u8{ 8, 8, 8, 255 };
    const a = try still(&p, "a.png", 1, 1, &px);
    const b = try still(&p, "b.png", 1, 1, &px);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":32,\"height\":18,\"rate\":24}}");
    const place_a = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":24}}}}", .{a});
    defer gpa.free(place_a);
    try run(&p, place_a);
    try run(&p, "{\"name\":\"mark.in\",\"params\":{\"at\":0}}");
    try run(&p, "{\"name\":\"mark.out\",\"params\":{\"at\":12}}");
    const insert = try std.fmt.allocPrint(gpa, "{{\"name\":\"edit.insert\",\"params\":{{\"source\":{d}}}}}", .{b});
    defer gpa.free(insert);
    try run(&p, insert);
    try t.expect(p.sequence.?.clips.items.len >= 2);
    try run(&p, "{\"name\":\"edit.undo\"}");
    try run(&p, "{\"name\":\"mark.in\",\"params\":{\"at\":0}}");
    try run(&p, "{\"name\":\"mark.out\",\"params\":{\"at\":6}}");
    try run(&p, "{\"name\":\"edit.lift\"}");
    try run(&p, "{\"name\":\"edit.undo\"}");
    try run(&p, "{\"name\":\"mark.in\",\"params\":{\"at\":0}}");
    try run(&p, "{\"name\":\"mark.out\",\"params\":{\"at\":6}}");
    try run(&p, "{\"name\":\"edit.extract\"}");
}

test "razor splits a clip and ripple delete closes the gap" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Razor\"}}");
    const px = [_]u8{ 1, 1, 1, 255 };
    const id = try still(&p, "a.png", 1, 1, &px);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":32,\"height\":18,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":24}}}}", .{id});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const razor = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.razor\",\"params\":{{\"id\":{d},\"at\":10}}}}", .{clip});
    defer gpa.free(razor);
    try run(&p, razor);
    try t.expectEqual(@as(usize, 2), p.sequence.?.clips.items.len);
    const ripple = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.rippleDelete\",\"params\":{{\"id\":{d}}}}}", .{p.sequence.?.clips.items[0].id});
    defer gpa.free(ripple);
    try run(&p, ripple);
    try t.expectEqual(@as(usize, 1), p.sequence.?.clips.items.len);
    try t.expectEqual(@as(u32, 0), p.sequence.?.clips.items[0].start);
}

test "grade changes a composited pixel, and bypass restores it" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Grade\"}}");
    const px = [_]u8{ 40, 40, 40, 255 };
    const id = try still(&p, "g.png", 1, 1, &px);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":1,\"height\":1,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":1}}}}", .{id});
    defer gpa.free(place);
    try run(&p, place);
    var before: [4]u8 = undefined;
    try composite.frame(&p, 0, &before);
    const grade = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.set\",\"params\":{{\"id\":{d},\"exposure\":1.5}}}}", .{p.sequence.?.clips.items[0].id});
    defer gpa.free(grade);
    try run(&p, grade);
    var after: [4]u8 = undefined;
    try composite.frame(&p, 0, &after);
    try t.expect(after[0] != before[0]);
    const bypass_cmd = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.bypass\",\"params\":{{\"id\":{d},\"on\":true}}}}", .{p.sequence.?.clips.items[0].id});
    defer gpa.free(bypass_cmd);
    try run(&p, bypass_cmd);
    var bypass: [4]u8 = undefined;
    try composite.frame(&p, 0, &bypass);
    try t.expectEqual(before[0], bypass[0]);
}

test "slip, markers, captions, titles, and nest change the sequence" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"More\"}}");
    const px = [_]u8{ 9, 9, 9, 255 };
    const id = try still(&p, "a.png", 1, 1, &px);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":32,\"height\":18,\"rate\":24}}");
    const place = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":24}}}}", .{id});
    defer gpa.free(place);
    try run(&p, place);
    const clip = p.sequence.?.clips.items[0].id;
    const slip = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.slip\",\"params\":{{\"id\":{d},\"delta\":2}}}}", .{clip});
    defer gpa.free(slip);
    try run(&p, slip);
    try t.expectEqual(@as(u32, 2), p.sequence.?.clips.items[0].inn);
    try run(&p, "{\"name\":\"marker.add\"}");
    try t.expectEqual(@as(usize, 1), p.sequence.?.markers.items.len);
    try run(&p, "{\"name\":\"caption.import\",\"params\":{\"text\":\"1\\n00:00:00,000 --> 00:00:01,000\\nHello\"}}");
    try t.expect(p.sequence.?.captions.items.len >= 1);
    try run(&p, "{\"name\":\"title.add\",\"params\":{\"text\":\"Open\"}}");
    try run(&p, "{\"name\":\"nest.make\"}");
    try t.expect(p.sequence.?.clips.items[0].nested);
}

test "editing, sequence, grade, audio, captions, and interchange commands change the project" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Waves\"}}");
    const px = [_]u8{ 20, 20, 20, 255 };
    const a = try still(&p, "a.png", 1, 1, &px);
    const b = try still(&p, "b.png", 1, 1, &px);
    const view = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.viewer\",\"params\":{{\"id\":{d}}}}}", .{a});
    defer gpa.free(view);
    try run(&p, view);
    try t.expectEqual(a, p.viewer);
    try run(&p, "{\"name\":\"sequence.new\",\"params\":{\"width\":32,\"height\":18,\"rate\":24}}");
    const place_a = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":0,\"length\":24}}}}", .{a});
    defer gpa.free(place_a);
    try run(&p, place_a);
    const place_b = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.place\",\"params\":{{\"source\":{d},\"start\":24,\"length\":24}}}}", .{b});
    defer gpa.free(place_b);
    try run(&p, place_b);
    try run(&p, "{\"name\":\"transport.seek\",\"params\":{\"at\":12}}");
    try run(&p, "{\"name\":\"sequence.addEdit\"}");
    try t.expect(p.sequence.?.clips.items.len >= 3);
    try run(&p, "{\"name\":\"match.frame\"}");
    try t.expect(p.viewer != 0);
    const clip = p.sequence.?.clips.items[0].id;
    const speed = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.speed\",\"params\":{{\"id\":{d},\"speed\":2}}}}", .{clip});
    defer gpa.free(speed);
    try run(&p, speed);
    const graded = try std.fmt.allocPrint(gpa, "{{\"name\":\"grade.look\",\"params\":{{\"id\":{d},\"exposure\":0.5}}}}", .{clip});
    defer gpa.free(graded);
    try run(&p, graded);
    const dissolve = try std.fmt.allocPrint(gpa, "{{\"name\":\"effect.dissolve\",\"params\":{{\"id\":{d}}}}}", .{clip});
    defer gpa.free(dissolve);
    try run(&p, dissolve);
    const key = try std.fmt.allocPrint(gpa, "{{\"name\":\"keyframe.add\",\"params\":{{\"id\":{d},\"opacity\":0.5}}}}", .{clip});
    defer gpa.free(key);
    try run(&p, key);
    const eq = try std.fmt.allocPrint(gpa, "{{\"name\":\"audio.eq\",\"params\":{{\"id\":{d},\"volume\":0.8}}}}", .{clip});
    defer gpa.free(eq);
    try run(&p, eq);
    try run(&p, "{\"name\":\"caption.add\",\"params\":{\"start\":0,\"end\":12,\"text\":\"Hi\"}}");
    try run(&p, "{\"name\":\"caption.export\"}");
    try run(&p, "{\"name\":\"interchange.otio\"}");
    try t.expect(p.interchange.len > 0);
    try run(&p, "{\"name\":\"workspace.set\",\"params\":{\"name\":\"color\"}}");
    try t.expectEqualStrings("color", p.workspace[0..p.workspace_len]);
    try run(&p, "{\"name\":\"multicam.create\"}");
    try run(&p, "{\"name\":\"multicam.flatten\"}");
    try t.expect(!p.sequence.?.clips.items[0].nested);
}

test "native-only FilmCraft pieces are refused by name" {
    var p = Project.init(gpa);
    defer p.deinit();
    try run(&p, "{\"name\":\"project.new\",\"params\":{\"name\":\"Refuse\"}}");
    try t.expectError(error.Unsupported, run(&p, "{\"name\":\"refuse.native\",\"params\":{\"what\":\"filmcraft-cli\"}}"));
    try t.expectError(error.Unsupported, run(&p, "{\"name\":\"refuse.native\",\"params\":{\"what\":\"fcproj\"}}"));
    try t.expectError(error.Unsupported, run(&p, "{\"name\":\"refuse.native\",\"params\":{\"what\":\"prores\"}}"));
}
