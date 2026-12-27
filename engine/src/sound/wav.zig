//! WAV reader and writer for PCM and IEEE float files (public RIFF WAVE layout).
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ BadFile, Unsupported, OutOfMemory, TooLarge };

pub const Audio = struct {
    samples: []f32,
    channels: u16,
    rate: u32,

    pub fn deinit(self: *Audio, gpa: Allocator) void {
        gpa.free(self.samples);
        self.* = undefined;
    }
};

const max_frames = 48000 * 60 * 10;

pub fn read(gpa: Allocator, bytes: []const u8) Error!Audio {
    if (bytes.len < 12) return error.BadFile;
    if (!std.mem.eql(u8, bytes[0..4], "RIFF") or !std.mem.eql(u8, bytes[8..12], "WAVE")) return error.BadFile;
    var fmt_at: ?usize = null;
    var data_at: ?usize = null;
    var data_len: usize = 0;
    var i: usize = 12;
    while (i + 8 <= bytes.len) {
        const name = bytes[i .. i + 4];
        const size = std.mem.readInt(u32, bytes[i + 4 .. i + 8][0..4], .little);
        const start = i + 8;
        if (start + size > bytes.len) return error.BadFile;
        if (std.mem.eql(u8, name, "fmt ")) fmt_at = start;
        if (std.mem.eql(u8, name, "data")) {
            data_at = start;
            data_len = size;
        }
        i = start + size + (size & 1);
    }
    const fmt = fmt_at orelse return error.BadFile;
    const data = data_at orelse return error.BadFile;
    if (fmt + 16 > bytes.len) return error.BadFile;
    const format = std.mem.readInt(u16, bytes[fmt..][0..2], .little);
    const channels = std.mem.readInt(u16, bytes[fmt + 2 ..][0..2], .little);
    const rate = std.mem.readInt(u32, bytes[fmt + 4 ..][0..4], .little);
    const bits = std.mem.readInt(u16, bytes[fmt + 14 ..][0..2], .little);
    if (channels == 0 or channels > 2 or rate < 8000 or rate > 192000) return error.Unsupported;
    const width: usize = switch (bits) {
        8, 16, 24, 32 => bits / 8,
        else => return error.Unsupported,
    };
    if (format != 1 and !(format == 3 and bits == 32)) return error.Unsupported;
    if (data_len % (width * channels) != 0) return error.BadFile;
    const frames = data_len / (width * channels);
    if (frames > max_frames) return error.TooLarge;
    const samples = try gpa.alloc(f32, frames * channels);
    errdefer gpa.free(samples);
    const raw = bytes[data .. data + data_len];
    for (0..frames * channels) |n| {
        const at = n * width;
        samples[n] = switch (bits) {
            8 => (@as(f32, @floatFromInt(raw[at])) - 128) / 128,
            16 => @as(f32, @floatFromInt(std.mem.readInt(i16, raw[at..][0..2], .little))) / 32768,
            24 => blk: {
                var v: i32 = @as(i32, raw[at]) | (@as(i32, raw[at + 1]) << 8) | (@as(i32, raw[at + 2]) << 16);
                if (v & 0x800000 != 0) v |= ~@as(i32, 0xffffff);
                break :blk @as(f32, @floatFromInt(v)) / 8388608;
            },
            32 => if (format == 3)
                @as(f32, @bitCast(std.mem.readInt(u32, raw[at..][0..4], .little)))
            else
                @as(f32, @floatFromInt(std.mem.readInt(i32, raw[at..][0..4], .little))) / 2147483648,
            else => unreachable,
        };
    }
    return .{ .samples = samples, .channels = channels, .rate = rate };
}

/// Writes 16-bit PCM. Mono stays mono; anything else is written as stereo interleaved.
pub fn write(gpa: Allocator, samples: []const f32, channels: u16, rate: u32) Error![]u8 {
    const ch: u16 = if (channels == 1) 1 else 2;
    const frames = samples.len / channels;
    const data_len = frames * ch * 2;
    const out = try gpa.alloc(u8, 44 + data_len);
    errdefer gpa.free(out);
    @memcpy(out[0..4], "RIFF");
    std.mem.writeInt(u32, out[4..8], @intCast(36 + data_len), .little);
    @memcpy(out[8..12], "WAVE");
    @memcpy(out[12..16], "fmt ");
    std.mem.writeInt(u32, out[16..20], 16, .little);
    std.mem.writeInt(u16, out[20..22], 1, .little);
    std.mem.writeInt(u16, out[22..24], ch, .little);
    std.mem.writeInt(u32, out[24..28], rate, .little);
    std.mem.writeInt(u32, out[28..32], rate * ch * 2, .little);
    std.mem.writeInt(u16, out[32..34], ch * 2, .little);
    std.mem.writeInt(u16, out[34..36], 16, .little);
    @memcpy(out[36..40], "data");
    std.mem.writeInt(u32, out[40..44], @intCast(data_len), .little);
    for (0..frames) |f| {
        for (0..ch) |c| {
            const src = if (channels == 1) samples[f] else samples[f * channels + @min(c, channels - 1)];
            const clipped = std.math.clamp(src, -1, 1);
            const v: i16 = @intFromFloat(clipped * 32767);
            std.mem.writeInt(i16, out[44 + (f * ch + c) * 2 ..][0..2], v, .little);
        }
    }
    return out;
}
