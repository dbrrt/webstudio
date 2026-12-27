//! A short song whose sounds are synthesised here, so the session needs no outside samples.
const std = @import("std");
const Session = @import("session.zig").Session;
const wav = @import("wav.zig");

pub fn load(s: *Session) !void {
    try s.reset("Demo");
    const kick = try drum(s.gpa, 0.18, 80, 0.9);
    defer s.gpa.free(kick);
    const hat = try noise(s.gpa, 0.06, 0.25);
    defer s.gpa.free(hat);
    const bass = try tone(s.gpa, 0.28, 110, 0.35);
    defer s.gpa.free(bass);
    const kick_id = try s.addWav(kick, "Kick");
    const hat_id = try s.addWav(hat, "Hat");
    const bass_id = try s.addWav(bass, "Bass");
    const drums = try s.addTrack(.audio, "Drums");
    const hats = try s.addTrack(.audio, "Hats");
    const bass_tr = try s.addTrack(.audio, "Bass");
    const keys = try s.addTrack(.instrument, "Keys");
    const beat: u64 = 12000;
    for (0..8) |i| {
        _ = try s.addClip(drums, kick_id, i * beat);
        _ = try s.addClip(hats, hat_id, i * beat + beat / 2);
        _ = try s.addClip(bass_tr, bass_id, i * beat);
    }
    const melody = [_]u8{ 69, 72, 76, 72, 69, 67, 64, 67 };
    for (melody, 0..) |pitch, i| {
        try s.notes.append(s.gpa, .{
            .id = s.id(),
            .track = keys,
            .pitch = pitch,
            .start = i * beat,
            .length = beat - 800,
            .velocity = 96,
        });
    }
}

fn tone(gpa: std.mem.Allocator, seconds: f32, hz: f32, amp: f32) ![]u8 {
    const frames: usize = @intFromFloat(seconds * 48000);
    const samples = try gpa.alloc(f32, frames);
    defer gpa.free(samples);
    for (samples, 0..) |*v, i| {
        const t = @as(f32, @floatFromInt(i)) / 48000;
        const env = @exp(-t * 6);
        v.* = amp * env * @sin(t * hz * std.math.tau);
    }
    return wav.write(gpa, samples, 1, 48000);
}

fn drum(gpa: std.mem.Allocator, seconds: f32, hz: f32, amp: f32) ![]u8 {
    const frames: usize = @intFromFloat(seconds * 48000);
    const samples = try gpa.alloc(f32, frames);
    defer gpa.free(samples);
    for (samples, 0..) |*v, i| {
        const t = @as(f32, @floatFromInt(i)) / 48000;
        const env = @exp(-t * 18);
        const drop = hz * (1 + 3 * @exp(-t * 30));
        v.* = amp * env * @sin(t * drop * std.math.tau);
    }
    return wav.write(gpa, samples, 1, 48000);
}

fn noise(gpa: std.mem.Allocator, seconds: f32, amp: f32) ![]u8 {
    const frames: usize = @intFromFloat(seconds * 48000);
    const samples = try gpa.alloc(f32, frames);
    defer gpa.free(samples);
    var seed: u32 = 1;
    for (samples, 0..) |*v, i| {
        seed = seed *% 1664525 +% 1013904223;
        const n = @as(f32, @floatFromInt(seed >> 16)) / 32768 - 1;
        const t = @as(f32, @floatFromInt(i)) / 48000;
        v.* = amp * n * @exp(-t * 40);
    }
    return wav.write(gpa, samples, 1, 48000);
}
