//! Open documents and their history. Every change runs on a copy that replaces the original only
//! when it succeeds.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const filter = @import("filter.zig");
const merge = @import("merge.zig");
const paint = @import("paint.zig");
const Carve = @import("carve.zig").Carve;
const Warp = @import("reshape.zig").Warp;
const select = @import("select.zig");
const style = @import("style.zig");

pub const max_entries = 101;
/// Undo history gives up its oldest entries above this much pixel data.
pub const history_bytes = 1536 * 1024 * 1024;
/// This many steps stay, because the documents alone can be larger than that.
pub const least_steps = 5;

const Entry = struct {
    doc: Document,
    label: []const u8,
    coalesce: u64,
    /// Names this state for as long as it is kept.
    serial: u32,
};

pub const Open = struct {
    id: u32,
    name: []u8,
    entries: std.ArrayList(Entry) = .empty,
    pos: usize = 0,
    /// Counts changes, including undo and redo.
    revision: u32 = 0,
    /// The number of the next state.
    next: u32 = 1,

    pub fn current(o: *Open) *Document {
        return &o.entries.items[o.pos].doc;
    }

    /// The state that a brush brings back, or null when it needs none.
    pub fn past(o: *Open, b: paint.Brush) doc.Error!?*Document {
        if (b.effect != .history) return null;
        for (o.entries.items[0 .. o.pos + 1]) |*e| if (e.serial == b.past) return &e.doc;
        return error.NotThen;
    }

    fn deinit(o: *Open, gpa: Allocator) void {
        for (o.entries.items) |*e| e.doc.deinit(gpa);
        o.entries.deinit(gpa);
        gpa.free(o.name);
    }
};

/// The part of a command that takes long enough to be cut into steps.
pub const Work = union(enum) {
    none,
    filter: filter.Run,
    fill: paint.Fill,
    merge: merge.Merge,
    warp: Warp,
    carve: Carve,
    /// A fill of the area that a search is still looking for.
    bucket: struct { search: select.Search, brush: paint.Brush },

    fn deinit(w: *Work, gpa: Allocator) void {
        switch (w.*) {
            .none => {},
            .bucket => |*b| b.search.deinit(gpa),
            inline else => |*v| v.deinit(gpa),
        }
    }

    fn progress(w: *const Work, d: *Document) f64 {
        return switch (w.*) {
            .none => 1,
            .filter => |*f| f.progress(),
            .merge => |*m| m.progress(),
            .warp => |*v| v.progress(d),
            .carve => |*v| v.progress(),
            // The search takes a small part of the time.
            .fill => |*f| if (f.shape != null) 0.2 + 0.8 * f.progress(d) else f.progress(d),
            .bucket => |*b| 0.2 * b.search.progress(),
        };
    }

    fn step(w: *Work, gpa: Allocator, d: *Document) doc.Error!bool {
        switch (w.*) {
            .none => return true,
            .filter => |*f| return f.step(gpa, d),
            .fill => |*f| return f.step(gpa, d),
            .merge => |*m| return m.step(gpa, d),
            .warp => |*v| return v.step(gpa, d),
            .carve => |*v| return v.step(gpa, d),
            .bucket => |*b| {
                if (!try b.search.step(gpa, d)) return false;
                const next: Work = .{ .fill = try .init(gpa, d, b.brush, b.search.buf, null) };
                w.deinit(gpa);
                w.* = next;
                return false;
            },
        }
    }
};

/// A command at work on its own copy of the document, which nobody sees until it is finished.
pub const Change = struct {
    doc: Document,
    label: []const u8,
    coalesce: u64,
    /// Whether this replaces the newest state instead of following it.
    replace: bool,
    work: Work,
    effects: ?style.Refresh = null,
    /// Whether this is the end of a stroke, which stays on screen meanwhile.
    stroke: bool = false,

    pub fn deinit(c: *Change, gpa: Allocator) void {
        c.work.deinit(gpa);
        if (c.effects) |*e| e.deinit(gpa);
        c.doc.deinit(gpa);
    }

    /// From 0 to 1.
    pub fn progress(c: *Change) f64 {
        const styled = for (c.doc.nodes.items) |*n| {
            if (n.style != null or n.filters.len > 0) break true;
        } else false;
        if (c.effects) |*e| return if (styled) 0.5 + e.progress(&c.doc) / 2 else 1;
        const part = c.work.progress(&c.doc);
        return if (styled) part / 2 else part;
    }

    /// Returns whether the copy is finished.
    pub fn step(c: *Change, gpa: Allocator) doc.Error!bool {
        if (c.effects) |*e| return e.step(gpa, &c.doc);
        if (try c.work.step(gpa, &c.doc)) {
            try c.doc.settle(gpa);
            c.effects = .{};
        }
        return false;
    }
};

