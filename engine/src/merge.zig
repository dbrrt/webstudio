//! Joining layers into one, tile by tile, by drawing them on their own with the reference compositor.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Rect = tile.Rect;
const composite = @import("composite.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const transform = @import("transform.zig");

pub const Merge = struct {
    /// Holds only the layers to draw.
    source: Document,
    /// The layer that becomes the result, or null to add one on top.
    into: ?u32,
    /// Layers that are part of the result, and go away.
    gone: std.ArrayList(u32) = .empty,
    /// Aligned to tiles, so that each step makes one.
    area: Rect,
    /// Limits the result.
    limit: Rect,
    at: usize = 0,
    out: tile.Plane = .{ .bpp = 4 },
    buf: []u16,

    /// Joins the whole image, or adds the result as a copy.
    pub fn all(gpa: Allocator, d: *const Document, copy: bool) doc.Error!Merge {
        var ids: std.ArrayList(u32) = .empty;
        defer ids.deinit(gpa);
        for (d.nodes.items) |*n| {
            if (n.locked and !copy) return error.LayerLocked;
            if (n.parent == 0) try ids.append(gpa, n.id);
        }
        if (ids.items.len == 0) return error.NoSuchLayer;
        return init(gpa, d, ids.items, d.canvas(), copy);
    }

    /// Joins everything inside a layer: a group's contents, its mask and its effects.
    pub fn inside(gpa: Allocator, d: *const Document, id: u32) doc.Error!Merge {
        if ((try d.node(id)).kind == .adjustment) return error.NotPaintable;
        try ready(d, &.{id});
        return init(gpa, d, &.{id}, null, false);
    }

    /// Joins a layer with the one below. Both sides take along what is clipped to them, unless the layer
    /// is itself clipped: then only the next one below is needed.
    pub fn down(gpa: Allocator, d: *const Document, id: u32) doc.Error!Merge {
        const top = try d.index(id);
        const clipped = d.base(top) != null;
        var ids: std.ArrayList(u32) = .empty;
        defer ids.deinit(gpa);
        var lowest = d.below(top) orelse return error.NothingBelow;
        if (!clipped) if (d.base(lowest)) |b| {
            lowest = b;
        };
        if (d.nodes.items[lowest].kind == .adjustment) return error.NotPaintable;
        var at: ?usize = lowest;
        while (at) |i| : (at = d.above(i)) {
            if (i > top and (clipped or d.base(i) == null)) break;
            try ids.append(gpa, d.nodes.items[i].id);
        }
        try ready(d, ids.items);
        return init(gpa, d, ids.items, null, false);
    }

    fn ready(d: *const Document, ids: []const u32) doc.Error!void {
        for (ids) |id| {
            if (!(try d.node(id)).visible) return error.LayerHidden;
            for (d.nodes.items) |*n| if (n.locked and d.inside(n.id, id)) return error.LayerLocked;
            if ((try d.node(id)).lock_pixels) return error.PixelsLocked;
        }
    }

    /// `ids` are siblings, lowest first.
    fn init(gpa: Allocator, d: *const Document, ids: []const u32, limit: ?Rect, copy: bool) doc.Error!Merge {
        var m: Merge = .{ .source = try d.clone(gpa), .into = if (copy) null else ids[0], .area = undefined, .limit = undefined, .buf = &.{} };
        errdefer m.deinit(gpa);
        const s = &m.source;
        var i: usize = 0;
        while (i < s.nodes.items.len) {
            const n = &s.nodes.items[i];
            const wanted = for (ids) |id| {
                if (d.inside(n.id, id)) break true;
            } else false;
            if (wanted) i += 1 else {
                var old = s.nodes.orderedRemove(i);
                old.deinit(gpa);
            }
        }
        for (ids) |id| (try s.node(id)).parent = 0;
        // Its blend mode stays with the result, and applies to what lies below that.
        (try s.node(ids[0])).mode = .normal;
        if (!copy) try m.gone.appendSlice(gpa, ids[1..]);
        m.limit = limit orelse extent(s);
        const x0 = @divFloor(m.limit.x, tile.size) * tile.size;
        const y0 = @divFloor(m.limit.y, tile.size) * tile.size;
        m.area = .{ .x = x0, .y = y0, .w = m.limit.x + m.limit.w - x0, .h = m.limit.y + m.limit.h - y0 };
        m.out.deep = d.deep;
        m.buf = try gpa.alloc(u16, tile.size * tile.size * 4);
        return m;
    }

    /// Everything that layers can show, unless that is too large for a document.
    fn extent(d: *const Document) Rect {
        var lo: [2]i32 = @splat(std.math.maxInt(i32));
        var hi: [2]i32 = @splat(std.math.minInt(i32));
        for (d.nodes.items) |*n| {
            for ([4]?*const tile.Plane{ n.shown(), if (n.drawn) |*s| &s.behind[0] else null, if (n.drawn) |*s| &s.behind[1] else null, if (n.drawn) |*s| &s.behind[2] else null }) |p| {
                const c = transform.content(p orelse continue) orelse continue;
                lo = .{ @min(lo[0], c.x + n.x), @min(lo[1], c.y + n.y) };
                hi = .{ @max(hi[0], c.x + n.x + c.w), @max(hi[1], c.y + n.y + c.h) };
            }
        }
        if (hi[0] <= lo[0]) return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        const r: Rect = .{ .x = lo[0], .y = lo[1], .w = hi[0] - lo[0], .h = hi[1] - lo[1] };
        doc.checkSize(r.w, r.h) catch return r.intersect(d.canvas());
        return r;
    }

    pub fn deinit(m: *Merge, gpa: Allocator) void {
        m.source.deinit(gpa);
        m.gone.deinit(gpa);
        m.out.deinit(gpa);
        gpa.free(m.buf);
    }

    fn total(m: *const Merge) [2]usize {
        return .{ std.math.divCeil(usize, @intCast(m.area.w), tile.size) catch unreachable, std.math.divCeil(usize, @intCast(m.area.h), tile.size) catch unreachable };
    }

    pub fn progress(m: *const Merge) f64 {
        const n = m.total();
        return if (n[0] * n[1] == 0) 1 else @as(f64, @floatFromInt(m.at)) / @as(f64, @floatFromInt(n[0] * n[1]));
    }

    /// Returns whether the result is in place.
    pub fn step(m: *Merge, gpa: Allocator, d: *Document) doc.Error!bool {
        const n = m.total();
        if (m.at < n[0] * n[1]) {
            const x: i32 = @intCast(m.at % n[0]);
            const y: i32 = @intCast(m.at / n[0]);
            const r = m.limit.intersect(.{ .x = m.area.x + x * tile.size, .y = m.area.y + y * tile.size, .w = tile.size, .h = tile.size });
            const px = m.buf[0..@intCast(r.w * r.h * 4)];
            try composite.renderAs(gpa, &m.source, r, u16, px);
            m.at += 1;
            if (!std.mem.allEqual(u16, px, 0)) try m.out.writeWide(gpa, r, px);
            return false;
        }
        if (m.into) |id| {
            for (m.gone.items) |g| d.remove(gpa, g);
            while (for (d.nodes.items) |*c| {
                if (c.parent == id) break c.id;
            } else null) |c| d.remove(gpa, c);
            const old = try d.node(id);
            const now: doc.Node = .{ .id = id, .parent = old.parent, .kind = .pixel, .name = old.name, .mode = old.mode, .clip = old.clip, .pixels = m.out };
            old.name = &.{};
            old.deinit(gpa);
            old.* = now;
            d.active = id;
        } else {
            d.active = 0;
            (try d.add(gpa, .pixel, doc.word("Merged copy"))).pixels = m.out;
        }
        m.out = .{ .bpp = 4 };
        return true;
    }
};
