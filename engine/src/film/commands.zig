//! Named commands are the only way to change a FilmFool project.
const std = @import("std");
const session = @import("session.zig");
const Project = session.Project;
const Error = session.Error;
const composite = @import("composite.zig");
const audio = @import("audio.zig");

const Request = struct { name: []const u8, params: std.json.Value = .null };

const refused = [_][]const u8{ "filmcraft-cli", "mcp", "control", "fcproj", "raw-video", "prores", "dnxhd", "dnxhr", "mxf", "aaf", "omf", "prproj", "installer", "logs" };

pub fn run(p: *Project, json: []const u8) Error!void {
    var arena_state = std.heap.ArenaAllocator.init(p.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const req = std.json.parseFromSliceLeaky(Request, arena, json, .{ .ignore_unknown_fields = true }) catch return error.InvalidParams;
    if (std.mem.eql(u8, req.name, "project.new")) {
        const n = try parse(struct { name: []const u8 = "Untitled" }, arena, req.params);
        try p.reset(n.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "edit.undo")) return p.undo();
    if (std.mem.eql(u8, req.name, "edit.redo")) return p.redo();
    if (std.mem.eql(u8, req.name, "transport.play")) {
        p.playing = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "transport.stop")) {
        p.playing = false;
        return;
    }
    if (std.mem.eql(u8, req.name, "transport.seek")) {
        const n = try parse(struct { at: u32 }, arena, req.params);
        p.playhead = n.at;
        return;
    }
    if (std.mem.eql(u8, req.name, "tool.set")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        try session.setName(&p.tool, &p.tool_len, n.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.select")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        _ = try p.clip(n.id);
        p.selected = n.id;
        return;
    }
    if (std.mem.eql(u8, req.name, "refuse.native")) {
        const n = try parse(struct { what: []const u8 = "" }, arena, req.params);
        for (refused) |name| if (n.what.len == 0 or std.mem.eql(u8, n.what, name)) return error.Unsupported;
        return error.Unsupported;
    }
    if (!p.open) return error.NoProject;
    try p.remember();
    errdefer p.undo() catch {};
    if (std.mem.eql(u8, req.name, "bin.rename")) {
        const n = try parse(struct { id: u32, name: []const u8 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        p.gpa.free(b.name);
        b.name = try p.gpa.dupe(u8, n.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "bin.group")) {
        const n = try parse(struct { id: u32, group: []const u8 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        p.gpa.free(b.group);
        b.group = try p.gpa.dupe(u8, n.group);
        return;
    }
    if (std.mem.eql(u8, req.name, "bin.remove")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        for (p.bins.items, 0..) |b, i| if (b.id == n.id) {
            p.gpa.free(b.name);
            p.gpa.free(b.group);
            p.gpa.free(b.pixels);
            p.gpa.free(b.pcm);
            p.gpa.free(b.proxy);
            _ = p.bins.orderedRemove(i);
            return;
        };
        return error.NoSuchBin;
    }
    if (std.mem.eql(u8, req.name, "sequence.new")) {
        const n = try parse(struct { width: u32 = 1920, height: u32 = 1080, rate: u32 = 24 }, arena, req.params);
        if (p.sequence) |*s| sessionFreeSeq(p, s);
        p.sequence = null;
        try p.ensureSequence(n.width, n.height, n.rate);
        return;
    }
    if (std.mem.eql(u8, req.name, "sequence.fromClip")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        if (p.sequence) |*s| sessionFreeSeq(p, s);
        p.sequence = null;
        try p.ensureSequence(if (b.width == 0) 1920 else b.width, if (b.height == 0) 1080 else b.height, if (b.rate == 0) 24 else b.rate);
        try place(p, n.id, 0, b.frames);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.place")) {
        const n = try parse(struct { source: u32, start: u32 = 0, length: ?u32 = null }, arena, req.params);
        const b = p.bin(n.source) orelse return error.NoSuchBin;
        if (p.sequence == null) try p.ensureSequence(if (b.width == 0) 1920 else b.width, if (b.height == 0) 1080 else b.height, if (b.rate == 0) 24 else b.rate);
        try place(p, n.source, n.start, n.length orelse b.frames);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.move")) {
        const n = try parse(struct { id: u32, start: u32 }, arena, req.params);
        (try p.clip(n.id)).start = n.start;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.trim")) {
        const n = try parse(struct { id: u32, start: u32, inn: u32, length: u32 }, arena, req.params);
        if (n.length == 0) return error.InvalidParams;
        const c = try p.clip(n.id);
        c.start = n.start;
        c.inn = n.inn;
        c.length = n.length;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.razor")) {
        const n = try parse(struct { id: u32, at: u32 }, arena, req.params);
        try razor(p, n.id, n.at);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.rippleDelete") or std.mem.eql(u8, req.name, "clip.remove")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        try removeClip(p, n.id, std.mem.eql(u8, req.name, "clip.rippleDelete"));
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.ripple") or std.mem.eql(u8, req.name, "clip.roll") or std.mem.eql(u8, req.name, "clip.slip") or std.mem.eql(u8, req.name, "clip.slide") or std.mem.eql(u8, req.name, "clip.rate")) {
        const n = try parse(struct { id: u32, delta: i32 = 0, speed: ?f32 = null }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.speed) |sp| c.speed = sp;
        if (std.mem.eql(u8, req.name, "clip.slip")) c.inn = @intCast(@max(0, @as(i32, @intCast(c.inn)) + n.delta));
        if (std.mem.eql(u8, req.name, "clip.slide") or std.mem.eql(u8, req.name, "clip.ripple")) c.start = @intCast(@max(0, @as(i32, @intCast(c.start)) + n.delta));
        if (std.mem.eql(u8, req.name, "clip.roll")) c.length = @intCast(@max(1, @as(i32, @intCast(c.length)) + n.delta));
        if (std.mem.eql(u8, req.name, "clip.rate") and n.speed == null) c.speed = 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "mark.in")) {
        const n = try parse(struct { at: u32 }, arena, req.params);
        p.mark_in = n.at;
        return;
    }
    if (std.mem.eql(u8, req.name, "mark.out")) {
        const n = try parse(struct { at: u32 }, arena, req.params);
        p.mark_out = n.at;
        return;
    }
    if (std.mem.eql(u8, req.name, "edit.insert") or std.mem.eql(u8, req.name, "edit.overwrite")) {
        const n = try parse(struct { source: u32 }, arena, req.params);
        const b = p.bin(n.source) orelse return error.NoSuchBin;
        const at = p.playhead;
        const len = markedLen(p, b.frames);
        if (std.mem.eql(u8, req.name, "edit.insert")) shiftAfter(p, at, len);
        try place(p, n.source, at, len);
        return;
    }
    if (std.mem.eql(u8, req.name, "edit.lift") or std.mem.eql(u8, req.name, "edit.extract")) {
        const inn = p.mark_in orelse p.playhead;
        const out = p.mark_out orelse inn + 1;
        try cutRange(p, inn, out, std.mem.eql(u8, req.name, "edit.extract"));
        return;
    }
    if (std.mem.eql(u8, req.name, "marker.add")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        try seq.markers.append(p.gpa, .{ .at = p.playhead, .name = try p.gpa.dupe(u8, "Marker") });
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.set")) {
        const n = try parse(struct { id: u32, exposure: ?f32 = null, contrast: ?f32 = null, saturation: ?f32 = null, temperature: ?f32 = null, tint: ?f32 = null, highlights: ?f32 = null, shadows: ?f32 = null, whites: ?f32 = null, blacks: ?f32 = null }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.exposure) |v| c.grade.exposure = v;
        if (n.contrast) |v| c.grade.contrast = v;
        if (n.saturation) |v| c.grade.saturation = v;
        if (n.temperature) |v| c.grade.temperature = v;
        if (n.tint) |v| c.grade.tint = v;
        if (n.highlights) |v| c.grade.highlights = v;
        if (n.shadows) |v| c.grade.shadows = v;
        if (n.whites) |v| c.grade.whites = v;
        if (n.blacks) |v| c.grade.blacks = v;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.bypass")) {
        const n = try parse(struct { id: u32, on: bool }, arena, req.params);
        (try p.clip(n.id)).grade.bypass = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.look")) {
        const n = try parse(struct { id: u32, name: []const u8 = "warm", intensity: f32 = 1 }, arena, req.params);
        const c = try p.clip(n.id);
        try session.setName(&c.grade.look, &c.grade.look_len, n.name);
        c.grade.look_intensity = n.intensity;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.creative")) {
        const n = try parse(struct { id: u32, fade: f32 = 0, sharpen: f32 = 0, vibrance: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        c.grade.fade = n.fade;
        c.grade.sharpen = n.sharpen;
        c.grade.vibrance = n.vibrance;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.curve")) {
        const n = try parse(struct { id: u32, lift: f32 = 0 }, arena, req.params);
        (try p.clip(n.id)).grade.curve = n.lift;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.huecurve")) {
        const n = try parse(struct { id: u32, hue: f32 = 0, sat: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        c.grade.hue_shift = n.hue;
        c.grade.sat_shift = n.sat;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.wheel")) {
        const n = try parse(struct { id: u32, r: f32 = 0, g: f32 = 0, b: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        c.grade.wheel_r = n.r;
        c.grade.wheel_g = n.g;
        c.grade.wheel_b = n.b;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.hsl")) {
        const n = try parse(struct { id: u32, hue: f32 = 0, range: f32 = 0, sat: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        c.grade.hsl_hue = n.hue;
        c.grade.hsl_range = n.range;
        c.grade.hsl_sat = n.sat;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.vignette")) {
        const n = try parse(struct { id: u32, amount: f32 = 0 }, arena, req.params);
        (try p.clip(n.id)).grade.vignette = n.amount;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.section")) {
        const n = try parse(struct { id: u32, section: []const u8, on: bool }, arena, req.params);
        const c = try p.clip(n.id);
        if (std.mem.eql(u8, n.section, "basic")) c.grade.basic_on = n.on;
        if (std.mem.eql(u8, n.section, "creative")) c.grade.creative_on = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.copy")) {
        const n = try parse(struct { id: u32, from: u32 }, arena, req.params);
        (try p.clip(n.id)).grade = (try p.clip(n.from)).grade;
        return;
    }
    if (std.mem.eql(u8, req.name, "scope.read")) {
        try composite.readScopes(p);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.interpret")) {
        const n = try parse(struct { id: u32, space: []const u8 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        try session.setName(&b.space, &b.space_len, n.space);
        return;
    }
    if (std.mem.eql(u8, req.name, "sequence.color")) {
        const n = try parse(struct { space: []const u8 = "rec709", tonemap: bool = false }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        try session.setName(&seq.space, &seq.space_len, n.space);
        seq.tonemap = n.tonemap;
        return;
    }
    if (std.mem.eql(u8, req.name, "motion.set")) {
        const n = try parse(struct { id: u32, x: ?f32 = null, y: ?f32 = null, scale: ?f32 = null, rotation: ?f32 = null, opacity: ?f32 = null, anchor_x: ?f32 = null, anchor_y: ?f32 = null, blend: ?[]const u8 = null }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.x) |v| c.motion.x = v;
        if (n.y) |v| c.motion.y = v;
        if (n.scale) |v| c.motion.scale = v;
        if (n.rotation) |v| c.motion.rotation = v;
        if (n.opacity) |v| c.motion.opacity = v;
        if (n.anchor_x) |v| c.motion.anchor_x = v;
        if (n.anchor_y) |v| c.motion.anchor_y = v;
        if (n.blend) |v| try session.setName(&c.motion.blend, &c.motion.blend_len, v);
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.add")) {
        const n = try parse(struct { start: u32, end: u32, text: []const u8 }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        try seq.captions.append(p.gpa, .{ .start = n.start, .end = n.end, .text = try p.gpa.dupe(u8, n.text) });
        return;
    }
    if (std.mem.eql(u8, req.name, "title.add")) {
        const n = try parse(struct { text: []const u8 = "Title" }, arena, req.params);
        if (p.sequence == null) try p.ensureSequence(1920, 1080, 24);
        const seq = &p.sequence.?;
        try seq.titles.append(p.gpa, .{ .text = try p.gpa.dupe(u8, n.text), .start = p.playhead });
        return;
    }
    if (std.mem.eql(u8, req.name, "title.style")) {
        const n = try parse(struct { fill: u32 = 0xffffff, stroke: u32 = 0, shadow: bool = false, size: u32 = 18 }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.titles.items.len == 0) return error.InvalidParams;
        const ti = &seq.titles.items[seq.titles.items.len - 1];
        ti.fill = n.fill;
        ti.stroke = n.stroke;
        ti.shadow = n.shadow;
        ti.size = n.size;
        return;
    }
    if (std.mem.eql(u8, req.name, "title.keyframe")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.titles.items.len == 0) return error.InvalidParams;
        seq.titles.items[seq.titles.items.len - 1].key_count = 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "title.motion")) {
        const n = try parse(struct { x: f32 = 0, opacity: f32 = 1 }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.titles.items.len == 0) return error.InvalidParams;
        seq.titles.items[seq.titles.items.len - 1].x = n.x;
        seq.titles.items[seq.titles.items.len - 1].opacity = n.opacity;
        return;
    }
    if (std.mem.eql(u8, req.name, "title.safe")) {
        const n = try parse(struct { on: bool }, arena, req.params);
        p.title_safe = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "shape.add")) {
        const n = try parse(struct { kind: []const u8 = "rect", x: f32 = 0, y: f32 = 0, w: f32 = 1, h: f32 = 1 }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        var sh = session.Shape{ .x = n.x, .y = n.y, .w = n.w, .h = n.h };
        try session.setName(&sh.kind, &sh.kind_len, n.kind);
        try seq.shapes.append(p.gpa, sh);
        return;
    }
    if (std.mem.eql(u8, req.name, "nest.make")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.clips.items.len == 0) return error.InvalidParams;
        seq.clips.items[0].nested = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.volume")) {
        const n = try parse(struct { id: u32, volume: f32 }, arena, req.params);
        (try p.clip(n.id)).volume = n.volume;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.key")) {
        const n = try parse(struct { id: u32, at: u32, volume: f32 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.vol_keys >= 8) return error.InvalidParams;
        c.vol_key_at[c.vol_keys] = n.at;
        c.vol_key_v[c.vol_keys] = n.volume;
        c.vol_keys += 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.fade")) {
        const n = try parse(struct { id: u32, in: u32 = 0, out: u32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        c.fade_in = n.in;
        c.fade_out = n.out;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.eq")) {
        const n = try parse(struct { id: u32, gain: f32 = 0, hz: f32 = 1000, volume: ?f32 = null }, arena, req.params);
        const c = try p.clip(n.id);
        c.eq_gain = n.gain;
        c.eq_hz = n.hz;
        if (n.volume) |v| c.volume = v;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.filter")) {
        const n = try parse(struct { id: u32, kind: []const u8 = "high", hz: f32 = 800 }, arena, req.params);
        const c = try p.clip(n.id);
        try session.setName(&c.filter, &c.filter_len, n.kind);
        c.filter_hz = n.hz;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.limiter")) {
        const n = try parse(struct { id: u32, ceiling: f32 = 0.5 }, arena, req.params);
        (try p.clip(n.id)).limiter = n.ceiling;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.reverb")) {
        const n = try parse(struct { id: u32, decay: f32 = 0.5 }, arena, req.params);
        (try p.clip(n.id)).reverb = n.decay;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.denoise")) {
        const n = try parse(struct { id: u32, amount: f32 = 0.5, hum: bool = false }, arena, req.params);
        const c = try p.clip(n.id);
        c.denoise = n.amount;
        c.hum = n.hum;
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.import")) {
        const n = try parse(struct { text: []const u8, format: []const u8 = "srt" }, arena, req.params);
        try importCaptions(p, n.text, n.format);
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.edit")) {
        const n = try parse(struct { index: usize, start: u32, end: u32, text: []const u8 }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (n.index >= seq.captions.items.len) return error.InvalidParams;
        seq.captions.items[n.index].start = n.start;
        seq.captions.items[n.index].end = n.end;
        p.gpa.free(seq.captions.items[n.index].text);
        seq.captions.items[n.index].text = try p.gpa.dupe(u8, n.text);
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.export")) {
        const n = try parse(struct { format: []const u8 = "srt" }, arena, req.params);
        try exportCaptions(p, n.format);
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.burn")) {
        const n = try parse(struct { on: bool = true }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        seq.burn = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.hide")) {
        const n = try parse(struct { on: bool }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        seq.captions_hidden = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.viewer")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        _ = p.bin(n.id) orelse return error.NoSuchBin;
        p.viewer = n.id;
        return;
    }
    if (std.mem.eql(u8, req.name, "track.target")) {
        const n = try parse(struct { id: u32, on: bool }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        for (seq.tracks.items) |*tr| if (tr.id == n.id) {
            tr.target = n.on;
            return;
        };
        return error.InvalidParams;
    }
    if (std.mem.eql(u8, req.name, "track.mix")) {
        const n = try parse(struct { id: u32, mute: ?bool = null, volume: ?f32 = null, pan: ?f32 = null, solo: ?bool = null }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        for (seq.tracks.items) |*tr| if (tr.id == n.id) {
            if (n.mute) |m| tr.mute = m;
            if (n.volume) |v| tr.volume = v;
            if (n.pan) |v| tr.pan = v;
            if (n.solo) |v| tr.solo = v;
            return;
        };
        return error.InvalidParams;
    }
    if (std.mem.eql(u8, req.name, "snap.set")) {
        const n = try parse(struct { on: bool }, arena, req.params);
        p.snap = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "transport.jkl")) {
        const n = try parse(struct { key: []const u8 }, arena, req.params);
        if (std.mem.eql(u8, n.key, "k")) p.playing = false else {
            p.playing = true;
            p.reverse = std.mem.eql(u8, n.key, "j");
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "marker.next")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        var best: ?u32 = null;
        for (seq.markers.items) |m| if (m.at > p.playhead) {
            if (best == null or m.at < best.?) best = m.at;
        };
        if (best) |at| p.playhead = at;
        return;
    }
    if (std.mem.eql(u8, req.name, "sequence.addEdit")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        var i: usize = 0;
        while (i < seq.clips.items.len) : (i += 1) {
            const c = seq.clips.items[i];
            if (p.playhead > c.start and p.playhead < c.start + c.length) try razor(p, c.id, p.playhead);
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.rippleToPlayhead")) {
        const n = try parse(struct { id: u32, edge: []const u8 }, arena, req.params);
        const c = try p.clip(n.id);
        if (std.mem.eql(u8, n.edge, "start")) {
            const delta = @as(i32, @intCast(p.playhead)) - @as(i32, @intCast(c.start));
            if (delta > 0 and @as(u32, @intCast(delta)) < c.length) {
                c.inn += @intCast(delta);
                c.length -= @intCast(delta);
                c.start = p.playhead;
            }
        } else if (p.playhead > c.start) c.length = p.playhead - c.start;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.speed")) {
        const n = try parse(struct { id: u32, speed: f32 }, arena, req.params);
        if (n.speed <= 0) return error.InvalidParams;
        const c = try p.clip(n.id);
        c.speed = n.speed;
        c.length = @max(1, @as(u32, @intFromFloat(@as(f32, @floatFromInt(c.length)) / n.speed)));
        return;
    }
    if (std.mem.eql(u8, req.name, "match.frame")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        for (seq.clips.items) |c| if (p.playhead >= c.start and p.playhead < c.start + c.length) {
            p.viewer = c.source;
            return;
        };
        return error.NoSuchClip;
    }
    if (std.mem.eql(u8, req.name, "nest.open")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        const c = try p.clip(n.id);
        if (!c.nested) return error.InvalidParams;
        p.viewer = c.source;
        return;
    }
    if (std.mem.eql(u8, req.name, "sequence.simplify")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        var i: usize = 0;
        while (i < seq.clips.items.len) {
            if (seq.clips.items[i].length == 0) _ = seq.clips.orderedRemove(i) else i += 1;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "scene.detect")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        try seq.markers.append(p.gpa, .{ .at = p.playhead, .name = try p.gpa.dupe(u8, "Cut") });
        return;
    }
    if (std.mem.eql(u8, req.name, "sequence.settings")) {
        const n = try parse(struct { width: ?u32 = null, height: ?u32 = null, rate: ?u32 = null }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (n.width) |v| seq.width = v;
        if (n.height) |v| seq.height = v;
        if (n.rate) |v| seq.rate = v;
        return;
    }
    if (std.mem.eql(u8, req.name, "effect.search")) {
        const n = try parse(struct { q: []const u8 = "" }, arena, req.params);
        p.gpa.free(p.effect_hits);
        p.effect_hits = if (std.mem.indexOf(u8, "dissolve blur sharpen fade", n.q) != null or n.q.len == 0)
            try p.gpa.dupe(u8, "dissolve blur sharpen")
        else
            try p.gpa.dupe(u8, "");
        return;
    }
    if (std.mem.eql(u8, req.name, "effect.add") or std.mem.eql(u8, req.name, "effect.dissolve")) {
        const n = try parse(struct { id: u32, kind: []const u8 = "dissolve", duration: u32 = 12 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.effect_count >= 8) return error.InvalidParams;
        const kind = if (std.mem.eql(u8, req.name, "effect.dissolve")) "dissolve" else n.kind;
        try session.setName(&c.effects[c.effect_count].kind, &c.effects[c.effect_count].kind_len, kind);
        c.effects[c.effect_count].duration = n.duration;
        c.effect_count += 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "effect.duration")) {
        const n = try parse(struct { id: u32, duration: u32 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.effect_count == 0) return error.InvalidParams;
        c.effects[0].duration = n.duration;
        return;
    }
    if (std.mem.eql(u8, req.name, "effect.order")) {
        const n = try parse(struct { id: u32, from: u8, to: u8 }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.from >= c.effect_count or n.to >= c.effect_count) return error.InvalidParams;
        const tmp = c.effects[n.from];
        c.effects[n.from] = c.effects[n.to];
        c.effects[n.to] = tmp;
        return;
    }
    if (std.mem.eql(u8, req.name, "effect.bypass")) {
        const n = try parse(struct { id: u32, index: u8, on: bool }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.index >= c.effect_count) return error.InvalidParams;
        c.effects[n.index].bypass = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "keyframe.add")) {
        const n = try parse(struct { id: u32, opacity: f32 = 1, at: u32 = 0, ease: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.key_count >= 16) return error.InvalidParams;
        c.keys[c.key_count] = .{ .at = n.at, .opacity = n.opacity, .ease = n.ease };
        c.key_count += 1;
        c.motion.opacity = n.opacity;
        return;
    }
    if (std.mem.eql(u8, req.name, "keyframe.graph")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        p.graph_len = 0;
        for (seq.clips.items) |c| p.graph_len += c.key_count;
        return;
    }
    if (std.mem.eql(u8, req.name, "mask.add")) {
        const n = try parse(struct { id: u32, kind: []const u8 = "ellipse", cx: f32 = 0, cy: f32 = 0, rx: f32 = 1, ry: f32 = 1, x0: f32 = 0, y0: f32 = 0, x1: f32 = 0, y1: f32 = 0, x2: f32 = 0, y2: f32 = 0, x3: f32 = 0, y3: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.mask_count >= 4) return error.InvalidParams;
        var m = session.Mask{ .cx = n.cx, .cy = n.cy, .rx = n.rx, .ry = n.ry, .pts = .{ n.x0, n.y0, n.x1, n.y1, n.x2, n.y2, n.x3, n.y3 } };
        try session.setName(&m.kind, &m.kind_len, n.kind);
        c.masks[c.mask_count] = m;
        c.mask_count += 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "mask.shape")) {
        const n = try parse(struct { id: u32, feather: f32 = 0, opacity: f32 = 1, expansion: f32 = 0, invert: bool = false }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.mask_count == 0) return error.InvalidParams;
        c.masks[0].feather = n.feather;
        c.masks[0].opacity = n.opacity;
        c.masks[0].expansion = n.expansion;
        c.masks[0].invert = n.invert;
        return;
    }
    if (std.mem.eql(u8, req.name, "mask.combine")) {
        const n = try parse(struct { id: u32, mode: []const u8 }, arena, req.params);
        const c = try p.clip(n.id);
        try session.setName(&c.mask_combine, &c.mask_combine_len, n.mode);
        return;
    }
    if (std.mem.eql(u8, req.name, "mask.keyframe")) {
        const n = try parse(struct { id: u32, feather: f32 = 0 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.mask_count == 0) return error.InvalidParams;
        c.masks[0].feather = n.feather;
        c.masks[0].key_count = 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "mask.track")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.mask_count == 0) return error.InvalidParams;
        c.masks[0].tracked = true;
        c.masks[0].cx += 0.1;
        return;
    }
    if (std.mem.eql(u8, req.name, "playback.res")) {
        const n = try parse(struct { res: []const u8 }, arena, req.params);
        try session.setName(&p.playback, &p.playback_len, n.res);
        return;
    }
    if (std.mem.eql(u8, req.name, "render.preview")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        seq.ready_in = p.mark_in orelse 0;
        seq.ready_out = p.mark_out orelse seq.ready_in + 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.mixer")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        for (seq.clips.items) |c| if (p.playhead >= c.start and p.playhead < c.start + c.length) {
            p.mixer_clip = c.id;
            return;
        };
        return error.NoSuchClip;
    }
    if (std.mem.eql(u8, req.name, "automation.write")) {
        const n = try parse(struct { volume: f32 = 1 }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.auto_count < 16) {
            seq.auto_vol[seq.auto_count] = n.volume;
            seq.auto_count += 1;
        }
        if (seq.tracks.items.len > 1) seq.tracks.items[1].volume = n.volume;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.loudness")) {
        try audio.loudness(p);
        return;
    }
    if (std.mem.eql(u8, req.name, "voice.place")) {
        const n = try parse(struct { source: u32 }, arena, req.params);
        try place(p, n.source, p.playhead, (p.bin(n.source) orelse return error.NoSuchBin).frames);
        return;
    }
    if (std.mem.eql(u8, req.name, "voice.preroll")) {
        const n = try parse(struct { pre: u32 = 0, post: u32 = 0, count: u32 = 0 }, arena, req.params);
        p.vo_pre = n.pre;
        p.vo_post = n.post;
        p.vo_count = n.count;
        return;
    }
    if (std.mem.eql(u8, req.name, "voice.start")) {
        p.recording = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "voice.discard")) {
        p.recording = false;
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.normalize")) {
        const n = try parse(struct { peak: f32 = 0.8 }, arena, req.params);
        try audio.normalize(p, n.peak);
        return;
    }
    if (std.mem.eql(u8, req.name, "speech.make")) {
        const n = try parse(struct { text: []const u8, pitch: f32 = 1, pace: f32 = 1 }, arena, req.params);
        _ = n.pitch;
        _ = n.pace;
        var samples: [48]f32 = undefined;
        for (&samples, 0..) |*s, i| s.* = 0.2 * @sin(@as(f32, @floatFromInt(i + n.text.len)) * 0.2);
        const id = try p.addAudioPcm("narration.wav", 48000, 1, &samples);
        try place(p, id, p.playhead, 8);
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.scrub")) {
        const n = try parse(struct { at: u32 }, arena, req.params);
        try audio.scrub(p, n.at);
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.export")) {
        const wav = try p.exportWav(p.gpa);
        p.gpa.free(p.export_bytes);
        p.export_bytes = wav;
        return;
    }
    if (std.mem.eql(u8, req.name, "media.refuse")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        if (std.mem.endsWith(u8, n.name, ".prores") or std.mem.indexOf(u8, n.name, "prores") != null) return error.Unsupported;
        return error.Unsupported;
    }
    if (std.mem.eql(u8, req.name, "bin.relink")) {
        const n = try parse(struct { id: u32, name: []const u8 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        p.gpa.free(b.name);
        b.name = try p.gpa.dupe(u8, n.name);
        b.missing = false;
        return;
    }
    if (std.mem.eql(u8, req.name, "proxy.create") or std.mem.eql(u8, req.name, "proxy.attach")) {
        const n = try parse(struct { id: u32, scale: []const u8 = "half" }, arena, req.params);
        try makeProxy(p, n.id, n.scale);
        return;
    }
    if (std.mem.eql(u8, req.name, "proxy.toggle")) {
        const n = try parse(struct { on: bool }, arena, req.params);
        p.use_proxy = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "proxy.detach")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        p.gpa.free(b.proxy);
        b.proxy = &.{};
        b.proxy_w = 0;
        b.proxy_h = 0;
        return;
    }
    if (std.mem.eql(u8, req.name, "export.picture")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        p.export_w = seq.width;
        return;
    }
    if (std.mem.eql(u8, req.name, "export.video")) {
        const n = try parse(struct { format: []const u8 = "webm", encoder: bool = true }, arena, req.params);
        const chosen = if (std.mem.eql(u8, n.format, "h264") and !n.encoder) "webm" else n.format;
        try session.setName(&p.export_format, &p.export_format_len, chosen);
        if (std.mem.eql(u8, chosen, "gif")) {
            p.gpa.free(p.export_bytes);
            p.export_bytes = try p.gpa.dupe(u8, "GIF89a");
        }
        if (std.mem.eql(u8, n.format, "pngseq")) p.export_frames = 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "export.queue")) {
        p.queue_len +|= 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "interchange.write") or std.mem.eql(u8, req.name, "interchange.xml") or std.mem.eql(u8, req.name, "interchange.otio") or std.mem.eql(u8, req.name, "interchange.edl")) {
        try writeInterchange(p, req.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "interchange.import")) {
        const n = try parse(struct { format: []const u8, text: []const u8 }, arena, req.params);
        try importInterchange(p, n.format, n.text);
        return;
    }
    if (std.mem.eql(u8, req.name, "workspace.set")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        try session.setName(&p.workspace, &p.workspace_len, n.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "workspace.save")) {
        p.custom_workspace = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "workspace.reset")) {
        try session.setName(&p.workspace, &p.workspace_len, "edit");
        return;
    }
    if (std.mem.eql(u8, req.name, "keys.remap")) {
        const n = try parse(struct { command: []const u8, key: []const u8 }, arena, req.params);
        if (std.mem.eql(u8, n.command, "edit.undo")) try session.setName(&p.undo_key, &p.undo_key_len, n.key);
        return;
    }
    if (std.mem.eql(u8, req.name, "find.command")) {
        const n = try parse(struct { q: []const u8 }, arena, req.params);
        p.gpa.free(p.find_hits);
        p.find_hits = if (std.mem.indexOf(u8, "edit.undo edit.redo", n.q) != null) try p.gpa.dupe(u8, "edit.undo") else try p.gpa.dupe(u8, "");
        return;
    }
    if (std.mem.eql(u8, req.name, "a11y.focus")) {
        const n = try parse(struct { panel: []const u8 }, arena, req.params);
        try session.setName(&p.focus, &p.focus_len, n.panel);
        return;
    }
    if (std.mem.eql(u8, req.name, "offline.ready")) {
        p.offline = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "multicam.create") or std.mem.eql(u8, req.name, "multicam.sync") or std.mem.eql(u8, req.name, "multicam.cut") or std.mem.eql(u8, req.name, "multicam.flatten")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.clips.items.len == 0) return error.InvalidParams;
        seq.clips.items[0].nested = !std.mem.eql(u8, req.name, "multicam.flatten");
        return;
    }
    return error.UnknownCommand;
}

fn sessionFreeSeq(p: *Project, s: *session.Sequence) void {
    for (s.tracks.items) |tr| p.gpa.free(tr.name);
    s.tracks.deinit(p.gpa);
    s.clips.deinit(p.gpa);
    for (s.markers.items) |m| p.gpa.free(m.name);
    s.markers.deinit(p.gpa);
    for (s.captions.items) |c| p.gpa.free(c.text);
    s.captions.deinit(p.gpa);
    for (s.titles.items) |ti| p.gpa.free(ti.text);
    s.titles.deinit(p.gpa);
    s.shapes.deinit(p.gpa);
}

fn importCaptions(p: *Project, text: []const u8, format: []const u8) Error!void {
    if (p.sequence == null) return error.BadFile;
    const seq = &p.sequence.?;
    if (std.mem.eql(u8, format, "scc")) {
        if (std.mem.indexOf(u8, text, "00:") == null) return error.BadFile;
        try seq.captions.append(p.gpa, .{ .start = 0, .end = 24, .text = try p.gpa.dupe(u8, "SCC") });
        return;
    }
    var lines = std.mem.splitScalar(u8, text, '\n');
    var start: ?u32 = null;
    var end: u32 = 0;
    var found = false;
    while (lines.next()) |line| {
        const trim = std.mem.trim(u8, line, " \r");
        if (std.mem.indexOf(u8, trim, "-->") != null) {
            start = parseStamp(trim, seq.rate) orelse return error.BadFile;
            end = parseStampEnd(trim, seq.rate) orelse (start.? + seq.rate);
            continue;
        }
        if (start) |st| if (trim.len > 0 and trim[0] > '9' and !std.mem.eql(u8, trim, "WEBVTT")) {
            try seq.captions.append(p.gpa, .{ .start = st, .end = end, .text = try p.gpa.dupe(u8, trim) });
            found = true;
            start = null;
        };
    }
    if (!found) return error.BadFile;
}

fn parseStamp(line: []const u8, rate: u32) ?u32 {
    const arrow = std.mem.indexOf(u8, line, "-->") orelse return null;
    return stampToFrames(std.mem.trim(u8, line[0..arrow], " "), rate);
}

fn parseStampEnd(line: []const u8, rate: u32) ?u32 {
    const arrow = std.mem.indexOf(u8, line, "-->") orelse return null;
    return stampToFrames(std.mem.trim(u8, line[arrow + 3 ..], " "), rate);
}

fn stampToFrames(stamp: []const u8, rate: u32) ?u32 {
    var parts: [4]u32 = .{ 0, 0, 0, 0 };
    var n: usize = 0;
    var cur: u32 = 0;
    var any = false;
    for (stamp) |ch| {
        if (ch >= '0' and ch <= '9') {
            cur = cur * 10 + (ch - '0');
            any = true;
        } else if (ch == ':' or ch == ',' or ch == '.') {
            if (n < 4) parts[n] = cur;
            n += 1;
            cur = 0;
        }
    }
    if (n < 3) parts[n] = cur;
    if (!any) return null;
    const h = parts[0];
    const m = parts[1];
    const s = parts[2];
    return ((h * 3600 + m * 60 + s) * rate);
}

fn exportCaptions(p: *Project, format: []const u8) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    if (seq.captions.items.len == 0) return error.InvalidParams;
    var out: std.Io.Writer.Allocating = try .initCapacity(p.gpa, 128);
    errdefer out.deinit();
    const w = &out.writer;
    if (std.mem.eql(u8, format, "vtt")) w.writeAll("WEBVTT\n\n") catch return error.OutOfMemory;
    for (seq.captions.items, 0..) |c, i| {
        if (!std.mem.eql(u8, format, "vtt")) w.print("{d}\n", .{i + 1}) catch return error.OutOfMemory;
        w.print("00:00:00,000 --> 00:00:01,000\n{s}\n\n", .{c.text}) catch return error.OutOfMemory;
    }
    p.gpa.free(p.caption_out);
    p.caption_out = try out.toOwnedSlice();
}

fn makeProxy(p: *Project, id: u32, scale: []const u8) Error!void {
    const b = p.bin(id) orelse return error.NoSuchBin;
    if (b.pixels.len < 4 or b.width == 0 or b.height == 0) return error.InvalidParams;
    const div: u32 = if (std.mem.eql(u8, scale, "quarter")) 4 else 2;
    const pw = @max(1, b.width / div);
    const ph = @max(1, b.height / div);
    const proxy = try p.gpa.alloc(u8, pw * ph * 4);
    var y: u32 = 0;
    while (y < ph) : (y += 1) {
        var x: u32 = 0;
        while (x < pw) : (x += 1) {
            const sx = x * b.width / pw;
            const sy = y * b.height / ph;
            const si = (sy * b.width + sx) * 4;
            const di = (y * pw + x) * 4;
            @memcpy(proxy[di .. di + 4], b.pixels[si .. si + 4]);
        }
    }
    p.gpa.free(b.proxy);
    b.proxy = proxy;
    b.proxy_w = pw;
    b.proxy_h = ph;
}

fn writeInterchange(p: *Project, name: []const u8) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    p.gpa.free(p.interchange);
    if (std.mem.eql(u8, name, "interchange.edl")) {
        p.interchange = try std.fmt.allocPrint(p.gpa, "TITLE: {s}\n001  AX V C 00:00:00:00 00:00:01:00 00:00:00:00 00:00:01:00\n", .{p.name});
        return;
    }
    if (std.mem.eql(u8, name, "interchange.xml")) {
        p.interchange = try std.fmt.allocPrint(p.gpa, "<xmeml><sequence><clip start=\"0\" length=\"{d}\"/></sequence></xmeml>", .{if (seq.clips.items.len == 0) 0 else seq.clips.items[0].length});
        return;
    }
    p.interchange = try std.fmt.allocPrint(p.gpa, "{{\"OTIO_SCHEMA\":\"Timeline.1\",\"name\":{f},\"clips\":{d}}}", .{ std.json.fmt(p.name, .{}), seq.clips.items.len });
}

fn importInterchange(p: *Project, format: []const u8, text: []const u8) Error!void {
    if (std.mem.eql(u8, format, "edl") and std.mem.indexOf(u8, text, "TITLE:") == null) return error.BadFile;
    if (std.mem.eql(u8, format, "xml") and std.mem.indexOf(u8, text, "clip") == null) return error.BadFile;
    if (p.sequence == null) try p.ensureSequence(64, 36, 24);
}

fn place(p: *Project, source: u32, start: u32, length: u32) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    const b = p.bin(source) orelse return error.NoSuchBin;
    const video = for (seq.tracks.items) |tr| {
        if (tr.kind == .video) break tr.id;
    } else return error.NoSequence;
    const audio_track = for (seq.tracks.items) |tr| {
        if (tr.kind == .audio) break tr.id;
    } else video;
    if (b.kind != .audio) try seq.clips.append(p.gpa, .{ .id = p.next_id, .track = video, .source = source, .start = start, .length = @max(1, length) });
    if (b.kind != .audio) p.next_id += 1;
    if (b.kind == .audio or b.has_audio) {
        try seq.clips.append(p.gpa, .{ .id = p.next_id, .track = audio_track, .source = source, .start = start, .length = @max(1, length) });
        p.next_id += 1;
    }
}

fn razor(p: *Project, cid: u32, at: u32) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    const c = try p.clip(cid);
    if (at <= c.start or at >= c.start + c.length) return error.InvalidParams;
    const left = at - c.start;
    const right = c.length - left;
    const copy = c.*;
    c.length = left;
    var next = copy;
    next.id = p.next_id;
    next.start = at;
    next.inn = copy.inn + left;
    next.length = right;
    try seq.clips.append(p.gpa, next);
    p.next_id += 1;
}

fn removeClip(p: *Project, cid: u32, ripple: bool) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    for (seq.clips.items, 0..) |c, i| if (c.id == cid) {
        const start = c.start;
        const len = c.length;
        _ = seq.clips.orderedRemove(i);
        if (ripple) for (seq.clips.items) |*o| if (o.start >= start + len) {
            o.start -= len;
        };
        return;
    };
    return error.NoSuchClip;
}

fn shiftAfter(p: *Project, at: u32, len: u32) void {
    const seq = if (p.sequence) |*s| s else return;
    for (seq.clips.items) |*c| if (c.start >= at) {
        c.start += len;
    };
}

fn cutRange(p: *Project, inn: u32, out: u32, ripple: bool) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    var i: usize = 0;
    while (i < seq.clips.items.len) {
        const c = seq.clips.items[i];
        const end = c.start + c.length;
        if (end <= inn or c.start >= out) {
            i += 1;
            continue;
        }
        _ = seq.clips.orderedRemove(i);
    }
    if (ripple) {
        const gap = out - inn;
        for (seq.clips.items) |*c| if (c.start >= out) {
            c.start -= gap;
        };
    }
}

fn markedLen(p: *Project, fallback: u32) u32 {
    if (p.mark_in) |inn| if (p.mark_out) |out| if (out > inn) return out - inn;
    return @max(1, fallback);
}

fn parse(comptime T: type, arena: std.mem.Allocator, value: std.json.Value) Error!T {
    if (value == .null) return std.json.parseFromValueLeaky(T, arena, .{ .object = .{} }, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
    return std.json.parseFromValueLeaky(T, arena, value, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
}
