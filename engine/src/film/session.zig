//! A FilmFool project: bins, a sequence, clips, and undo.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ OutOfMemory, InvalidParams, UnknownCommand, NothingToUndo, NothingToRedo, BadFile, Unsupported, NoProject, NoSuchBin, NoSuchClip, NoSequence };

pub const Kind = enum { still, video, audio };

pub const Grade = struct {
    exposure: f32 = 0,
    contrast: f32 = 0,
    saturation: f32 = 1,
    temperature: f32 = 0,
    tint: f32 = 0,
    highlights: f32 = 0,
    shadows: f32 = 0,
    whites: f32 = 0,
    blacks: f32 = 0,
    fade: f32 = 0,
    sharpen: f32 = 0,
    vibrance: f32 = 0,
    curve: f32 = 0,
    hue_shift: f32 = 0,
    sat_shift: f32 = 0,
    wheel_r: f32 = 0,
    wheel_g: f32 = 0,
    wheel_b: f32 = 0,
    hsl_hue: f32 = 0,
    hsl_range: f32 = 0,
    hsl_sat: f32 = 0,
    vignette: f32 = 0,
    look: [12]u8 = .{0} ** 12,
    look_len: u8 = 0,
    look_intensity: f32 = 1,
    bypass: bool = false,
    basic_on: bool = true,
    creative_on: bool = true,
    curve_on: bool = true,
    wheel_on: bool = true,
    hsl_on: bool = true,
    vignette_on: bool = true,

    pub fn lookName(g: *const Grade) []const u8 {
        return g.look[0..g.look_len];
    }
};

pub const Motion = struct {
    x: f32 = 0,
    y: f32 = 0,
    scale: f32 = 1,
    rotation: f32 = 0,
    opacity: f32 = 1,
    anchor_x: f32 = 0.5,
    anchor_y: f32 = 0.5,
    blend: [12]u8 = .{ 'n', 'o', 'r', 'm', 'a', 'l', 0, 0, 0, 0, 0, 0 },
    blend_len: u8 = 6,

    pub fn blendName(m: *const Motion) []const u8 {
        return m.blend[0..m.blend_len];
    }
};

pub const Effect = struct {
    kind: [12]u8 = .{0} ** 12,
    kind_len: u8 = 0,
    duration: u32 = 12,
    bypass: bool = false,

    pub fn kindName(e: *const Effect) []const u8 {
        return e.kind[0..e.kind_len];
    }
};

pub const Key = struct {
    at: u32 = 0,
    opacity: f32 = 1,
    ease: f32 = 0,
};

