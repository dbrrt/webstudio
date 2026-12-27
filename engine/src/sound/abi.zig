//! WebAssembly interface for SoundFool.
const std = @import("std");
const Session = @import("session.zig").Session;
const Error = @import("session.zig").Error;
const commands = @import("commands.zig");
const mix = @import("mix.zig");
const wav = @import("wav.zig");

const builtin = @import("builtin");
const in_browser = builtin.target.cpu.arch.isWasm();
const gpa = if (in_browser) std.heap.wasm_allocator else std.heap.smp_allocator;
var session: Session = .{ .gpa = gpa };
var result: []u8 = &.{};
var last_error: []const u8 = "";

fn setResult(bytes: []u8) void {
    gpa.free(result);
    result = bytes;
}

fn fail(e: Error) u32 {
    last_error = message(e);
    return 1;
}

fn message(e: Error) []const u8 {
    return switch (e) {
        error.OutOfMemory => "There is not enough memory for this. Nothing was changed.",
        error.InvalidParams => "That value is not allowed here.",
        error.UnknownCommand => "This command does not exist.",
        error.NothingToUndo => "There is nothing to undo.",
        error.NothingToRedo => "There is nothing to redo.",
        error.BadFile => "This file is damaged or incomplete.",
        error.Unsupported => "This kind of file is not supported.",
        error.TooLarge => "This audio file is too long.",
        error.NoSession => "No session is open.",
        error.NoSuchTrack => "Choose a track first.",
        error.NoSuchClip => "Choose a clip first.",
        error.NoSuchSource => "That audio is not in this session.",
    };
}

export fn sf_alloc(len: usize) ?[*]u8 {
    const buf = gpa.alloc(u8, len) catch return null;
    return buf.ptr;
}

export fn sf_free(ptr: ?[*]u8, len: usize) void {
    if (ptr) |p| gpa.free(p[0..len]);
}

export fn sf_command(ptr: ?[*]const u8, len: usize) u32 {
    const json = if (ptr) |p| p[0..len] else return fail(error.InvalidParams);
    commands.run(&session, json) catch |e| return fail(e);
    last_error = "";
    return 0;
}

export fn sf_import(ptr: ?[*]const u8, len: usize, name_ptr: ?[*]const u8, name_len: usize) u32 {
    const bytes = if (ptr) |p| p[0..len] else return 0;
    const name = if (name_ptr) |p| p[0..name_len] else "Audio";
    session.remember() catch |e| return fail(e);
    const id = session.addWav(bytes, name) catch |e| {
        session.undo() catch {};
        _ = fail(e);
        return 0;
    };
    last_error = "";
    return id;
}

export fn sf_state() u32 {
    const json = session.inspect(gpa) catch return 0;
    setResult(json);
    return @intCast(result.len);
}

export fn sf_result() ?[*]u8 {
    return if (result.len == 0) null else result.ptr;
}

export fn sf_error_len() u32 {
    return @intCast(last_error.len);
}

export fn sf_error() ?[*]const u8 {
    return if (last_error.len == 0) null else last_error.ptr;
}

export fn sf_render(frames: u32, ptr: ?[*]f32) void {
    const out = ptr orelse return;
    mix.render(&session, session.playhead, frames, out[0 .. frames * 2]);
    if (session.playing) session.playhead += frames;
}

export fn sf_bounce() u32 {
    const bytes = session.bounce(gpa) catch return 0;
    setResult(bytes);
    return @intCast(result.len);
}

export fn sf_peaks(source: u32, buckets: u32, ptr: ?[*]f32) u32 {
    const out = ptr orelse return 0;
    const peaks = session.peaks(source, buckets, gpa) catch return 0;
    defer gpa.free(peaks);
    @memcpy(out[0..peaks.len], peaks);
    return @intCast(peaks.len);
}

export fn sf_source_wav(source: u32) u32 {
    const src = session.source(source) catch return 0;
    const bytes = wav.write(gpa, src.samples, src.channels, src.rate) catch return 0;
    setResult(bytes);
    return @intCast(result.len);
}
