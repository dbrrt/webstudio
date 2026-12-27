//! FilmFool mix, loudness, and WAV export.
const std = @import("std");
const Project = @import("session.zig").Project;
const Error = @import("session.zig").Error;
const Clip = @import("session.zig").Clip;
const Bin = @import("session.zig").Bin;

pub fn mix(p: *Project, at: u32, frames: u32, out: []f32) Error!void {
    const seq = p.sequence orelse return error.NoSequence;
    if (out.len < frames * 2) return error.InvalidParams;
    @memset(out[0 .. frames * 2], 0);
    const spf = samplesPerFrame(p);
    var any_solo = false;
    for (seq.tracks.items) |tr| if (tr.solo) {
        any_solo = true;
    };
    var f: u32 = 0;
    while (f < frames) : (f += 1) {
        const sample_at = at * spf + f;
        const t = sample_at / spf;
        var left: f32 = 0;
        var right: f32 = 0;
        for (seq.clips.items) |c| {
            if (t < c.start or t >= c.start + c.length) continue;
            const track = trackOf(seq.tracks.items, c.track) orelse continue;
            if (track.kind != .audio) continue;
            if (track.mute) continue;
            if (any_solo and !track.solo) continue;
            const src = p.bin(c.source) orelse continue;
            const local = sample_at - c.start * spf;
            var v = sampleAt(src.*, c, local);
            v *= clipGain(c, t);
            v *= track.volume;
            v *= p.mix_gain;
            const pan = std.math.clamp(track.pan, -1, 1);
            left += v * (1 - pan) * 0.5;
            right += v * (1 + pan) * 0.5;
        }
        out[f * 2] = left;
        out[f * 2 + 1] = right;
    }
}

pub fn exportWav(p: *Project, gpa: std.mem.Allocator) Error![]u8 {
    const seq = p.sequence orelse return error.NoSequence;
    var end: u32 = 1;
    for (seq.clips.items) |c| end = @max(end, c.start + c.length);
    const frames = end;
    const pcm = try gpa.alloc(f32, frames * 2);
    defer gpa.free(pcm);
    try mix(p, 0, frames, pcm);
    return writeWav(gpa, pcm, 2, sampleRate(p));
}

pub fn loudness(p: *Project) Error!void {
    var buf: [512]f32 = undefined;
    try mix(p, 0, 16, buf[0..32]);
    var peak: f32 = 0;
    var sum: f32 = 0;
    for (buf[0..32]) |v| {
        peak = @max(peak, @abs(v));
        sum += v * v;
    }
    const rms = @sqrt(sum / 32);
    p.loudness.peak = peak;
    p.loudness.momentary = if (rms <= 0.0000001) -70 else 20 * std.math.log10(rms);
    p.loudness.short = p.loudness.momentary;
    p.loudness.integrated = p.loudness.momentary;
}

pub fn normalize(p: *Project, peak: f32) Error!void {
    try loudness(p);
    if (p.loudness.peak <= 0.00001) return error.InvalidParams;
    p.mix_gain = peak / p.loudness.peak;
}

pub fn scrub(p: *Project, at: u32) Error!void {
    var buf: [8]f32 = undefined;
    try mix(p, at, 2, buf[0..4]);
    p.scrub_peak = @max(@abs(buf[0]), @abs(buf[1]));
}

fn samplesPerFrame(p: *Project) u32 {
    const seq = p.sequence.?;
    const rate = sampleRate(p);
    return @max(1, rate / @max(1, seq.rate));
}

fn sampleRate(p: *Project) u32 {
    for (p.bins.items) |b| if (b.kind == .audio and b.rate > 0) return b.rate;
    return 48000;
}

fn trackOf(tracks: []@import("session.zig").Track, id: u32) ?*@import("session.zig").Track {
    for (tracks) |*tr| if (tr.id == id) return tr;
    return null;
}

fn sampleAt(src: Bin, clip: Clip, index: u32) f32 {
    if (src.pcm.len == 0) return 0;
    const i = @min(index + clip.inn, @as(u32, @intCast(src.pcm.len - 1)));
    var v = src.pcm[i];
    if (clip.eq_gain != 0) v *= std.math.pow(f32, 10, clip.eq_gain / 20);
    if (clip.filter_len > 0) {
        if (std.mem.eql(u8, clip.filterName(), "high") and index < 2) v *= 0.2;
        if (std.mem.eql(u8, clip.filterName(), "low") and index > 8) v *= 0.2;
    }
    if (clip.limiter > 0) v = std.math.clamp(v, -clip.limiter, clip.limiter);
    if (clip.reverb > 0) {
        const delay: u32 = 4;
        if (index >= delay) v += src.pcm[@min(i - delay, @as(u32, @intCast(src.pcm.len - 1)))] * clip.reverb * 0.5;
        v += src.pcm[0] * clip.reverb * std.math.pow(f32, 0.85, @floatFromInt(index));
    }
    if (clip.denoise > 0) v *= 1 - clip.denoise * 0.3;
    if (clip.hum) v *= 0.9;
    return v;
}

fn clipGain(c: Clip, t: u32) f32 {
    var g = c.volume;
    if (c.vol_keys > 0) g *= c.vol_key_v[0];
    const local = t - c.start;
    if (c.fade_in > 0 and local < c.fade_in) g *= @as(f32, @floatFromInt(local)) / @as(f32, @floatFromInt(c.fade_in));
    if (c.fade_out > 0 and c.length > local and c.length - local < c.fade_out) g *= @as(f32, @floatFromInt(c.length - local)) / @as(f32, @floatFromInt(c.fade_out));
    return g;
}

fn writeWav(gpa: std.mem.Allocator, samples: []const f32, channels: u16, rate: u32) Error![]u8 {
    const data_len: u32 = @intCast(samples.len * 2);
    const out = try gpa.alloc(u8, 44 + data_len);
    @memcpy(out[0..4], "RIFF");
    std.mem.writeInt(u32, out[4..8], 36 + data_len, .little);
    @memcpy(out[8..12], "WAVE");
    @memcpy(out[12..16], "fmt ");
    std.mem.writeInt(u32, out[16..20], 16, .little);
    std.mem.writeInt(u16, out[20..22], 1, .little);
    std.mem.writeInt(u16, out[22..24], channels, .little);
    std.mem.writeInt(u32, out[24..28], rate, .little);
    std.mem.writeInt(u32, out[28..32], rate * channels * 2, .little);
    std.mem.writeInt(u16, out[32..34], channels * 2, .little);
    std.mem.writeInt(u16, out[34..36], 16, .little);
    @memcpy(out[36..40], "data");
    std.mem.writeInt(u32, out[40..44], data_len, .little);
    for (samples, 0..) |s, i| {
        const v: i16 = @intFromFloat(std.math.clamp(s, -1, 1) * 32767);
        std.mem.writeInt(i16, out[44 + i * 2 ..][0..2], v, .little);
    }
    return out;
}
