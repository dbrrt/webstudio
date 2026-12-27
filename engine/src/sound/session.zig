//! A SoundFool session: tracks, clips, notes, sources, and undo.
const std = @import("std");
const Allocator = std.mem.Allocator;
const wav = @import("wav.zig");
const dsp = @import("dsp.zig");

pub const Error = error{ OutOfMemory, InvalidParams, UnknownCommand, NothingToUndo, NothingToRedo, BadFile, Unsupported, TooLarge, NoSession, NoSuchTrack, NoSuchClip, NoSuchSource };

pub const Kind = enum { audio, instrument };

pub const Source = struct {
    id: u32,
    name: []u8,
    channels: u16,
    rate: u32,
    samples: []f32,
};

pub const Clip = struct {
    id: u32,
    track: u32,
    source: u32,
    start: u64,
    offset: u64,
    length: u64,
    gain: f32 = 1,
};

pub const Note = struct {
    id: u32,
    track: u32,
    pitch: u8,
    start: u64,
    length: u64,
    velocity: u8,
};

pub const Track = struct {
    id: u32,
    name: []u8,
    kind: Kind,
    volume: f32 = 0,
    pan: f32 = 0,
    mute: bool = false,
    solo: bool = false,
    arm: bool = false,
    inserts: [4]?dsp.Insert = @splat(null),
};

const Snapshot = struct {
    name: []u8,
    tracks: []Track,
    clips: []Clip,
    notes: []Note,
};