pub const Mask = struct {
    kind: [12]u8 = .{0} ** 12,
    kind_len: u8 = 0,
    cx: f32 = 0,
    cy: f32 = 0,
    rx: f32 = 1,
    ry: f32 = 1,
    pts: [8]f32 = .{0} ** 8,
    feather: f32 = 0,
    opacity: f32 = 1,
    expansion: f32 = 0,
    invert: bool = false,
    tracked: bool = false,
    key_count: u8 = 0,

    pub fn kindName(m: *const Mask) []const u8 {
        return m.kind[0..m.kind_len];
    }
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
    effects: [8]Effect = [_]Effect{.{}} ** 8,
    effect_count: u8 = 0,
    keys: [16]Key = [_]Key{.{}} ** 16,
    key_count: u8 = 0,
    masks: [4]Mask = [_]Mask{.{}} ** 4,
    mask_count: u8 = 0,
    mask_combine: [12]u8 = .{ 'a', 'd', 'd', 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    mask_combine_len: u8 = 3,
    fade_in: u32 = 0,
    fade_out: u32 = 0,
    eq_gain: f32 = 0,
    eq_hz: f32 = 1000,
    filter: [8]u8 = .{0} ** 8,
    filter_len: u8 = 0,
    filter_hz: f32 = 0,
    limiter: f32 = 0,
    reverb: f32 = 0,
    denoise: f32 = 0,
    hum: bool = false,
    vol_keys: u8 = 0,
    vol_key_at: [8]u32 = .{0} ** 8,
    vol_key_v: [8]f32 = .{1} ** 8,

    pub fn maskCombine(c: *const Clip) []const u8 {
        return c.mask_combine[0..c.mask_combine_len];
    }

    pub fn filterName(c: *const Clip) []const u8 {
        return c.filter[0..c.filter_len];
    }
};

pub const Track = struct {
    id: u32,
    name: []u8,
    kind: enum { video, audio },
    mute: bool = false,
    solo: bool = false,
    target: bool = true,
    volume: f32 = 1,
    pan: f32 = 0,
};

pub const Marker = struct { at: u32, name: []u8 };

pub const Caption = struct { start: u32, end: u32, text: []u8 };

pub const Title = struct {
    text: []u8,
    start: u32 = 0,
    length: u32 = 48,
    fill: u32 = 0xffffff,
    stroke: u32 = 0,
    shadow: bool = false,
    size: u32 = 18,
    opacity: f32 = 1,
    x: f32 = 0,
    key_count: u8 = 0,
};

pub const Shape = struct {
    kind: [8]u8 = .{0} ** 8,
    kind_len: u8 = 0,
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 1,
    h: f32 = 1,
};

pub const Sequence = struct {
    width: u32,
    height: u32,
    rate: u32,
    tracks: std.ArrayList(Track) = .empty,
    clips: std.ArrayList(Clip) = .empty,
    markers: std.ArrayList(Marker) = .empty,
    captions: std.ArrayList(Caption) = .empty,
    titles: std.ArrayList(Title) = .empty,
    shapes: std.ArrayList(Shape) = .empty,
    space: [12]u8 = .{ 'r', 'e', 'c', '7', '0', '9', 0, 0, 0, 0, 0, 0 },
    space_len: u8 = 6,
    tonemap: bool = false,
    captions_hidden: bool = false,
    burn: bool = false,
    ready_in: u32 = 0,
    ready_out: u32 = 0,
    auto_count: u8 = 0,
    auto_vol: [16]f32 = .{1} ** 16,

    pub fn spaceName(s: *const Sequence) []const u8 {
        return s.space[0..s.space_len];
    }
};

pub const Loudness = struct {
    momentary: f32 = -70,
    short: f32 = -70,
    integrated: f32 = -70,
    peak: f32 = 0,
};

const Snap = struct {
    name: []u8,
    bins: []Bin,
    sequence: ?Sequence,
    playhead: u32,
    mark_in: ?u32,
    mark_out: ?u32,
};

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
    pcm: []f32 = &.{},
    channels: u16 = 1,
    space: [12]u8 = .{ 'r', 'e', 'c', '7', '0', '9', 0, 0, 0, 0, 0, 0 },
    space_len: u8 = 6,
    missing: bool = false,
    proxy: []u8 = &.{},
    proxy_w: u32 = 0,
    proxy_h: u32 = 0,

    pub fn spaceName(b: *const Bin) []const u8 {
        return b.space[0..b.space_len];
    }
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
    waveform: [256]u32 = .{0} ** 256,
    vectorscope: [256]u32 = .{0} ** 256,
    effect_hits: []u8 = &.{},
    graph_len: u8 = 0,
    playback: [8]u8 = .{ 'f', 'u', 'l', 'l', 0, 0, 0, 0 },
    playback_len: u8 = 4,
    mixer_clip: u32 = 0,
    loudness: Loudness = .{},
    vo_pre: u32 = 0,
    vo_post: u32 = 0,
    vo_count: u32 = 0,
    recording: bool = false,
    mix_gain: f32 = 1,
    scrub_peak: f32 = 0,
    caption_out: []u8 = &.{},
    title_safe: bool = false,
    use_proxy: bool = false,
    export_w: u32 = 0,
    export_format: [8]u8 = .{0} ** 8,
    export_format_len: u8 = 0,
    export_bytes: []u8 = &.{},
    export_frames: u32 = 0,
    queue_len: u8 = 0,
    custom_workspace: bool = false,
    undo_key: [8]u8 = .{ 'z', 0, 0, 0, 0, 0, 0, 0 },
    undo_key_len: u8 = 1,
    find_hits: []u8 = &.{},
    focus: [12]u8 = .{0} ** 12,
    focus_len: u8 = 0,
    offline: bool = false,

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

    pub fn playbackName(p: *const Project) []const u8 {
        return p.playback[0..p.playback_len];
    }

    pub fn focusName(p: *const Project) []const u8 {
        return p.focus[0..p.focus_len];
    }

    pub fn keyOf(p: *const Project, command: []const u8) []const u8 {
        if (std.mem.eql(u8, command, "edit.undo")) return p.undo_key[0..p.undo_key_len];
        return "";
    }

    pub fn docsTopics(_: *const Project) []const u8 {
        return "import cut color effects audio titles captions export";
    }

    pub fn budgetOk(_: *const Project, limit: usize) bool {
        return limit >= 5 * 1024 * 1024;
    }

    pub fn missingName(p: *const Project) ?[]const u8 {
        for (p.bins.items) |b| if (b.missing) return b.name;
        return null;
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
        p.mix_gain = 1;
        p.recording = false;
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
        const bid = p.id();
        const pcm = try p.gpa.alloc(f32, frames * channels);
        @memset(pcm, 0);
        try p.bins.append(p.gpa, .{
            .id = bid,
            .name = try p.gpa.dupe(u8, name),
            .group = try p.gpa.dupe(u8, ""),
            .kind = .audio,
            .rate = if (rate == 0) 48000 else rate,
            .frames = frames,
            .has_audio = true,
            .pcm = pcm,
            .channels = channels,
        });
        return bid;
    }

    pub fn addAudioPcm(p: *Project, name: []const u8, rate: u32, channels: u16, samples: []const f32) Error!u32 {
        if (channels == 0 or samples.len == 0) return error.InvalidParams;
        const frames: u32 = @intCast(samples.len / channels);
        const bid = try p.addAudioMeta(name, rate, channels, frames);
        const b = p.bin(bid).?;
        @memcpy(b.pcm, samples);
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

    pub fn mix(p: *Project, at: u32, frames: u32, out: []f32) Error!void {
        const audio = @import("audio.zig");
        try audio.mix(p, at, frames, out);
    }

    pub fn exportWav(p: *Project, gpa: Allocator) Error![]u8 {
        const audio = @import("audio.zig");
        return audio.exportWav(p, gpa);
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
            w.print("{{\"id\":{d},\"name\":{f},\"group\":{f},\"kind\":\"{s}\",\"width\":{d},\"height\":{d},\"rate\":{d},\"frames\":{d},\"has_audio\":{},\"space\":{f}}}", .{
                b.id, std.json.fmt(b.name, .{}), std.json.fmt(b.group, .{}), @tagName(b.kind), b.width, b.height, b.rate, b.frames, b.has_audio, std.json.fmt(b.spaceName(), .{}),
            }) catch return error.OutOfMemory;
        }
        w.writeAll("]") catch return error.OutOfMemory;
        if (p.sequence) |seq| {
            w.print(",\"sequence\":{{\"width\":{d},\"height\":{d},\"rate\":{d},\"space\":{f},\"clips\":[", .{ seq.width, seq.height, seq.rate, std.json.fmt(seq.spaceName(), .{}) }) catch return error.OutOfMemory;
            for (seq.clips.items, 0..) |c, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"id\":{d},\"track\":{d},\"source\":{d},\"start\":{d},\"in\":{d},\"length\":{d},\"speed\":{d},\"exposure\":{d},\"temperature\":{d},\"saturation\":{d}}}", .{
                    c.id, c.track, c.source, c.start, c.inn, c.length, c.speed, c.grade.exposure, c.grade.temperature, c.grade.saturation,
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
                if (item.object.get("space")) |s| if (s == .string) try setName(&p.bins.items[p.bins.items.len - 1].space, &p.bins.items[p.bins.items.len - 1].space_len, s.string);
            }
        };
        if (parsed.object.get("sequence")) |seq_v| if (seq_v == .object) {
            try p.ensureSequence(intOf(seq_v.object.get("width"), 64), intOf(seq_v.object.get("height"), 36), intOf(seq_v.object.get("rate"), 24));
            if (seq_v.object.get("space")) |s| if (s == .string) try setName(&p.sequence.?.space, &p.sequence.?.space_len, s.string);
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
                    const clip_ref = &seq.clips.items[seq.clips.items.len - 1];
                    clip_ref.grade.exposure = floatOf(item.object.get("exposure"), 0);
                    clip_ref.grade.temperature = floatOf(item.object.get("temperature"), 0);
                    clip_ref.grade.saturation = floatOf(item.object.get("saturation"), 1);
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
            w.print("{{\"id\":{d},\"name\":{f},\"group\":{f},\"kind\":\"{s}\",\"width\":{d},\"height\":{d},\"rate\":{d},\"frames\":{d},\"missing\":{}}}", .{
                b.id, std.json.fmt(b.name, .{}), std.json.fmt(b.group, .{}), @tagName(b.kind), b.width, b.height, b.rate, b.frames, b.missing,
            }) catch return error.OutOfMemory;
        }
        w.writeAll("],\"sequence\":") catch return error.OutOfMemory;
        if (p.sequence) |seq| {
            w.print("{{\"width\":{d},\"height\":{d},\"rate\":{d},\"tracks\":[", .{ seq.width, seq.height, seq.rate }) catch return error.OutOfMemory;
            for (seq.tracks.items, 0..) |tr, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"mute\":{},\"target\":{},\"volume\":{d},\"pan\":{d},\"solo\":{}}}", .{ tr.id, std.json.fmt(tr.name, .{}), @tagName(tr.kind), tr.mute, tr.target, tr.volume, tr.pan, tr.solo }) catch return error.OutOfMemory;
            }
            w.writeAll("],\"clips\":[") catch return error.OutOfMemory;
            for (seq.clips.items, 0..) |c, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"id\":{d},\"track\":{d},\"source\":{d},\"start\":{d},\"in\":{d},\"length\":{d},\"speed\":{d},\"exposure\":{d},\"opacity\":{d},\"volume\":{d}}}", .{
                    c.id, c.track, c.source, c.start, c.inn, c.length, c.speed, c.grade.exposure, c.motion.opacity, c.volume,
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
            w.writeAll("],\"titles\":[") catch return error.OutOfMemory;
            for (seq.titles.items, 0..) |ti, i| {
                if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
                w.print("{{\"text\":{f},\"opacity\":{d}}}", .{ std.json.fmt(ti.text, .{}), ti.opacity }) catch return error.OutOfMemory;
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
            bins[i].pcm = try p.gpa.dupe(f32, b.pcm);
            bins[i].proxy = try p.gpa.dupe(u8, b.proxy);
        }
        var seq: ?Sequence = null;
        if (p.sequence) |s| {
            var copy = Sequence{ .width = s.width, .height = s.height, .rate = s.rate, .space = s.space, .space_len = s.space_len, .tonemap = s.tonemap, .captions_hidden = s.captions_hidden, .burn = s.burn, .ready_in = s.ready_in, .ready_out = s.ready_out, .auto_count = s.auto_count, .auto_vol = s.auto_vol };
            for (s.tracks.items) |tr| try copy.tracks.append(p.gpa, .{ .id = tr.id, .name = try p.gpa.dupe(u8, tr.name), .kind = tr.kind, .mute = tr.mute, .solo = tr.solo, .target = tr.target, .volume = tr.volume, .pan = tr.pan });
            try copy.clips.appendSlice(p.gpa, s.clips.items);
            for (s.markers.items) |m| try copy.markers.append(p.gpa, .{ .at = m.at, .name = try p.gpa.dupe(u8, m.name) });
            for (s.captions.items) |c| try copy.captions.append(p.gpa, .{ .start = c.start, .end = c.end, .text = try p.gpa.dupe(u8, c.text) });
            for (s.titles.items) |ti| try copy.titles.append(p.gpa, .{ .text = try p.gpa.dupe(u8, ti.text), .start = ti.start, .length = ti.length, .fill = ti.fill, .stroke = ti.stroke, .shadow = ti.shadow, .size = ti.size, .opacity = ti.opacity, .x = ti.x, .key_count = ti.key_count });
            try copy.shapes.appendSlice(p.gpa, s.shapes.items);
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
        for (p.bins.items) |b| freeBin(p.gpa, b);
        p.bins.deinit(p.gpa);
        p.bins = .empty;
        if (p.sequence) |*s| freeSeq(p.gpa, s);
        p.sequence = null;
        p.gpa.free(p.name);
        p.name = &.{};
        p.gpa.free(p.interchange);
        p.interchange = &.{};
        p.gpa.free(p.effect_hits);
        p.effect_hits = &.{};
        p.gpa.free(p.caption_out);
        p.caption_out = &.{};
        p.gpa.free(p.export_bytes);
        p.export_bytes = &.{};
        p.gpa.free(p.find_hits);
        p.find_hits = &.{};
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

pub fn setName(buf: []u8, len: *u8, name: []const u8) Error!void {
    if (name.len == 0 or name.len > buf.len) return error.InvalidParams;
    @memset(buf, 0);
    @memcpy(buf[0..name.len], name);
    len.* = @intCast(name.len);
}

fn intOf(v: ?std.json.Value, fallback: u32) u32 {
    const value = v orelse return fallback;
    return switch (value) {
        .integer => |n| if (n < 0) fallback else @intCast(n),
        .float => |n| if (n < 0) fallback else @intFromFloat(n),
        else => fallback,
    };
}

fn floatOf(v: ?std.json.Value, fallback: f32) f32 {
    const value = v orelse return fallback;
    return switch (value) {
        .float => |n| @floatCast(n),
        .integer => |n| @floatFromInt(n),
        else => fallback,
    };
}

fn freeBin(gpa: Allocator, b: Bin) void {
    gpa.free(b.name);
    gpa.free(b.group);
    gpa.free(b.pixels);
    gpa.free(b.pcm);
    gpa.free(b.proxy);
}

fn freeSeq(gpa: Allocator, s: *Sequence) void {
    for (s.tracks.items) |tr| gpa.free(tr.name);
    s.tracks.deinit(gpa);
    s.clips.deinit(gpa);
    for (s.markers.items) |m| gpa.free(m.name);
    s.markers.deinit(gpa);
    for (s.captions.items) |c| gpa.free(c.text);
    s.captions.deinit(gpa);
    for (s.titles.items) |ti| gpa.free(ti.text);
    s.titles.deinit(gpa);
    s.shapes.deinit(gpa);
}

fn freeSnap(gpa: Allocator, snap: Snap) void {
    gpa.free(snap.name);
    for (snap.bins) |b| freeBin(gpa, b);
    gpa.free(snap.bins);
    if (snap.sequence) |s| {
        var seq = s;
        freeSeq(gpa, &seq);
    }
}