pub const Session = struct {
    gpa: Allocator,
    docs: std.ArrayList(Open) = .empty,
    active: usize = 0,
    next_id: u32 = 1,
    stroke: ?struct {
        stroke: paint.Stroke,
        doc: Document,
        /// Whether the layer's effects have to be drawn again before anyone looks.
        stale: bool = false,
    } = null,
    /// A change that is made in steps. Until it is finished, nothing else can change.
    change: ?Change = null,

    pub fn deinit(s: *Session) void {
        s.cancelStroke();
        s.cancelChange();
        for (s.docs.items) |*d| d.deinit(s.gpa);
        s.docs.deinit(s.gpa);
    }

    pub fn open(s: *Session) doc.Error!*Open {
        if (s.docs.items.len == 0) return error.NoDocument;
        return &s.docs.items[s.active];
    }

    /// Fails while something else is being changed.
    pub fn idle(s: *const Session) doc.Error!void {
        if (s.stroke != null) return error.Busy;
        if (s.change != null) return error.Working;
    }

    /// What should be on screen, including a stroke in progress.
    pub fn visible(s: *Session) doc.Error!*Document {
        if (s.stroke) |*k| {
            // Many points can arrive between two frames, so effects follow only when they are seen.
            if (k.stale and k.stroke.brush.target != .selection) try style.updateUp(s.gpa, &k.doc, k.stroke.brush.layer);
            k.stale = false;
            return &k.doc;
        }
        if (s.change) |*c| if (c.stroke) return &c.doc;
        return (try s.open()).current();
    }

    /// Takes ownership of `d`, also on failure.
    pub fn addDocument(s: *Session, d: Document, name: []const u8) !void {
        var owned = d;
        errdefer owned.deinit(s.gpa);
        try s.idle();
        var o: Open = .{ .id = s.next_id, .name = try s.gpa.dupe(u8, name) };
        errdefer s.gpa.free(o.name);
        try o.entries.ensureTotalCapacity(s.gpa, 1);
        errdefer o.entries.deinit(s.gpa);
        try s.docs.ensureUnusedCapacity(s.gpa, 1);
        o.entries.appendAssumeCapacity(.{ .doc = owned, .label = "Open", .coalesce = 0, .serial = 0 });
        s.docs.appendAssumeCapacity(o);
        s.next_id += 1;
        s.active = s.docs.items.len - 1;
    }

    pub fn close(s: *Session, id: u32) !void {
        try s.idle();
        for (s.docs.items, 0..) |*o, i| if (o.id == id) {
            o.deinit(s.gpa);
            _ = s.docs.orderedRemove(i);
            if (s.active > i or s.active >= s.docs.items.len) s.active -|= 1;
            return;
        };
        return error.NoDocument;
    }

    pub fn activate(s: *Session, id: u32) !void {
        try s.idle();
        for (s.docs.items, 0..) |o, i| if (o.id == id) {
            s.active = i;
            return;
        };
        return error.NoDocument;
    }

    /// Moves a document to `to`, which is its place after the move.
    pub fn order(s: *Session, id: u32, to: usize) !void {
        try s.idle();
        if (to >= s.docs.items.len) return error.NoDocument;
        var from: usize = 0;
        var found = false;
        for (s.docs.items, 0..) |o, i| if (o.id == id) {
            from = i;
            found = true;
            break;
        };
        if (!found) return error.NoDocument;
        if (from == to) return;
        const active_id = s.docs.items[s.active].id;
        const item = s.docs.orderedRemove(from);
        try s.docs.insert(s.gpa, to, item);
        for (s.docs.items, 0..) |o, i| if (o.id == active_id) {
            s.active = i;
            break;
        };
    }

    /// Records a changed copy as the newest state. Takes ownership of `d`, also on failure.
    pub fn commit(s: *Session, d: Document, label: []const u8, coalesce: u64) !void {
        var owned = d;
        errdefer owned.deinit(s.gpa);
        const o = try s.open();
        try o.entries.ensureTotalCapacity(s.gpa, o.pos + 2);
        while (o.entries.items.len > o.pos + 1) {
            var e = o.entries.pop().?;
            e.doc.deinit(s.gpa);
        }
        const last = &o.entries.items[o.pos];
        if (coalesce != 0 and last.coalesce == coalesce) {
            last.doc.deinit(s.gpa);
            last.doc = owned;
        } else {
            o.entries.appendAssumeCapacity(.{ .doc = owned, .label = label, .coalesce = coalesce, .serial = o.next });
            o.next += 1;
            o.pos += 1;
        }
        o.revision += 1;
        while (o.pos > 0 and (o.entries.items.len > max_entries or (o.pos > least_steps and tile.live_bytes > history_bytes))) {
            var e = o.entries.orderedRemove(0);
            e.doc.deinit(s.gpa);
            o.pos -= 1;
        }
    }

    /// Forgets every state but the current one, to make room.
    pub fn clearHistory(s: *Session) !void {
        try s.idle();
        const o = try s.open();
        const list = o.entries.items;
        std.mem.swap(Entry, &list[0], &list[o.pos]);
        for (list[1..]) |*e| e.doc.deinit(s.gpa);
        o.entries.shrinkRetainingCapacity(1);
        list[0].coalesce = 0;
        o.pos = 0;
    }

    pub fn undo(s: *Session) !void {
        try s.idle();
        const o = try s.open();
        if (o.pos == 0) return error.NothingToUndo;
        o.entries.items[o.pos].coalesce = 0;
        o.pos -= 1;
        o.entries.items[o.pos].coalesce = 0;
        o.revision += 1;
    }

    pub fn redo(s: *Session) !void {
        try s.idle();
        const o = try s.open();
        if (o.pos + 1 >= o.entries.items.len) return error.NothingToRedo;
        o.pos += 1;
        o.entries.items[o.pos].coalesce = 0;
        o.revision += 1;
    }

    pub fn beginStroke(s: *Session, brush: paint.Brush) !void {
        try s.idle();
        const o = try s.open();
        var d = try o.current().clone(s.gpa);
        errdefer d.deinit(s.gpa);
        s.stroke = .{ .stroke = try .begin(s.gpa, &d, brush, try o.past(brush)), .doc = d };
    }

    pub fn strokePoint(s: *Session, x: f32, y: f32, pressure: f32) !void {
        const k = &(s.stroke orelse return error.InvalidParams);
        k.stale = true;
        try k.stroke.point(s.gpa, &k.doc, x, y, pressure);
    }

    pub fn endStroke(s: *Session) !void {
        try s.leaveStroke();
        while (!try s.stepChange()) {}
    }

    /// Ends a stroke and leaves a change that draws what slow filters left out.
    pub fn leaveStroke(s: *Session) !void {
        const k = &(s.stroke orelse return error.InvalidParams);
        const label = k.stroke.label();
        k.stroke.finish(s.gpa, &k.doc) catch |e| {
            s.cancelStroke();
            return e;
        };
        k.stroke.deinit(s.gpa);
        const d = k.doc;
        s.stroke = null;
        s.change = .{ .doc = d, .label = label, .coalesce = 0, .replace = false, .work = .none, .stroke = true };
    }

    pub fn cancelStroke(s: *Session) void {
        if (s.stroke) |*k| {
            k.stroke.deinit(s.gpa);
            k.doc.deinit(s.gpa);
            s.stroke = null;
        }
    }

    /// Works on the change for a few milliseconds. Returns whether it is finished and recorded.
    pub fn stepChange(s: *Session) doc.Error!bool {
        const c = &(s.change orelse return error.InvalidParams);
        errdefer s.cancelChange();
        if (!try c.step(s.gpa)) return false;
        try s.finishChange();
        return true;
    }

    fn finishChange(s: *Session) !void {
        const c = &s.change.?;
        c.work.deinit(s.gpa);
        c.effects.?.deinit(s.gpa);
        const done = c.*;
        s.change = null;
        const o = try s.open();
        // Recording drops everything after the current state, so stepping back replaces it.
        if (done.replace) o.pos -= 1;
        try s.commit(done.doc, done.label, done.coalesce);
    }

    pub fn cancelChange(s: *Session) void {
        if (s.change) |*c| c.deinit(s.gpa);
        s.change = null;
    }
};
