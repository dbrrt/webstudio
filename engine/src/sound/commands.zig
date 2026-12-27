//! Named commands are the only way to change a session.
const std = @import("std");
const Session = @import("session.zig").Session;
const Error = @import("session.zig").Error;
const Kind = @import("session.zig").Kind;
const dsp = @import("dsp.zig");
const demo = @import("demo.zig");

const Request = struct { name: []const u8, params: std.json.Value = .null };

pub fn run(s: *Session, json: []const u8) Error!void {
    var arena_state = std.heap.ArenaAllocator.init(s.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const req = std.json.parseFromSliceLeaky(Request, arena, json, .{ .ignore_unknown_fields = true }) catch return error.InvalidParams;
    if (std.mem.eql(u8, req.name, "session.new")) {
        const p = try parse(struct { name: []const u8 = "Untitled" }, arena, req.params);
        try s.reset(p.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "session.demo")) {
        demo.load(s) catch |e| return map(e);
        return;
    }
    if (std.mem.eql(u8, req.name, "edit.undo")) return s.undo();
    if (std.mem.eql(u8, req.name, "edit.redo")) return s.redo();
    if (std.mem.eql(u8, req.name, "transport.seek")) {
        const p = try parse(struct { at: u64 }, arena, req.params);
        s.playhead = p.at;
        return;
    }
    if (std.mem.eql(u8, req.name, "transport.play")) {
        s.playing = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "transport.stop")) {
        s.playing = false;
        return;
    }
    if (!s.open) return error.NoSession;
    try s.remember();
    errdefer s.undo() catch {};
    if (std.mem.eql(u8, req.name, "track.add")) {
        const p = try parse(struct { kind: Kind, name: []const u8 = "Track" }, arena, req.params);
        _ = try s.addTrack(p.kind, p.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "track.remove")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        try removeTrack(s, p.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "track.set")) {
        const p = try parse(struct { id: u32, name: ?[]const u8 = null, volume: ?f32 = null, pan: ?f32 = null, mute: ?bool = null, solo: ?bool = null, arm: ?bool = null }, arena, req.params);
        const tr = try s.track(p.id);
        if (p.name) |name| {
            s.gpa.free(tr.name);
            tr.name = try s.gpa.dupe(u8, name);
        }
        if (p.volume) |v| tr.volume = std.math.clamp(v, -60, 12);
        if (p.pan) |v| tr.pan = std.math.clamp(v, -1, 1);
        if (p.mute) |v| tr.mute = v;
        if (p.solo) |v| tr.solo = v;
        if (p.arm) |v| tr.arm = v;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.add")) {
        const p = try parse(struct { track: u32, source: u32, start: u64 = 0 }, arena, req.params);
        _ = try s.addClip(p.track, p.source, p.start);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.move")) {
        const p = try parse(struct { id: u32, start: u64, track: ?u32 = null }, arena, req.params);
        const c = try s.clip(p.id);
        if (p.track) |track_id| {
            const tr = try s.track(track_id);
            if (tr.kind != .audio) return error.InvalidParams;
            c.track = track_id;
        }
        c.start = p.start;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.trim")) {
        const p = try parse(struct { id: u32, start: u64, offset: u64, length: u64 }, arena, req.params);
        if (p.length == 0) return error.InvalidParams;
        const c = try s.clip(p.id);
        c.start = p.start;
        c.offset = p.offset;
        c.length = p.length;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.split")) {
        const p = try parse(struct { id: u32, at: u64 }, arena, req.params);
        try splitClip(s, p.id, p.at);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.remove")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        try removeClip(s, p.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "note.add")) {
        const p = try parse(struct { track: u32, pitch: u8, start: u64, length: u64, velocity: u8 = 100 }, arena, req.params);
        const tr = try s.track(p.track);
        if (tr.kind != .instrument or p.length == 0 or p.pitch > 127) return error.InvalidParams;
        try s.notes.append(s.gpa, .{ .id = s.id(), .track = p.track, .pitch = p.pitch, .start = p.start, .length = p.length, .velocity = p.velocity });
        return;
    }
    if (std.mem.eql(u8, req.name, "note.remove")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        try removeNote(s, p.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "mix.insert")) {
        const p = try parse(struct { track: u32, plugin: dsp.Plugin, slot: usize = 0 }, arena, req.params);
        if (p.slot >= 4) return error.InvalidParams;
        const tr = try s.track(p.track);
        tr.inserts[p.slot] = .{ .kind = p.plugin };
        return;
    }
    if (std.mem.eql(u8, req.name, "mix.plugin")) {
        const p = try parse(struct { track: u32, slot: usize, a: ?f32 = null, b: ?f32 = null, c: ?f32 = null }, arena, req.params);
        if (p.slot >= 4) return error.InvalidParams;
        const tr = try s.track(p.track);
        var ins = tr.inserts[p.slot] orelse return error.InvalidParams;
        if (p.a) |v| ins.a = v;
        if (p.b) |v| ins.b = v;
        if (p.c) |v| ins.c = v;
        tr.inserts[p.slot] = ins;
        return;
    }
    if (std.mem.eql(u8, req.name, "mix.clear")) {
        const p = try parse(struct { track: u32, slot: usize }, arena, req.params);
        if (p.slot >= 4) return error.InvalidParams;
        (try s.track(p.track)).inserts[p.slot] = null;
        return;
    }
    // Unknown commands must not leave an undo step behind.
    s.undo() catch {};
    _ = s.redo_stack.pop();
    return error.UnknownCommand;
}

fn parse(comptime T: type, arena: std.mem.Allocator, value: std.json.Value) Error!T {
    return std.json.parseFromValueLeaky(T, arena, value, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
}

fn map(e: anyerror) Error {
    return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.BadFile => error.BadFile,
        error.Unsupported => error.Unsupported,
        error.TooLarge => error.TooLarge,
        else => error.InvalidParams,
    };
}

fn removeTrack(s: *Session, id: u32) Error!void {
    const tr = try s.track(id);
    s.gpa.free(tr.name);
    var i: usize = 0;
    while (i < s.tracks.items.len) {
        if (s.tracks.items[i].id == id) {
            _ = s.tracks.orderedRemove(i);
            break;
        }
        i += 1;
    }
    i = 0;
    while (i < s.clips.items.len) {
        if (s.clips.items[i].track == id) _ = s.clips.orderedRemove(i) else i += 1;
    }
    i = 0;
    while (i < s.notes.items.len) {
        if (s.notes.items[i].track == id) _ = s.notes.orderedRemove(i) else i += 1;
    }
}

fn removeClip(s: *Session, id: u32) Error!void {
    for (s.clips.items, 0..) |c, i| if (c.id == id) {
        _ = s.clips.orderedRemove(i);
        return;
    };
    return error.NoSuchClip;
}

fn removeNote(s: *Session, id: u32) Error!void {
    for (s.notes.items, 0..) |n, i| if (n.id == id) {
        _ = s.notes.orderedRemove(i);
        return;
    };
    return error.InvalidParams;
}

fn splitClip(s: *Session, id: u32, at: u64) Error!void {
    const c = try s.clip(id);
    if (at <= c.start or at >= c.start + c.length) return error.InvalidParams;
    const right_len = c.start + c.length - at;
    const left_len = at - c.start;
    const source = c.source;
    const track = c.track;
    const offset = c.offset;
    const gain = c.gain;
    c.length = left_len;
    try s.clips.append(s.gpa, .{
        .id = s.id(),
        .track = track,
        .source = source,
        .start = at,
        .offset = offset + left_len,
        .length = right_len,
        .gain = gain,
    });
}
