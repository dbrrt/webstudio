//! Mixes one block of a session to stereo interleaved samples.
const std = @import("std");
const Session = @import("session.zig").Session;
const dsp = @import("dsp.zig");

pub fn render(s: *Session, pos: u64, frames: usize, out: []f32) void {
    @memset(out[0 .. frames * 2], 0);
    var any_solo = false;
    for (s.tracks.items) |tr| if (tr.solo) {
        any_solo = true;
        break;
    };
    for (s.tracks.items) |*tr| {
        if (tr.mute or (any_solo and !tr.solo)) continue;
        const gain = dsp.db(tr.volume);
        const pan = dsp.panGains(tr.pan);
        for (0..frames) |i| {
            const t = pos + i;
            var left: f32 = 0;
            var right: f32 = 0;
            if (tr.kind == .audio) sampleClips(s, tr.id, t, &left, &right) else sampleNotes(s, tr.id, t, &left, &right);
            for (&tr.inserts) |*slot| if (slot.*) |*ins| ins.process(&left, &right);
            out[i * 2] += left * gain * pan[0];
            out[i * 2 + 1] += right * gain * pan[1];
        }
    }
    for (out[0 .. frames * 2]) |*v| v.* = std.math.clamp(v.*, -1, 1);
}

fn sampleClips(s: *Session, track_id: u32, t: u64, left: *f32, right: *f32) void {
    for (s.clips.items) |c| {
        if (c.track != track_id or t < c.start or t >= c.start + c.length) continue;
        const src = s.source(c.source) catch continue;
        const frame = c.offset + (t - c.start);
        const frames = src.samples.len / src.channels;
        if (frame >= frames) continue;
        // Sources that are not at the session rate are stepped by the rate ratio.
        const at: usize = @intCast(if (src.rate == s.rate) frame else frame * src.rate / s.rate);
        if (at >= frames) continue;
        if (src.channels == 1) {
            const v = src.samples[at] * c.gain;
            left.* += v;
            right.* += v;
        } else {
            left.* += src.samples[at * src.channels] * c.gain;
            right.* += src.samples[at * src.channels + 1] * c.gain;
        }
    }
}

fn sampleNotes(s: *Session, track_id: u32, t: u64, left: *f32, right: *f32) void {
    for (s.notes.items) |n| {
        if (n.track != track_id or t < n.start or t >= n.start + n.length) continue;
        const v = dsp.voice(n.pitch, n.velocity, t - n.start, n.length);
        left.* += v;
        right.* += v;
    }
}
