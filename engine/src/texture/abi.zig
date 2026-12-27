const std = @import("std");
const Project = @import("session.zig").Project;
const Error = @import("session.zig").Error;
const commands = @import("commands.zig");

const builtin = @import("builtin");
const gpa = if (builtin.target.cpu.arch.isWasm()) std.heap.wasm_allocator else std.heap.smp_allocator;
var project: Project = .{ .gpa = gpa };
var result: []u8 = &.{};
var last_error: []const u8 = "";

fn fail(e: Error) u32 {
    last_error = switch (e) {
        error.OutOfMemory => "There is not enough memory for this. Nothing was changed.",
        error.InvalidParams => "That value is not allowed here.",
        error.UnknownCommand => "This command does not exist.",
        error.NothingToUndo => "There is nothing to undo.",
        error.NothingToRedo => "There is nothing to redo.",
        error.BadFile => "This file is damaged or incomplete.",
        error.Unsupported => "This piece cannot run in the browser.",
        error.NoProject => "No project is open.",
        error.NoSuchLayer => "Choose a layer first.",
    };
    return 1;
}

export fn tf_alloc(len: usize) ?[*]u8 {
    return (gpa.alloc(u8, len) catch return null).ptr;
}
export fn tf_free(ptr: ?[*]u8, len: usize) void {
    if (ptr) |p| gpa.free(p[0..len]);
}
export fn tf_command(ptr: ?[*]const u8, len: usize) u32 {
    const json = if (ptr) |p| p[0..len] else return fail(error.InvalidParams);
    commands.run(&project, json) catch |e| return fail(e);
    last_error = "";
    return 0;
}
export fn tf_state() u32 {
    gpa.free(result);
    result = project.inspect(gpa) catch return 0;
    return @intCast(result.len);
}
export fn tf_result() ?[*]u8 {
    return if (result.len == 0) null else result.ptr;
}
export fn tf_error_len() u32 {
    return @intCast(last_error.len);
}
export fn tf_error() ?[*]const u8 {
    return if (last_error.len == 0) null else last_error.ptr;
}
export fn tf_save() u32 {
    gpa.free(result);
    result = project.save(gpa) catch return 0;
    return @intCast(result.len);
}
export fn tf_open(ptr: ?[*]const u8, len: usize) u32 {
    const bytes = if (ptr) |p| p[0..len] else return fail(error.BadFile);
    project.openBytes(bytes) catch |e| return fail(e);
    last_error = "";
    return 0;
}
export fn tf_pixels(ptr: ?[*]u8) u32 {
    const out = ptr orelse return 0;
    if (project.pixels.len == 0) return 0;
    @memcpy(out[0..project.pixels.len], project.pixels);
    return @intCast(project.pixels.len);
}
