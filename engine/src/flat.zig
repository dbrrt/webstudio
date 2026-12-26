//! What a group with effects holds, as one picture. Its effects are drawn from that as if it were a layer.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const composite = @import("composite.zig");
const commands = @import("commands.zig");
const doc = @import("document.zig");

pub const Flat = struct {
    plane: Plane = .{ .bpp = 4 },
    /// What each tile was drawn from.
    made: std.AutoHashMapUnmanaged(tile.Key, u64) = .empty,

    pub fn deinit(f: *Flat, gpa: Allocator) void {
        f.plane.deinit(gpa);
        f.made.deinit(gpa);
    }

    pub fn clone(f: *const Flat, gpa: Allocator) !Flat {
        var plane = try f.plane.clone(gpa);
        errdefer plane.deinit(gpa);
        return .{ .plane = plane, .made = try f.made.clone(gpa) };
    }
};

/// One node in the group, with where it is relative to the group.
const Part = struct { node: *const doc.Node, by: [2]i32, settings: u64, everywhere: bool };

/// Draws the tiles again whose content changed. The document must not change in between.
pub const Update = struct {
    parts: std.ArrayList(Part) = .empty,
    keys: std.AutoArrayHashMapUnmanaged(tile.Key, void) = .empty,
    at: usize = 0,
    started: bool = false,

    pub fn deinit(u: *Update, gpa: Allocator) void {
        u.parts.deinit(gpa);
        u.keys.deinit(gpa);
    }

    pub fn progress(u: *const Update) f64 {
        return if (u.keys.count() == 0) 0 else @as(f64, @floatFromInt(u.at)) / @as(f64, @floatFromInt(u.keys.count()));
    }

    /// Returns whether the picture is up to date.
    pub fn step(u: *Update, gpa: Allocator, d: *const doc.Document, n: *doc.Node) doc.Error!bool {
        if (n.flat == null) n.flat = .{};
        const f = &n.flat.?;
        if (!u.started) {
            u.started = true;
            try u.start(gpa, d, n);
            return u.keys.count() == 0;
        }
        var drawn: usize = 0;
        while (u.at < u.keys.count() and drawn < 2) : (u.at += 1) {
            const k = u.keys.keys()[u.at];
            const now = u.content(k) orelse {
                _ = f.made.remove(k);
                drop(gpa, &f.plane, k);
                continue;
            };
            if (f.made.get(k) == now) continue;
            try draw(gpa, d, n, k);
            try f.made.put(gpa, k, now);
            drawn += 1;
        }
        return u.at == u.keys.count();
    }

    fn start(u: *Update, gpa: Allocator, d: *const doc.Document, n: *const doc.Node) !void {
        for (d.nodes.items) |*m| {
            if (m == n or !d.inside(m.id, n.id) or inPicture(d, m, n.id)) continue;
            const loose = m.kind == .adjustment or m.kind == .group and m.flat == null;
            const by = [2]i32{ m.x - n.x, m.y - n.y };
            try u.parts.append(gpa, .{ .node = m, .by = by, .settings = try settings(gpa, m, by), .everywhere = loose });
            if (loose) continue;
            for (planes(m)) |p| {
                var it = (p orelse continue).tiles.keyIterator();
                while (it.next()) |k| for (0..4) |i| try u.keys.put(gpa, spot(k.*, by, i), {});
            }
        }
        var it = n.flat.?.made.keyIterator();
        while (it.next()) |k| try u.keys.put(gpa, k.*, {});
    }

    /// Whether a group between the two is a picture already, which has everything in it.
    fn inPicture(d: *const doc.Document, m: *const doc.Node, top: u32) bool {
        var at = m.parent;
        while (at != top) {
            const p = d.node(at) catch return false;
            if (p.flat != null) return true;
            at = p.parent;
        }
        return false;
    }

    /// A number for everything that a tile is drawn from. Null when no layer reaches it.
    fn content(u: *const Update, key: tile.Key) ?u64 {
        var h = std.hash.Wyhash.init(0);
        var any = false;
        for (u.parts.items) |*p| {
            var own = std.hash.Wyhash.init(p.settings);
            var here = false;
            for (planes(p.node), 0..) |plane, i| here = tiles(&own, plane orelse continue, key, p.by, i) or here;
            any = any or here;
            if (!here and !p.everywhere) continue;
            if (p.node.mask) |*m| _ = tiles(&own, m, key, p.by, 9);
            h.update(std.mem.asBytes(&own.final()));
        }
        return if (any) h.final() else null;
    }
};

