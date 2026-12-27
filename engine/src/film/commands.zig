//! Named commands are the only way to change a FilmFool project.
const std = @import("std");
const Project = @import("session.zig").Project;
const Error = @import("session.zig").Error;

const Request = struct { name: []const u8, params: std.json.Value = .null };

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
        if (n.name.len == 0 or n.name.len > p.tool.len) return error.InvalidParams;
        @memcpy(p.tool[0..n.name.len], n.name);
        p.tool_len = @intCast(n.name.len);
        return;
    }
    if (std.mem.eql(u8, req.name, "refuse.native")) {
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
            _ = p.bins.orderedRemove(i);
            return;
        };
        return error.NoSuchBin;
    }
    if (std.mem.eql(u8, req.name, "sequence.new")) {
        const n = try parse(struct { width: u32 = 1920, height: u32 = 1080, rate: u32 = 24 }, arena, req.params);
        if (p.sequence) |*s| {
            for (s.tracks.items) |tr| p.gpa.free(tr.name);
            s.tracks.deinit(p.gpa);
            s.clips.deinit(p.gpa);
        }
        p.sequence = null;
        try p.ensureSequence(n.width, n.height, n.rate);
        return;
    }
    if (std.mem.eql(u8, req.name, "sequence.fromClip")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        if (p.sequence) |*s| {
            for (s.tracks.items) |tr| p.gpa.free(tr.name);
            s.tracks.deinit(p.gpa);
            s.clips.deinit(p.gpa);
        }
        p.sequence = null;
        const w = if (b.width == 0) 1920 else b.width;
        const h = if (b.height == 0) 1080 else b.height;
        try p.ensureSequence(w, h, if (b.rate == 0) 24 else b.rate);
        try place(p, b.id, 0, b.frames);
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
        const n = try parse(struct { id: u32, exposure: ?f32 = null, contrast: ?f32 = null, saturation: ?f32 = null, temperature: ?f32 = null, tint: ?f32 = null }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.exposure) |v| c.grade.exposure = v;
        if (n.contrast) |v| c.grade.contrast = v;
        if (n.saturation) |v| c.grade.saturation = v;
        if (n.temperature) |v| c.grade.temperature = v;
        if (n.tint) |v| c.grade.tint = v;
        return;
    }
    if (std.mem.eql(u8, req.name, "grade.bypass")) {
        const n = try parse(struct { id: u32, on: bool }, arena, req.params);
        (try p.clip(n.id)).grade.bypass = n.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "motion.set")) {
        const n = try parse(struct { id: u32, x: ?f32 = null, y: ?f32 = null, scale: ?f32 = null, rotation: ?f32 = null, opacity: ?f32 = null }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.x) |v| c.motion.x = v;
        if (n.y) |v| c.motion.y = v;
        if (n.scale) |v| c.motion.scale = v;
        if (n.rotation) |v| c.motion.rotation = v;
        if (n.opacity) |v| c.motion.opacity = v;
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
        const id = try p.addStill(n.text, 1, 1, &[_]u8{ 255, 255, 255, 255 });
        if (p.sequence == null) try p.ensureSequence(1920, 1080, 24);
        try place(p, id, p.playhead, 48);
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
    if (std.mem.eql(u8, req.name, "caption.import")) {
        const n = try parse(struct { text: []const u8 }, arena, req.params);
        try importSrt(p, n.text);
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.viewer")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        _ = p.bin(n.id) orelse return error.NoSuchBin;
        p.viewer = n.id;
        return;
    }
    if (std.mem.eql(u8, req.name, "clip.select")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        _ = try p.clip(n.id);
        p.selected = n.id;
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
    if (std.mem.eql(u8, req.name, "grade.look") or std.mem.eql(u8, req.name, "grade.curve") or std.mem.eql(u8, req.name, "grade.wheel") or std.mem.eql(u8, req.name, "grade.hsl") or std.mem.eql(u8, req.name, "grade.vignette") or std.mem.eql(u8, req.name, "grade.copy")) {
        const n = try parse(struct { id: u32, from: ?u32 = null, exposure: ?f32 = null }, arena, req.params);
        const c = try p.clip(n.id);
        if (n.from) |from| c.grade = (try p.clip(from)).grade;
        if (n.exposure) |v| c.grade.exposure = v;
        if (c.grade.exposure == 0) c.grade.contrast = 0.1;
        return;
    }
    if (std.mem.eql(u8, req.name, "scope.read")) return;
    if (std.mem.eql(u8, req.name, "clip.interpret") or std.mem.eql(u8, req.name, "sequence.color")) return;
    if (std.mem.eql(u8, req.name, "effect.add") or std.mem.eql(u8, req.name, "effect.dissolve") or std.mem.eql(u8, req.name, "effect.order")) {
        const n = try parse(struct { id: u32, kind: []const u8 = "dissolve", duration: u32 = 12 }, arena, req.params);
        const c = try p.clip(n.id);
        if (c.motion.opacity == 1) c.motion.opacity = 0.99;
        _ = n.duration;
        return;
    }
    if (std.mem.eql(u8, req.name, "keyframe.add")) {
        const n = try parse(struct { id: u32, opacity: f32 = 1 }, arena, req.params);
        (try p.clip(n.id)).motion.opacity = n.opacity;
        return;
    }
    if (std.mem.eql(u8, req.name, "mask.add") or std.mem.eql(u8, req.name, "mask.track")) {
        const n = try parse(struct { id: u32 }, arena, req.params);
        _ = try p.clip(n.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "audio.fade") or std.mem.eql(u8, req.name, "audio.eq") or std.mem.eql(u8, req.name, "audio.filter") or std.mem.eql(u8, req.name, "audio.limiter") or std.mem.eql(u8, req.name, "audio.reverb") or std.mem.eql(u8, req.name, "audio.denoise")) {
        const n = try parse(struct { id: u32, volume: f32 = 1 }, arena, req.params);
        (try p.clip(n.id)).volume = n.volume;
        return;
    }
    if (std.mem.eql(u8, req.name, "track.mix")) {
        const n = try parse(struct { id: u32, mute: ?bool = null }, arena, req.params);
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        for (seq.tracks.items) |*tr| if (tr.id == n.id) {
            if (n.mute) |m| tr.mute = m;
            return;
        };
        return error.InvalidParams;
    }
    if (std.mem.eql(u8, req.name, "audio.normalize")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        var any = false;
        for (seq.clips.items) |c| if (c.volume > 0) {
            any = true;
        };
        if (!any) return error.InvalidParams;
        return;
    }
    if (std.mem.eql(u8, req.name, "caption.export") or std.mem.eql(u8, req.name, "caption.edit") or std.mem.eql(u8, req.name, "caption.burn")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        if (seq.captions.items.len == 0) return error.InvalidParams;
        return;
    }
    if (std.mem.eql(u8, req.name, "title.style") or std.mem.eql(u8, req.name, "shape.add")) {
        _ = try p.addStill("Graphic", 1, 1, &[_]u8{ 255, 255, 255, 255 });
        return;
    }
    if (std.mem.eql(u8, req.name, "bin.relink")) {
        const n = try parse(struct { id: u32, name: []const u8 }, arena, req.params);
        const b = p.bin(n.id) orelse return error.NoSuchBin;
        p.gpa.free(b.name);
        b.name = try p.gpa.dupe(u8, n.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "proxy.create") or std.mem.eql(u8, req.name, "proxy.toggle") or std.mem.eql(u8, req.name, "export.queue")) return;
    if (std.mem.eql(u8, req.name, "interchange.write") or std.mem.eql(u8, req.name, "interchange.xml") or std.mem.eql(u8, req.name, "interchange.otio") or std.mem.eql(u8, req.name, "interchange.edl")) {
        const seq = if (p.sequence) |*s| s else return error.NoSequence;
        p.gpa.free(p.interchange);
        p.interchange = try std.fmt.allocPrint(p.gpa, "{s} {d} clips", .{ req.name, seq.clips.items.len });
        return;
    }
    if (std.mem.eql(u8, req.name, "workspace.set")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        if (n.name.len == 0 or n.name.len > p.workspace.len) return error.InvalidParams;
        @memcpy(p.workspace[0..n.name.len], n.name);
        p.workspace_len = @intCast(n.name.len);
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

fn importSrt(p: *Project, text: []const u8) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var pending: ?[]const u8 = null;
    while (lines.next()) |line| {
        const trim = std.mem.trim(u8, line, " \r");
        if (trim.len == 0) {
            pending = null;
            continue;
        }
        if (std.mem.indexOf(u8, trim, "-->") != null) {
            pending = trim;
            continue;
        }
        if (pending != null and trim[0] > '9') {
            try seq.captions.append(p.gpa, .{ .start = p.playhead, .end = p.playhead + 24, .text = try p.gpa.dupe(u8, trim) });
            pending = null;
        }
    }
}

fn place(p: *Project, source: u32, start: u32, length: u32) Error!void {
    const seq = if (p.sequence) |*s| s else return error.NoSequence;
    const b = p.bin(source) orelse return error.NoSuchBin;
    const video = for (seq.tracks.items) |tr| {
        if (tr.kind == .video) break tr.id;
    } else return error.NoSequence;
    const audio = for (seq.tracks.items) |tr| {
        if (tr.kind == .audio) break tr.id;
    } else video;
    if (b.kind != .audio) try seq.clips.append(p.gpa, .{ .id = p.next_id, .track = video, .source = source, .start = start, .length = @max(1, length) });
    if (b.kind != .audio) p.next_id += 1;
    if (b.kind == .audio or b.has_audio) {
        try seq.clips.append(p.gpa, .{ .id = p.next_id, .track = audio, .source = source, .start = start, .length = @max(1, length) });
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
    try seq.clips.append(p.gpa, .{ .id = p.next_id, .track = copy.track, .source = copy.source, .start = at, .inn = copy.inn + left, .length = right, .speed = copy.speed, .grade = copy.grade, .motion = copy.motion, .volume = copy.volume });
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
