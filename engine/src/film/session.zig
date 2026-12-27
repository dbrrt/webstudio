//! A FilmFool project: bins, a sequence, clips, and undo.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ OutOfMemory, InvalidParams, UnknownCommand, NothingToUndo, NothingToRedo, BadFile, Unsupported, NoProject, NoSuchBin, NoSuchClip, NoSequence };

pub const Kind = enum { still, video, audio };

pub const Bin = struct {
    id: u32,
    name: []u8,
    group: []u8,
    kind: Kind,
    width: u32 = 0,
    height: u32 = 0,
    rate: u32 = 24,
    frames: u32 = 1,
    has_audio: bool = false,
    pixels: []u8 = &.{},
};

pub const Grade = struct {
    exposure: f32 = 0,
    contrast: f32 = 0,
    saturation: f32 = 1,
    temperature: f32 = 0,
    tint: f32 = 0,
    bypass: bool = false,
};

pub const Motion = struct {
    x: f32 = 0,
    y: f32 = 0,
    scale: f32 = 1,
    rotation: f32 = 0,
    opacity: f32 = 1,
};

pub const Clip = struct {
    id: u32,
    track: u32,
    source: u32,
    start: u32,
    inn: u32 = 0,
    length: u32 = 24,
    speed: f32 = 1,
    grade: Grade = .{},
    motion: Motion = .{},
    volume: f32 = 1,
    nested: bool = false,
};

pub const Track = struct {
    id: u32,
    name: []u8,
    kind: enum { video, audio },
    mute: bool = false,
    target: bool = true,
};

pub const Marker = struct { at: u32, name: []u8 };

pub const Caption = struct { start: u32, end: u32, text: []u8 };

pub const Sequence = struct {
    width: u32,
    height: u32,
    rate: u32,
    tracks: std.ArrayList(Track) = .empty,
    clips: std.ArrayList(Clip) = .empty,
    markers: std.ArrayList(Marker) = .empty,
    captions: std.ArrayList(Caption) = .empty,
};

const Snap = struct {
    name: []u8,
    bins: []Bin,
    sequence: ?Sequence,
    playhead: u32,
    mark_in: ?u32,
    mark_out: ?u32,
};

