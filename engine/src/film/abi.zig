//! WebAssembly interface for FilmFool.
const std = @import("std");
const Project = @import("session.zig").Project;
const Error = @import("session.zig").Error;
const commands = @import("commands.zig");
const composite = @import("composite.zig");

const builtin = @import("builtin");
const in_browser = builtin.target.cpu.arch.isWasm();
const gpa = if (in_browser) std.heap.wasm_allocator else std.heap.smp_allocator;
var project: Project = .{ .gpa = gpa };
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
        error.Unsupported => "This piece cannot run in the browser.",
        error.NoProject => "No project is open.",
        error.NoSuchBin => "Choose a clip in the bin first.",
        error.NoSuchClip => "Choose a clip first.",
        error.NoSequence => "Make a sequence first.",
    };
}

export fn ff_alloc(len: usize) ?[*]u8 {
    const buf = gpa.alloc(u8, len) catch return null;
    return buf.ptr;
}

export fn ff_free(ptr: ?[*]u8, len: usize) void {
    if (ptr) |p| gpa.free(p[0..len]);
}

export fn ff_command(ptr: ?[*]const u8, len: usize) u32 {
    const json = if (ptr) |p| p[0..len] else return fail(error.InvalidParams);
    commands.run(&project, json) catch |e| return fail(e);
    last_error = "";
    return 0;
}

export fn ff_still(ptr: ?[*]const u8, len: usize, name_ptr: ?[*]const u8, name_len: usize, w: u32, h: u32) u32 {
    const bytes = if (ptr) |p| p[0..len] else return 0;
    const name = if (name_ptr) |p| p[0..name_len] else "Still";
    project.remember() catch |e| return fail(e);
    const id = project.addStill(name, w, h, bytes) catch |e| {
        project.undo() catch {};
        _ = fail(e);
        return 0;
    };
    last_error = "";
    return id;
}

export fn ff_video(name_ptr: ?[*]const u8, name_len: usize, w: u32, h: u32, rate: u32, frames: u32) u32 {
    const name = if (name_ptr) |p| p[0..name_len] else "Video";
    project.remember() catch |e| return fail(e);
    const id = project.addVideo(name, w, h, rate, frames) catch |e| {
        project.undo() catch {};
        _ = fail(e);
        return 0;
    };
    last_error = "";
    return id;
}

export fn ff_audio(name_ptr: ?[*]const u8, name_len: usize, rate: u32, frames: u32) u32 {
    const name = if (name_ptr) |p| p[0..name_len] else "Audio";
    project.remember() catch |e| return fail(e);
    const id = project.addAudioMeta(name, rate, 1, frames) catch |e| {
        project.undo() catch {};
        _ = fail(e);
        return 0;
    };
    last_error = "";
    return id;
}

export fn ff_state() u32 {
    const json = project.inspect(gpa) catch return 0;
    setResult(json);
    return @intCast(result.len);
}

export fn ff_result() ?[*]u8 {
    return if (result.len == 0) null else result.ptr;
}

export fn ff_error_len() u32 {
    return @intCast(last_error.len);
}

export fn ff_error() ?[*]const u8 {
    return if (last_error.len == 0) null else last_error.ptr;
}

export fn ff_save() u32 {
    const bytes = project.save(gpa) catch return 0;
    setResult(bytes);
    return @intCast(result.len);
}

export fn ff_open(ptr: ?[*]const u8, len: usize) u32 {
    const bytes = if (ptr) |p| p[0..len] else return fail(error.BadFile);
    project.openBytes(bytes) catch |e| return fail(e);
    last_error = "";
    return 0;
}

export fn ff_frame(at: u32, ptr: ?[*]u8) u32 {
    const out = ptr orelse return 0;
    const seq = project.sequence orelse return 0;
    composite.frame(&project, at, out[0 .. seq.width * seq.height * 4]) catch return 0;
    return seq.width * seq.height * 4;
}

export fn ff_tick() void {
    project.tick();
}

export fn ff_bin(id: u32, ptr: ?[*]u8) u32 {
    const bin = project.bin(id) orelse return 0;
    const out = ptr orelse return 0;
    if (bin.pixels.len == 0) return 0;
    @memcpy(out[0..bin.pixels.len], bin.pixels);
    return @intCast(bin.pixels.len);
}