pub const Session = struct {
    gpa: Allocator,
    open: bool = false,
    name: []u8 = &.{},
    rate: u32 = 48000,
    tracks: std.ArrayList(Track) = .empty,
    clips: std.ArrayList(Clip) = .empty,
    notes: std.ArrayList(Note) = .empty,
    sources: std.ArrayList(Source) = .empty,
    undo_stack: std.ArrayList(Snapshot) = .empty,
    redo_stack: std.ArrayList(Snapshot) = .empty,
    next_id: u32 = 1,
    playhead: u64 = 0,
    playing: bool = false,

    pub fn init(gpa: Allocator) Session {
        return .{ .gpa = gpa };
    }

    pub fn deinit(s: *Session) void {
        s.clearDoc();
        s.clearHistory();
        for (s.sources.items) |src| {
            s.gpa.free(src.name);
            s.gpa.free(src.samples);
        }
        s.sources.deinit(s.gpa);
        s.* = undefined;
    }

    fn clearDoc(s: *Session) void {
        for (s.tracks.items) |tr| s.gpa.free(tr.name);
        s.tracks.deinit(s.gpa);
        s.clips.deinit(s.gpa);
        s.notes.deinit(s.gpa);
        s.gpa.free(s.name);
        s.tracks = .empty;
        s.clips = .empty;
        s.notes = .empty;
        s.name = &.{};
        s.open = false;
    }

    fn clearHistory(s: *Session) void {
        for (s.undo_stack.items) |snap| freeSnap(s.gpa, snap);
        for (s.redo_stack.items) |snap| freeSnap(s.gpa, snap);
        s.undo_stack.deinit(s.gpa);
        s.redo_stack.deinit(s.gpa);
        s.undo_stack = .empty;
        s.redo_stack = .empty;
    }

    pub fn id(s: *Session) u32 {
        const n = s.next_id;
        s.next_id += 1;
        return n;
    }

    pub fn track(s: *Session, track_id: u32) Error!*Track {
        for (s.tracks.items) |*tr| if (tr.id == track_id) return tr;
        return error.NoSuchTrack;
    }

    pub fn source(s: *const Session, source_id: u32) Error!*const Source {
        for (s.sources.items) |*src| if (src.id == source_id) return src;
        return error.NoSuchSource;
    }

    pub fn clip(s: *Session, clip_id: u32) Error!*Clip {
        for (s.clips.items) |*c| if (c.id == clip_id) return c;
        return error.NoSuchClip;
    }

    pub fn remember(s: *Session) Error!void {
        try s.undo_stack.append(s.gpa, try s.snapshot());
        for (s.redo_stack.items) |snap| freeSnap(s.gpa, snap);
        s.redo_stack.clearRetainingCapacity();
        if (s.undo_stack.items.len > 64) {
            freeSnap(s.gpa, s.undo_stack.orderedRemove(0));
        }
    }

    pub fn undo(s: *Session) Error!void {
        if (s.undo_stack.items.len == 0) return error.NothingToUndo;
        try s.redo_stack.append(s.gpa, try s.snapshot());
        try s.restore(s.undo_stack.pop().?);
    }

    pub fn redo(s: *Session) Error!void {
        if (s.redo_stack.items.len == 0) return error.NothingToRedo;
        try s.undo_stack.append(s.gpa, try s.snapshot());
        try s.restore(s.redo_stack.pop().?);
    }

    fn snapshot(s: *Session) Error!Snapshot {
        const tracks = try s.gpa.alloc(Track, s.tracks.items.len);
        errdefer s.gpa.free(tracks);
        for (s.tracks.items, tracks) |tr, *out| {
            out.* = tr;
            out.name = try s.gpa.dupe(u8, tr.name);
        }
        return .{
            .name = try s.gpa.dupe(u8, s.name),
            .tracks = tracks,
            .clips = try s.gpa.dupe(Clip, s.clips.items),
            .notes = try s.gpa.dupe(Note, s.notes.items),
        };
    }

    fn restore(s: *Session, snap: Snapshot) Error!void {
        for (s.tracks.items) |tr| s.gpa.free(tr.name);
        s.gpa.free(s.name);
        s.tracks.clearRetainingCapacity();
        try s.tracks.appendSlice(s.gpa, snap.tracks);
        s.gpa.free(snap.tracks);
        s.clips.clearRetainingCapacity();
        try s.clips.appendSlice(s.gpa, snap.clips);
        s.gpa.free(snap.clips);
        s.notes.clearRetainingCapacity();
        try s.notes.appendSlice(s.gpa, snap.notes);
        s.gpa.free(snap.notes);
        s.name = snap.name;
        s.open = true;
    }

    pub fn reset(s: *Session, name: []const u8) Error!void {
        s.clearDoc();
        s.clearHistory();
        s.name = try s.gpa.dupe(u8, name);
        s.open = true;
        s.playhead = 0;
        s.playing = false;
        s.next_id = 1;
        for (s.sources.items) |src| {
            s.gpa.free(src.name);
            s.gpa.free(src.samples);
        }
        s.sources.clearRetainingCapacity();
    }

    pub fn addTrack(s: *Session, kind: Kind, name: []const u8) Error!u32 {
        if (!s.open) return error.NoSession;
        const track_id = s.id();
        try s.tracks.append(s.gpa, .{ .id = track_id, .name = try s.gpa.dupe(u8, name), .kind = kind });
        return track_id;
    }

    pub fn addWav(s: *Session, bytes: []const u8, name: []const u8) Error!u32 {
        if (!s.open) return error.NoSession;
        var audio = try wav.read(s.gpa, bytes);
        errdefer audio.deinit(s.gpa);
        const source_id = s.id();
        try s.sources.append(s.gpa, .{
            .id = source_id,
            .name = try s.gpa.dupe(u8, name),
            .channels = audio.channels,
            .rate = audio.rate,
            .samples = audio.samples,
        });
        return source_id;
    }

    pub fn addClip(s: *Session, track_id: u32, source_id: u32, start: u64) Error!u32 {
        const tr = try s.track(track_id);
        if (tr.kind != .audio) return error.InvalidParams;
        const src = try s.source(source_id);
        const frames = src.samples.len / src.channels;
        const clip_id = s.id();
        try s.clips.append(s.gpa, .{ .id = clip_id, .track = track_id, .source = source_id, .start = start, .offset = 0, .length = frames });
        return clip_id;
    }

    pub fn length(s: *const Session) u64 {
        var end: u64 = s.rate;
        for (s.clips.items) |c| end = @max(end, c.start + c.length);
        for (s.notes.items) |n| end = @max(end, n.start + n.length);
        return end;
    }

    pub fn bounce(s: *Session, gpa: Allocator) Error![]u8 {
        const mix = @import("mix.zig");
        const frames: usize = @intCast(s.length());
        const out = try gpa.alloc(f32, frames * 2);
        defer gpa.free(out);
        var at: usize = 0;
        while (at < frames) {
            const n = @min(512, frames - at);
            mix.render(s, at, n, out[at * 2 .. (at + n) * 2]);
            at += n;
        }
        return wav.write(gpa, out, 2, s.rate);
    }

    pub fn inspect(s: *Session, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 1024);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("{{\"open\":{},\"name\":{f},\"rate\":{d},\"playhead\":{d},\"playing\":{},\"length\":{d},\"undo\":{},\"redo\":{},\"tracks\":[", .{
            s.open, std.json.fmt(s.name, .{}), s.rate, s.playhead, s.playing, s.length(), s.undo_stack.items.len > 0, s.redo_stack.items.len > 0,
        }) catch return error.OutOfMemory;
        for (s.tracks.items, 0..) |tr, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"volume\":{d},\"pan\":{d},\"mute\":{},\"solo\":{},\"arm\":{},\"inserts\":[", .{
                tr.id, std.json.fmt(tr.name, .{}), @tagName(tr.kind), tr.volume, tr.pan, tr.mute, tr.solo, tr.arm,
            }) catch return error.OutOfMemory;
            var first = true;
            for (tr.inserts) |ins| if (ins) |p| {
                if (!first) w.writeAll(",") catch return error.OutOfMemory;
                first = false;
                w.print("{{\"kind\":\"{s}\",\"a\":{d},\"b\":{d},\"c\":{d}}}", .{ @tagName(p.kind), p.a, p.b, p.c }) catch return error.OutOfMemory;
            };
            w.writeAll("]}") catch return error.OutOfMemory;
        }
        w.writeAll("],\"clips\":[") catch return error.OutOfMemory;
        for (s.clips.items, 0..) |c, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"track\":{d},\"source\":{d},\"start\":{d},\"offset\":{d},\"length\":{d},\"gain\":{d}}}", .{
                c.id, c.track, c.source, c.start, c.offset, c.length, c.gain,
            }) catch return error.OutOfMemory;
        }
        w.writeAll("],\"notes\":[") catch return error.OutOfMemory;
        for (s.notes.items, 0..) |n, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"track\":{d},\"pitch\":{d},\"start\":{d},\"length\":{d},\"velocity\":{d}}}", .{
                n.id, n.track, n.pitch, n.start, n.length, n.velocity,
            }) catch return error.OutOfMemory;
        }
        w.writeAll("],\"sources\":[") catch return error.OutOfMemory;
        for (s.sources.items, 0..) |src, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"channels\":{d},\"rate\":{d},\"frames\":{d}}}", .{
                src.id, std.json.fmt(src.name, .{}), src.channels, src.rate, src.samples.len / src.channels,
            }) catch return error.OutOfMemory;
        }
        w.writeAll("]}") catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    pub fn peaks(s: *const Session, source_id: u32, buckets: u32, gpa: Allocator) Error![]f32 {
        const src = try s.source(source_id);
        const frames = src.samples.len / src.channels;
        const n = @max(buckets, 1);
        const out = try gpa.alloc(f32, n);
        const span = @max(frames / n, 1);
        for (0..n) |b| {
            var peak: f32 = 0;
            const from = b * span;
            const to = @min(frames, from + span);
            var f = from;
            while (f < to) : (f += 1) {
                const v = if (src.channels == 1) src.samples[f] else (src.samples[f * 2] + src.samples[f * 2 + 1]) * 0.5;
                peak = @max(peak, @abs(v));
            }
            out[b] = peak;
        }
        return out;
    }
};

fn freeSnap(gpa: Allocator, snap: Snapshot) void {
    for (snap.tracks) |tr| gpa.free(tr.name);
    gpa.free(snap.tracks);
    gpa.free(snap.clips);
    gpa.free(snap.notes);
    gpa.free(snap.name);
}