pub const Project = struct {
    gpa: Allocator,
    open: bool = false,
    name: []u8 = &.{},
    bins: std.ArrayList(Bin) = .empty,
    sequence: ?Sequence = null,
    undo_stack: std.ArrayList(Snap) = .empty,
    redo_stack: std.ArrayList(Snap) = .empty,
    next_id: u32 = 1,
    playhead: u32 = 0,
    playing: bool = false,
    mark_in: ?u32 = null,
    mark_out: ?u32 = null,
    tool: [16]u8 = .{ 's', 'e', 'l', 'e', 'c', 't', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    tool_len: u8 = 6,
    viewer: u32 = 0,
    selected: u32 = 0,
    snap: bool = true,
    reverse: bool = false,
    workspace: [16]u8 = .{ 'e', 'd', 'i', 't', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    workspace_len: u8 = 4,
    interchange: []u8 = &.{},

    pub fn init(gpa: Allocator) Project {
        return .{ .gpa = gpa };
    }

    pub fn deinit(p: *Project) void {
        p.clearDoc();
        p.clearHistory();
        p.* = undefined;
    }

    pub fn emptyHint(_: *const Project) []const u8 {
        return "Add a still, a video, or a sound.";
    }

    fn id(p: *Project) u32 {
        const n = p.next_id;
        p.next_id += 1;
        return n;
    }

    pub fn bin(p: *Project, bid: u32) ?*Bin {
        for (p.bins.items) |*b| if (b.id == bid) return b;
        return null;
    }

    pub fn clip(p: *Project, cid: u32) Error!*Clip {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        for (seq.clips.items) |*c| if (c.id == cid) return c;
        return error.NoSuchClip;
    }

    pub fn reset(p: *Project, name: []const u8) Error!void {
        p.clearDoc();
        p.clearHistory();
        p.name = try p.gpa.dupe(u8, name);
        p.open = true;
        p.playhead = 0;
        p.playing = false;
        p.mark_in = null;
        p.mark_out = null;
        p.next_id = 1;
    }

    pub fn addStill(p: *Project, name: []const u8, w: u32, h: u32, rgba: []const u8) Error!u32 {
        if (w == 0 or h == 0 or rgba.len != w * h * 4) return error.InvalidParams;
        const bid = p.id();
        try p.bins.append(p.gpa, .{
            .id = bid,
            .name = try p.gpa.dupe(u8, name),
            .group = try p.gpa.dupe(u8, ""),
            .kind = .still,
            .width = w,
            .height = h,
            .frames = 1,
            .pixels = try p.gpa.dupe(u8, rgba),
        });
        return bid;
    }

    pub fn addVideo(p: *Project, name: []const u8, w: u32, h: u32, rate: u32, frames: u32) Error!u32 {
        if (w == 0 or h == 0 or frames == 0) return error.InvalidParams;
        const bid = p.id();
        try p.bins.append(p.gpa, .{
            .id = bid,
            .name = try p.gpa.dupe(u8, name),
            .group = try p.gpa.dupe(u8, ""),
            .kind = .video,
            .width = w,
            .height = h,
            .rate = if (rate == 0) 24 else rate,
            .frames = frames,
        });
        return bid;
    }

    pub fn addAudioMeta(p: *Project, name: []const u8, rate: u32, channels: u16, frames: u32) Error!u32 {
        _ = channels;
        const bid = p.id();
        try p.bins.append(p.gpa, .{
            .id = bid,
            .name = try p.gpa.dupe(u8, name),
            .group = try p.gpa.dupe(u8, ""),
            .kind = .audio,
            .rate = if (rate == 0) 48000 else rate,
            .frames = frames,
            .has_audio = true,
        });
        return bid;
    }

    pub fn ensureSequence(p: *Project, w: u32, h: u32, rate: u32) Error!void {
        if (p.sequence != null) return;
        var seq = Sequence{ .width = w, .height = h, .rate = rate };
        try seq.tracks.append(p.gpa, .{ .id = p.id(), .name = try p.gpa.dupe(u8, "V1"), .kind = .video });
        try seq.tracks.append(p.gpa, .{ .id = p.id(), .name = try p.gpa.dupe(u8, "A1"), .kind = .audio });
        p.sequence = seq;
    }

    pub fn tick(p: *Project) void {
        if (!p.playing) return;
        if (p.reverse) {
            if (p.playhead > 0) p.playhead -= 1;
        } else p.playhead += 1;
    }

    pub fn remember(p: *Project) Error!void {
        try p.undo_stack.append(p.gpa, try p.snapshot());
        for (p.redo_stack.items) |snap| freeSnap(p.gpa, snap);
        p.redo_stack.clearRetainingCapacity();
    }

    pub fn undo(p: *Project) Error!void {
        if (p.undo_stack.items.len == 0) return error.NothingToUndo;
        try p.redo_stack.append(p.gpa, try p.snapshot());
        const snap = p.undo_stack.pop().?;
        p.restore(snap);
    }

    pub fn redo(p: *Project) Error!void {
        if (p.redo_stack.items.len == 0) return error.NothingToRedo;
        try p.undo_stack.append(p.gpa, try p.snapshot());
        const snap = p.redo_stack.pop().?;
        p.restore(snap);
    }

    pub fn save(p: *Project, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 1024);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("FILMFOOL1\n{{\"name\":{f},\"playhead\":{d},\"bins\":[", .{ std.json.fmt(p.name, .{}), p.playhead }) catch return error.OutOfMemory;
        for (p.bins.items, 0..) |b, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"group\":{f},\"kind\":\"{s}\",\"width\":{d},\"height\":{d},\"rate\":{d},\"frames\":{d},\"has_audio\":{}}}", .{
                b.id, std.json.fmt(b.name, .{}), std.json.fmt(b.group, .{}), @tagName(b.kind), b.width, b.height, b.rate, b.frames, b.has_audio,
            }) catch return error.OutOfMemory;
        }
        w.writeAll("]") catch return error.OutOfMemory;
        if (p.sequence) |seq| {
            w.print(",\"sequence\":{{\"width\":{d},\"height\":{d},\"rate\":{d},\"clips\":[", .{ seq.width, seq.height, seq.rate }) catch return error.OutOfMemory;
            for (seq.clips.items, 0..) |c, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"id\":{d},\"track\":{d},\"source\":{d},\"start\":{d},\"in\":{d},\"length\":{d},\"speed\":{d},\"exposure\":{d}}}", .{
                    c.id, c.track, c.source, c.start, c.inn, c.length, c.speed, c.grade.exposure,
                }) catch return error.OutOfMemory;
            }
            w.writeAll("]}") catch return error.OutOfMemory;
        }
        w.writeAll("}") catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    pub fn openBytes(p: *Project, bytes: []const u8) Error!void {
        if (!std.mem.startsWith(u8, bytes, "FILMFOOL1\n")) return error.BadFile;
        const json = bytes["FILMFOOL1\n".len..];
        var arena_state = std.heap.ArenaAllocator.init(p.gpa);
        defer arena_state.deinit();
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, arena_state.allocator(), json, .{}) catch return error.BadFile;
        if (parsed != .object) return error.BadFile;
        const name_v = parsed.object.get("name") orelse return error.BadFile;
        if (name_v != .string) return error.BadFile;
        try p.reset(name_v.string);
        if (parsed.object.get("playhead")) |ph| if (ph == .integer) {
            p.playhead = @intCast(ph.integer);
        };
        if (parsed.object.get("bins")) |bins_v| if (bins_v == .array) {
            for (bins_v.array.items) |item| {
                if (item != .object) return error.BadFile;
                const name = if (item.object.get("name")) |n| (if (n == .string) n.string else "Clip") else "Clip";
                const kind = if (item.object.get("kind")) |k| (if (k == .string) k.string else "still") else "still";
                const width: u32 = intOf(item.object.get("width"), 1);
                const height: u32 = intOf(item.object.get("height"), 1);
                const rate: u32 = intOf(item.object.get("rate"), 24);
                const frames: u32 = intOf(item.object.get("frames"), 1);
                if (std.mem.eql(u8, kind, "video")) {
                    _ = try p.addVideo(name, width, height, rate, frames);
                } else if (std.mem.eql(u8, kind, "audio")) {
                    _ = try p.addAudioMeta(name, rate, 1, frames);
                } else {
                    const px = try p.gpa.alloc(u8, width * height * 4);
                    defer p.gpa.free(px);
                    @memset(px, 0);
                    _ = try p.addStill(name, width, height, px);
                }
                if (item.object.get("group")) |g| if (g == .string) {
                    const last = &p.bins.items[p.bins.items.len - 1];
                    p.gpa.free(last.group);
                    last.group = try p.gpa.dupe(u8, g.string);
                };
            }
        };
        if (parsed.object.get("sequence")) |seq_v| if (seq_v == .object) {
            try p.ensureSequence(intOf(seq_v.object.get("width"), 64), intOf(seq_v.object.get("height"), 36), intOf(seq_v.object.get("rate"), 24));
            if (seq_v.object.get("clips")) |clips_v| if (clips_v == .array) {
                for (clips_v.array.items) |item| {
                    if (item != .object) continue;
                    const seq = &p.sequence.?;
                    try seq.clips.append(p.gpa, .{
                        .id = p.id(),
                        .track = intOf(item.object.get("track"), seq.tracks.items[0].id),
                        .source = intOf(item.object.get("source"), 0),
                        .start = intOf(item.object.get("start"), 0),
                        .inn = intOf(item.object.get("in"), 0),
                        .length = intOf(item.object.get("length"), 24),
                    });
                    if (item.object.get("exposure")) |e| if (e == .float) {
                        seq.clips.items[seq.clips.items.len - 1].grade.exposure = @floatCast(e.float);
                    } else if (e == .integer) {
                        seq.clips.items[seq.clips.items.len - 1].grade.exposure = @floatFromInt(e.integer);
                    };
                }
            };
        };
    }

    pub fn inspect(p: *Project, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 1024);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("{{\"open\":{},\"name\":{f},\"playhead\":{d},\"playing\":{},\"undo\":{},\"redo\":{},\"hint\":{f},\"tool\":{f},\"viewer\":{d},\"selected\":{d},\"snap\":{},\"workspace\":{f},\"bins\":[", .{
            p.open, std.json.fmt(p.name, .{}), p.playhead, p.playing, p.undo_stack.items.len > 0, p.redo_stack.items.len > 0, std.json.fmt(p.emptyHint(), .{}), std.json.fmt(p.tool[0..p.tool_len], .{}), p.viewer, p.selected, p.snap, std.json.fmt(p.workspace[0..p.workspace_len], .{}),
        }) catch return error.OutOfMemory;
        for (p.bins.items, 0..) |b, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"group\":{f},\"kind\":\"{s}\",\"width\":{d},\"height\":{d},\"rate\":{d},\"frames\":{d}}}", .{
                b.id, std.json.fmt(b.name, .{}), std.json.fmt(b.group, .{}), @tagName(b.kind), b.width, b.height, b.rate, b.frames,
            }) catch return error.OutOfMemory;
        }
        w.writeAll("],\"sequence\":") catch return error.OutOfMemory;
        if (p.sequence) |seq| {
            w.print("{{\"width\":{d},\"height\":{d},\"rate\":{d},\"tracks\":[", .{ seq.width, seq.height, seq.rate }) catch return error.OutOfMemory;
            for (seq.tracks.items, 0..) |tr, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"mute\":{},\"target\":{}}}", .{ tr.id, std.json.fmt(tr.name, .{}), @tagName(tr.kind), tr.mute, tr.target }) catch return error.OutOfMemory;
            }
            w.writeAll("],\"clips\":[") catch return error.OutOfMemory;
            for (seq.clips.items, 0..) |c, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"id\":{d},\"track\":{d},\"source\":{d},\"start\":{d},\"in\":{d},\"length\":{d},\"speed\":{d},\"exposure\":{d},\"opacity\":{d}}}", .{
                    c.id, c.track, c.source, c.start, c.inn, c.length, c.speed, c.grade.exposure, c.motion.opacity,
                }) catch return error.OutOfMemory;
            }
            w.writeAll("],\"markers\":[") catch return error.OutOfMemory;
            for (seq.markers.items, 0..) |m, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"at\":{d},\"name\":{f}}}", .{ m.at, std.json.fmt(m.name, .{}) }) catch return error.OutOfMemory;
            }
            w.writeAll("],\"captions\":[") catch return error.OutOfMemory;
            for (seq.captions.items, 0..) |c, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"start\":{d},\"end\":{d},\"text\":{f}}}", .{ c.start, c.end, std.json.fmt(c.text, .{}) }) catch return error.OutOfMemory;
            }
            w.writeAll("]}") catch return error.OutOfMemory;
        } else w.writeAll("null") catch return error.OutOfMemory;
        w.writeAll("}") catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    fn snapshot(p: *Project) Error!Snap {
        const bins = try p.gpa.alloc(Bin, p.bins.items.len);
        for (p.bins.items, 0..) |b, i| {
            bins[i] = b;
            bins[i].name = try p.gpa.dupe(u8, b.name);
            bins[i].group = try p.gpa.dupe(u8, b.group);
            bins[i].pixels = try p.gpa.dupe(u8, b.pixels);
        }
        var seq: ?Sequence = null;
        if (p.sequence) |s| {
            var copy = Sequence{ .width = s.width, .height = s.height, .rate = s.rate };
            for (s.tracks.items) |tr| try copy.tracks.append(p.gpa, .{ .id = tr.id, .name = try p.gpa.dupe(u8, tr.name), .kind = tr.kind, .mute = tr.mute, .target = tr.target });
            try copy.clips.appendSlice(p.gpa, s.clips.items);
            for (s.markers.items) |m| try copy.markers.append(p.gpa, .{ .at = m.at, .name = try p.gpa.dupe(u8, m.name) });
            for (s.captions.items) |c| try copy.captions.append(p.gpa, .{ .start = c.start, .end = c.end, .text = try p.gpa.dupe(u8, c.text) });
            seq = copy;
        }
        return .{ .name = try p.gpa.dupe(u8, p.name), .bins = bins, .sequence = seq, .playhead = p.playhead, .mark_in = p.mark_in, .mark_out = p.mark_out };
    }

    fn restore(p: *Project, snap: Snap) void {
        p.clearDocKeepOpen();
        p.name = snap.name;
        p.bins = .{ .items = snap.bins, .capacity = snap.bins.len };
        p.sequence = snap.sequence;
        p.playhead = snap.playhead;
        p.mark_in = snap.mark_in;
        p.mark_out = snap.mark_out;
        p.open = true;
    }

    fn clearDoc(p: *Project) void {
        p.clearDocKeepOpen();
        p.open = false;
    }

    fn clearDocKeepOpen(p: *Project) void {
        for (p.bins.items) |b| {
            p.gpa.free(b.name);
            p.gpa.free(b.group);
            p.gpa.free(b.pixels);
        }
        p.bins.deinit(p.gpa);
        p.bins = .empty;
        if (p.sequence) |*s| freeSeq(p.gpa, s);
        p.sequence = null;
        p.gpa.free(p.name);
        p.name = &.{};
        p.gpa.free(p.interchange);
        p.interchange = &.{};
    }

    fn clearHistory(p: *Project) void {
        for (p.undo_stack.items) |snap| freeSnap(p.gpa, snap);
        for (p.redo_stack.items) |snap| freeSnap(p.gpa, snap);
        p.undo_stack.deinit(p.gpa);
        p.redo_stack.deinit(p.gpa);
        p.undo_stack = .empty;
        p.redo_stack = .empty;
    }
};

fn intOf(v: ?std.json.Value, fallback: u32) u32 {
    const value = v orelse return fallback;
    return switch (value) {
        .integer => |n| if (n < 0) fallback else @intCast(n),
        .float => |n| if (n < 0) fallback else @intFromFloat(n),
        else => fallback,
    };
}

fn freeSeq(gpa: Allocator, s: *Sequence) void {
    for (s.tracks.items) |tr| gpa.free(tr.name);
    s.tracks.deinit(gpa);
    s.clips.deinit(gpa);
    for (s.markers.items) |m| gpa.free(m.name);
    s.markers.deinit(gpa);
    for (s.captions.items) |c| gpa.free(c.text);
    s.captions.deinit(gpa);
}

fn freeSnap(gpa: Allocator, snap: Snap) void {
    gpa.free(snap.name);
    for (snap.bins) |b| {
        gpa.free(b.name);
        gpa.free(b.group);
        gpa.free(b.pixels);
    }
    gpa.free(snap.bins);
    if (snap.sequence) |s| {
        var seq = s;
        freeSeq(gpa, &seq);
    }
}
