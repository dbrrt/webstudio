const std = @import("std");
const Document = @import("session.zig").Document;
const Error = @import("session.zig").Error;
const commands = @import("commands.zig");
const render = @import("render.zig");

const builtin = @import("builtin");
const gpa = if (builtin.target.cpu.arch.isWasm()) std.heap.wasm_allocator else std.heap.smp_allocator;
var doc: Document = .{ .gpa = gpa };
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
        error.NoDocument => "No document is open.",
        error.NoSuchLayer => "Choose a layer first.",
    };
    return 1;
}

export fn fg_alloc(len: usize) ?[*]u8 {
    return (gpa.alloc(u8, len) catch return null).ptr;
}
export fn fg_free(ptr: ?[*]u8, len: usize) void {
    if (ptr) |p| gpa.free(p[0..len]);
}
export fn fg_command(ptr: ?[*]const u8, len: usize) u32 {
    const json = if (ptr) |p| p[0..len] else return fail(error.InvalidParams);
    commands.run(&doc, json) catch |e| return fail(e);
    last_error = "";
    return 0;
}
export fn fg_state() u32 {
    gpa.free(result);
    result = doc.inspectDoc(gpa) catch return 0;
    return @intCast(result.len);
}
export fn fg_result() ?[*]u8 {
    return if (result.len == 0) null else result.ptr;
}
export fn fg_error_len() u32 {
    return @intCast(last_error.len);
}
export fn fg_error() ?[*]const u8 {
    return if (last_error.len == 0) null else last_error.ptr;
}
export fn fg_save() u32 {
    gpa.free(result);
    result = doc.save(gpa) catch return 0;
    return @intCast(result.len);
}
export fn fg_open(ptr: ?[*]const u8, len: usize) u32 {
    const bytes = if (ptr) |p| p[0..len] else return fail(error.BadFile);
    doc.openBytes(bytes) catch |e| return fail(e);
    last_error = "";
    return 0;
}
export fn fg_frame(w: u32, h: u32, ox: f32, oy: f32, ptr: ?[*]u8) u32 {
    const out = ptr orelse return 0;
    render.frame(&doc, w, h, ox, oy, out[0 .. w * h * 4]) catch return 0;
    return w * h * 4;
}
export fn fg_view(w: u32, h: u32, ox: f32, oy: f32, zoom: f32, ptr: ?[*]u8) u32 {
    const out = ptr orelse return 0;
    const bg = doc.activePage().bg;
    render.view(&doc, w, h, ox, oy, zoom, .{ bg[0], bg[1], bg[2], 255 }, out[0 .. w * h * 4]) catch return 0;
    return w * h * 4;
}
export fn fg_pick(x: f32, y: f32) u32 {
    return doc.pick(x, y);
}
export fn fg_export_bytes() u32 {
    return @intCast(doc.export_bytes.len);
}
export fn fg_export_ptr() ?[*]const u8 {
    return if (doc.export_bytes.len == 0) null else doc.export_bytes.ptr;
}
