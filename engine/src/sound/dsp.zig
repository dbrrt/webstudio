//! Built-in processors and a small instrument voice. Names describe what they do.
const std = @import("std");

pub const Plugin = enum { gain, tone, squeeze, echo, room };

pub const Insert = struct {
    kind: Plugin,
    a: f32 = 0,
    b: f32 = 0.5,
    c: f32 = 0.3,
    delay: [4800]f32 = @splat(0),
    at: usize = 0,
    env: f32 = 0,
    lp: f32 = 0,

    pub fn reset(self: *Insert) void {
        self.delay = @splat(0);
        self.at = 0;
        self.env = 0;
        self.lp = 0;
    }

    pub fn process(self: *Insert, left: *f32, right: *f32) void {
        switch (self.kind) {
            .gain => {
                const g = db(self.a);
                left.* *= g;
                right.* *= g;
            },
            .tone => {
                const low = db(self.a);
                const mid = db(self.b * 24 - 12);
                const high = db(self.c * 24 - 12);
                inline for (.{ left, right }) |ch| {
                    self.lp += 0.08 * (ch.* - self.lp);
                    const lows = self.lp;
                    const highs = ch.* - self.lp;
                    ch.* = lows * low + (ch.* - lows - highs) * mid + highs * high;
                }
            },
            .squeeze => {
                const peak = @max(@abs(left.*), @abs(right.*));
                const follow: f32 = if (peak > self.env) 0.2 else 0.02;
                self.env += (peak - self.env) * follow;
                const thresh = 0.1 + self.b * 0.8;
                const ratio = 1 + self.c * 11;
                var g: f32 = 1;
                if (self.env > thresh) g = thresh / self.env + (1 - thresh / self.env) / ratio;
                const makeup = db(self.a);
                left.* *= g * makeup;
                right.* *= g * makeup;
            },
            .echo => {
                const time = 200 + @as(usize, @intFromFloat(self.a * 4000));
                const tap = (self.at + self.delay.len - @min(time, self.delay.len - 1)) % self.delay.len;
                const delayed = self.delay[tap];
                const mix = std.math.clamp(self.b, 0, 1);
                const fb = std.math.clamp(self.c, 0, 0.9);
                const mono = (left.* + right.*) * 0.5;
                self.delay[self.at] = mono + delayed * fb;
                self.at = (self.at + 1) % self.delay.len;
                left.* = left.* * (1 - mix) + delayed * mix;
                right.* = right.* * (1 - mix) + delayed * mix;
            },
            .room => {
                const time = 800 + @as(usize, @intFromFloat(self.a * 3000));
                const tap = (self.at + self.delay.len - @min(time, self.delay.len - 1)) % self.delay.len;
                const delayed = self.delay[tap];
                const mix = std.math.clamp(self.b, 0, 1);
                const mono = (left.* + right.*) * 0.5;
                self.delay[self.at] = mono + delayed * 0.55;
                self.at = (self.at + 1) % self.delay.len;
                left.* = left.* * (1 - mix) + delayed * mix;
                right.* = right.* * (1 - mix) + delayed * mix * 0.9;
            },
        }
    }
};

pub fn db(v: f32) f32 {
    return std.math.pow(f32, 10, v / 20);
}

pub fn panGains(pan: f32) [2]f32 {
    const p = std.math.clamp(pan, -1, 1);
    const angle = (p + 1) * std.math.pi / 4;
    return .{ @cos(angle), @sin(angle) };
}

pub fn midiHz(pitch: u8) f32 {
    return 440 * std.math.pow(f32, 2, (@as(f32, @floatFromInt(pitch)) - 69) / 12);
}

/// A short envelope around a sine, enough to hear a note on an instrument track.
pub fn voice(pitch: u8, velocity: u8, t: u64, length: u64) f32 {
    if (t >= length) return 0;
    const hz = midiHz(pitch);
    const phase = @as(f32, @floatFromInt(t)) * hz / 48000;
    const wave = @sin(phase * std.math.tau);
    const attack: u64 = 240;
    const release: u64 = 2400;
    var env: f32 = 1;
    if (t < attack) env = @as(f32, @floatFromInt(t)) / @as(f32, @floatFromInt(attack));
    if (length > release and t + release > length) env *= @as(f32, @floatFromInt(length - t)) / @as(f32, @floatFromInt(release));
    return wave * env * (@as(f32, @floatFromInt(velocity)) / 127) * 0.25;
}
