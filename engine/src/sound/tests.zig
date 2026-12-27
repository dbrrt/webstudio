const std = @import("std");
const t = std.testing;
const gpa = t.allocator;
const wav = @import("wav.zig");
const Session = @import("session.zig").Session;
const commands = @import("commands.zig");
const mix = @import("mix.zig");

fn tone(gpa_: std.mem.Allocator, frames: usize, hz: f32) ![]u8 {
    const samples = try gpa_.alloc(f32, frames);
    defer gpa_.free(samples);
    for (samples, 0..) |*s, i| s.* = 0.4 * @sin(@as(f32, @floatFromInt(i)) * hz * std.math.tau / 48000);
    return wav.write(gpa_, samples, 1, 48000);
}

fn run(s: *Session, json: []const u8) !void {
    try commands.run(s, json);
}

test "a WAV file round-trips its samples" {
    const bytes = try tone(gpa, 480, 440);
    defer gpa.free(bytes);
    var decoded = try wav.read(gpa, bytes);
    defer decoded.deinit(gpa);
    try t.expectEqual(@as(u32, 48000), decoded.rate);
    try t.expectEqual(@as(u16, 1), decoded.channels);
    try t.expectEqual(@as(usize, 480), decoded.samples.len);
    try t.expect(decoded.samples[10] != 0);
    const again = try wav.write(gpa, decoded.samples, decoded.channels, decoded.rate);
    defer gpa.free(again);
    var back = try wav.read(gpa, again);
    defer back.deinit(gpa);
    try t.expectEqual(decoded.samples.len, back.samples.len);
    try t.expectApproxEqAbs(decoded.samples[20], back.samples[20], 0.001);
}

test "a damaged WAV file is refused" {
    try t.expectError(error.BadFile, wav.read(gpa, "RIFF"));
    try t.expectError(error.BadFile, wav.read(gpa, "not a wav file at all"));
}

test "a clip on a track is heard in the mix, and mute silences it" {
    var s = Session.init(gpa);
    defer s.deinit();
    try run(&s, "{\"name\":\"session.new\",\"params\":{\"name\":\"Test\"}}");
    try run(&s, "{\"name\":\"track.add\",\"params\":{\"kind\":\"audio\",\"name\":\"Tone\"}}");
    const bytes = try tone(gpa, 4800, 440);
    defer gpa.free(bytes);
    const source = try s.addWav(bytes, "tone.wav");
    const add = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.add\",\"params\":{{\"track\":1,\"source\":{d},\"start\":0}}}}", .{source});
    defer gpa.free(add);
    try commands.run(&s, add);
    var out: [256]f32 = undefined;
    mix.render(&s, 0, 128, &out);
    var peak: f32 = 0;
    for (out) |v| peak = @max(peak, @abs(v));
    try t.expect(peak > 0.05);
    try run(&s, "{\"name\":\"track.set\",\"params\":{\"id\":1,\"mute\":true}}");
    mix.render(&s, 0, 128, &out);
    peak = 0;
    for (out) |v| peak = @max(peak, @abs(v));
    try t.expect(peak < 0.0001);
}

test "bounce writes a WAV of the mix, and undo takes the last edit back" {
    var s = Session.init(gpa);
    defer s.deinit();
    try run(&s, "{\"name\":\"session.new\",\"params\":{\"name\":\"Bounce\"}}");
    try run(&s, "{\"name\":\"track.add\",\"params\":{\"kind\":\"audio\",\"name\":\"Tone\"}}");
    const bytes = try tone(gpa, 2400, 330);
    defer gpa.free(bytes);
    const source = try s.addWav(bytes, "tone.wav");
    const add = try std.fmt.allocPrint(gpa, "{{\"name\":\"clip.add\",\"params\":{{\"track\":1,\"source\":{d},\"start\":0}}}}", .{source});
    defer gpa.free(add);
    try commands.run(&s, add);
    const bounced = try s.bounce(gpa);
    defer gpa.free(bounced);
    var decoded = try wav.read(gpa, bounced);
    defer decoded.deinit(gpa);
    try t.expect(decoded.samples.len >= 2400);
    var peak: f32 = 0;
    for (decoded.samples) |v| peak = @max(peak, @abs(v));
    try t.expect(peak > 0.05);
    try run(&s, "{\"name\":\"edit.undo\",\"params\":{}}");
    try t.expectEqual(@as(usize, 0), s.clips.items.len);
}

test "an instrument track plays a MIDI note" {
    var s = Session.init(gpa);
    defer s.deinit();
    try run(&s, "{\"name\":\"session.new\",\"params\":{\"name\":\"Midi\"}}");
    try run(&s, "{\"name\":\"track.add\",\"params\":{\"kind\":\"instrument\",\"name\":\"Keys\"}}");
    try run(&s, "{\"name\":\"note.add\",\"params\":{\"track\":1,\"pitch\":69,\"start\":0,\"length\":24000,\"velocity\":100}}");
    var out: [256]f32 = undefined;
    mix.render(&s, 0, 128, &out);
    var peak: f32 = 0;
    for (out) |v| peak = @max(peak, @abs(v));
    try t.expect(peak > 0.02);
}

test "the demo song has tracks and sound" {
    var s = Session.init(gpa);
    defer s.deinit();
    try run(&s, "{\"name\":\"session.demo\",\"params\":{}}");
    try t.expect(s.tracks.items.len >= 3);
    var out: [512]f32 = undefined;
    mix.render(&s, 0, 256, &out);
    var peak: f32 = 0;
    for (out) |v| peak = @max(peak, @abs(v));
    try t.expect(peak > 0.02);
}