/// Everything that a pixel layer, or a group that is a picture, shows.
fn planes(n: *const doc.Node) [5]?*const Plane {
    if (n.kind != .pixel and n.flat == null) return @splat(null);
    const s = if (n.drawn) |*s| s else return .{ n.shown(), null, null, null, null };
    return .{ n.shown(), n.face(), &s.behind[0], &s.behind[1], &s.behind[2] };
}

/// A tile of a layer lies on up to four tiles of the group, of which this is one.
fn spot(k: tile.Key, by: [2]i32, i: usize) tile.Key {
    return .{
        .x = k.x + @divFloor(by[0] + @as(i32, if (i & 1 == 0) 0 else tile.size - 1), tile.size),
        .y = k.y + @divFloor(by[1] + @as(i32, if (i & 2 == 0) 0 else tile.size - 1), tile.size),
    };
}

/// Adds the tiles of a plane that lie on one tile of the group. Returns whether there are any.
fn tiles(h: *std.hash.Wyhash, p: *const Plane, key: tile.Key, by: [2]i32, which: usize) bool {
    var any = false;
    for (0..4) |i| {
        const t = p.tiles.get(spot(key, .{ -by[0], -by[1] }, i)) orelse continue;
        h.update(std.mem.asBytes(&[3]usize{ which, i, t.gen }));
        any = true;
    }
    return any;
}

/// A number for how a node is drawn, apart from its pixels.
fn settings(gpa: Allocator, n: *const doc.Node, by: [2]i32) !u64 {
    const text = std.json.Stringify.valueAlloc(gpa, .{
        n.id,                                 n.parent,                                                n.kind,
        n.opacity,                            n.fill,                                                  n.mode,
        n.clip,                               n.through,                                               n.visible,
        n.mask_enabled,                       by,                                                      if (n.mask) |m| @as(?u8, m.fill) else null,
        if (n.style) |s| s.modes() else null, if (n.adjustment) |*a| commands.settingsOf(a) else null,
    }, .{}) catch return error.OutOfMemory;
    defer gpa.free(text);
    var h = std.hash.Wyhash.init(1);
    h.update(text);
    // Only lookup tables have one here.
    if (n.kind == .adjustment) if (n.table) |*p| {
        var sum: u64 = 0;
        var it = p.tiles.valueIterator();
        while (it.next()) |t| sum +%= std.hash.int(@as(u64, t.*.gen));
        h.update(std.mem.asBytes(&sum));
    };
    return h.final();
}

fn drop(gpa: Allocator, p: *Plane, key: tile.Key) void {
    if (p.tiles.fetchRemove(key)) |e| tile.release(gpa, e.value);
}

/// Effects are drawn again where tiles change, so a tile that looks the same stays.
fn draw(gpa: Allocator, d: *const doc.Document, n: *doc.Node, key: tile.Key) !void {
    const p = &n.flat.?.plane;
    p.deep = d.deep;
    const now = try gpa.alloc(u16, tile.size * tile.size * 4);
    defer gpa.free(now);
    const at: tile.Rect = .{ .x = key.x * tile.size, .y = key.y * tile.size, .w = tile.size, .h = tile.size };
    try composite.inside(gpa, d, n.id, .{ .x = at.x + n.x, .y = at.y + n.y, .w = at.w, .h = at.h }, u16, now);
    // Without 16 bits, the lowest values become nothing, as they do in the plane.
    if (!p.deep) for (now) |*v| {
        v.* = tile.widen(tile.narrow(v.*));
    };
    if (std.mem.allEqual(u16, now, 0)) return drop(gpa, p, key);
    if (p.tiles.contains(key)) {
        const was = try gpa.alloc(u16, now.len);
        defer gpa.free(was);
        p.readWide(at, was);
        if (std.mem.eql(u16, was, now)) return;
    }
    try p.writeWide(gpa, at, now);
}
