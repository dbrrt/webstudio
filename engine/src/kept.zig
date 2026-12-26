//! Filters that a layer keeps as a list. Their result is drawn into planes next to the stored pixels, which
//! never change, and only where something changed.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const filter = @import("filter.zig");
const Filter = filter.Filter;
const transform = @import("transform.zig");

pub const max = 16;
pub const Kept = struct { filter: Filter, on: bool = true };

/// One filter with its result.
const Stage = struct {
    f: Filter,
    place: filter.Place,
    /// What `out` was drawn from.
    from: Plane,
    out: Plane,
    /// Takes the place of `out` once all of it is drawn, so that nothing half done is seen.
    next: ?Plane = null,
    /// Whether `out` can be trusted at all.
    ready: bool = false,
    /// Where `out` shows what goes in, because the filter would have taken too long during a stroke.
    rough: ?Rect = null,

    fn deinit(s: *Stage, gpa: Allocator) void {
        s.from.deinit(gpa);
        s.out.deinit(gpa);
        if (s.next) |*p| p.deinit(gpa);
    }
};

/// The last result where the mask is white, and the pixels where it is black.
const Mixed = struct { pixels: Plane, last: Plane, mask: Plane, out: Plane };

pub const Result = struct {
    stages: std.ArrayList(Stage) = .empty,
    mixed: ?Mixed = null,

    pub fn deinit(r: *Result, gpa: Allocator) void {
        for (r.stages.items) |*s| s.deinit(gpa);
        r.stages.deinit(gpa);
        r.unmix(gpa);
    }

    fn unmix(r: *Result, gpa: Allocator) void {
        if (r.mixed) |*m| inline for (std.meta.fields(Mixed)) |f| @field(m, f.name).deinit(gpa);
        r.mixed = null;
    }

    pub fn clone(r: *const Result, gpa: Allocator) !Result {
        var c: Result = .{};
        errdefer c.deinit(gpa);
        try c.stages.ensureTotalCapacity(gpa, r.stages.items.len);
        for (r.stages.items) |*s| {
            var from = try s.from.clone(gpa);
            errdefer from.deinit(gpa);
            const out = try s.out.clone(gpa);
            c.stages.appendAssumeCapacity(.{ .f = s.f, .place = s.place, .from = from, .out = out, .ready = s.ready, .rough = s.rough });
        }
        if (r.mixed) |*m| c.mixed = try mixedFrom(gpa, &m.pixels, &m.last, &m.mask, &m.out);
        return c;
    }

    /// What the layer shows instead of its pixels.
    pub fn plane(r: *const Result) *const Plane {
        if (r.mixed) |*m| return &m.out;
        return &r.stages.items[r.stages.items.len - 1].out;
    }
};

fn mixedFrom(gpa: Allocator, pixels: *const Plane, last: *const Plane, mask: *const Plane, out: *const Plane) !Mixed {
    var a = try pixels.clone(gpa);
    errdefer a.deinit(gpa);
    var b = try last.clone(gpa);
    errdefer b.deinit(gpa);
    var c = try mask.clone(gpa);
    errdefer c.deinit(gpa);
    return .{ .pixels = a, .last = b, .mask = c, .out = try out.clone(gpa) };
}

/// Pixels that a filter may read during a stroke, weighted by how slow it is.
const quick = 3_000_000;

/// Brings the result of one layer up to date in steps. The layer must not change in between.
pub const Update = struct {
    /// The next filter among those that are on.
    at: usize = 0,
    run: ?filter.Run = null,

    pub fn deinit(u: *Update, gpa: Allocator) void {
        if (u.run) |*r| r.deinit(gpa);
    }

    pub fn progress(u: *const Update, n: *const doc.Node) f64 {
        return filter.ratio(u.at, count(n)) + if (u.run) |*r| r.progress() / @as(f64, @floatFromInt(@max(1, count(n)))) else 0;
    }

    fn count(n: *const doc.Node) usize {
        var c: usize = 0;
        for (n.filters) |k| c += @intFromBool(k.on);
        return c;
    }

    fn active(n: *const doc.Node, at: usize) Filter {
        var i: usize = 0;
        for (n.filters) |k| if (k.on) {
            if (i == at) return k.filter;
            i += 1;
        };
        unreachable;
    }

    /// Returns whether everything is up to date. With `rough`, slow filters leave out what changed, for now.
    pub fn step(u: *Update, gpa: Allocator, d: *const doc.Document, n: *doc.Node, rough: bool) doc.Error!bool {
        const total = count(n);
        if (total == 0) {
            if (n.result) |*r| r.deinit(gpa);
            n.result = null;
            return true;
        }
        if (n.result == null) n.result = .{};
        const stages = &n.result.?.stages;
        // `from` below can point into the list, so it must not grow later.
        try stages.ensureTotalCapacity(gpa, total);
        if (u.at == total) {
            while (stages.items.len > total) {
                var s = stages.pop().?;
                s.deinit(gpa);
            }
            try mix(gpa, n);
            return true;
        }
        const from: *const Plane = if (u.at == 0) &n.pixels else &stages.items[u.at - 1].out;
        if (u.run == null and !try u.begin(gpa, d, n, from, rough)) {
            u.at += 1;
            return false;
        }
        const s = &stages.items[u.at];
        if (u.run) |*r| {
            if (!try r.on(gpa, from, if (s.next) |*p| p else &s.out, null)) return false;
            r.deinit(gpa);
            u.run = null;
        }
        const now = try from.clone(gpa);
        if (s.next) |p| {
            s.out.deinit(gpa);
            s.out = p;
            s.next = null;
        }
        s.from.deinit(gpa);
        s.from = now;
        s.ready = true;
        s.rough = null;
        u.at += 1;
        return false;
    }

    /// Returns false when nothing is left to do for this filter.
    fn begin(u: *Update, gpa: Allocator, d: *const doc.Document, n: *doc.Node, from: *const Plane, rough: bool) !bool {
        const stages = &n.result.?.stages;
        const f = active(n, u.at);
        const place = placeOf(d, n, f, from);
        if (u.at == stages.items.len) stages.appendAssumeCapacity(.{ .f = f, .place = place, .from = .{ .bpp = 4 }, .out = .{ .bpp = 4, .deep = from.deep } });
        const s = &stages.items[u.at];
        if (!std.meta.eql(s.f, f)) s.ready = false;
        const same = s.ready and s.place.same(place, f);
        const changed = difference(from, &s.from);
        if (same and changed == null and s.rough == null) return false;
        if (same or rough) {
            // Without a change of place, only the surroundings of what changed can differ.
            const all = if (rough) changed else unite(changed, s.rough);
            const dirty = all orelse return false;
            const part = filter.grow(dirty, f.reach());
            const cost = @as(i64, part.w + 2 * f.reach()) * (part.h + 2 * f.reach()) * f.weight();
            const slow = rough and (!same or f.frames() or cost > quick);
            if (slow or !f.anywhere()) {
                try copy(gpa, from, &s.out, if (slow) dirty else part);
                if (slow) {
                    s.ready = same;
                    s.rough = unite(s.rough, dirty);
                    const now = try from.clone(gpa);
                    s.from.deinit(gpa);
                    s.from = now;
                    return false;
                }
                u.run = try .over(gpa, f, place, part);
                return true;
            }
        }
        s.ready = false;
        const start = try from.clone(gpa);
        if (s.next) |*p| p.deinit(gpa);
        s.next = start;
        s.f = f;
        s.place = place;
        u.run = try .over(gpa, f, place, null);
        return true;
    }
};

fn placeOf(d: *const doc.Document, n: *const doc.Node, f: Filter, from: *const Plane) filter.Place {
    const canvas: Rect = .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h };
    const none: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };
    const content = if (f == .texture) canvas else transform.content(from) orelse none;
    const inside = canvas.intersect(content);
    const full = inside.w == canvas.w and inside.h == canvas.h;
    const placed = f == .texture or f == .offset;
    return .{
        .content = content,
        .canvas = if (placed) canvas else none,
        .full = full,
        .origin = if (placed) .{ n.x, n.y } else .{ 0, 0 },
    };
}

fn unite(a: ?Rect, b: ?Rect) ?Rect {
    return filter.unite(a orelse return b, b orelse return a);
}

/// The smallest area that holds every pixel in which two planes differ.
fn difference(a: *const Plane, b: *const Plane) ?Rect {
    var out: ?Rect = null;
    for ([2][2]*const Plane{ .{ a, b }, .{ b, a } }, 0..) |p, pass| {
        var it = p[0].tiles.iterator();
        while (it.next()) |e| {
            const other = p[1].tiles.get(e.key_ptr.*);
            if (other) |o| if (pass == 1 or o.gen == e.value_ptr.*.gen) continue;
            const r = tileDifference(e.value_ptr.*, other) orelse continue;
            out = unite(out, .{ .x = e.key_ptr.x * tile.size + r.x, .y = e.key_ptr.y * tile.size + r.y, .w = r.w, .h = r.h });
        }
    }
    return out;
}

fn tileDifference(a: *const tile.Tile, b: ?*const tile.Tile) ?Rect {
    const wide = tile.size * 4;
    const nothing: [wide]u8 = @splat(0);
    var lo: [2]usize = @splat(tile.size);
    var hi: [2]usize = @splat(0);
    // Without lower bits, they are the same as the upper ones.
    const lower = a.low.len > 0 or b != null and b.?.low.len > 0;
    for (0..if (lower) 2 else 1) |half| {
        const from = if (half == 1 and a.low.len > 0) a.low else a.data;
        const to: ?[]const u8 = if (b) |t| (if (half == 1 and t.low.len > 0) t.low else t.data) else null;
        for (0..tile.size) |y| {
            const p = from[y * wide ..][0..wide];
            const q = if (to) |v| v[y * wide ..][0..wide] else &nothing;
            const first = std.mem.indexOfDiff(u8, p, q) orelse continue;
            var last: usize = wide - 1;
            while (p[last] == q[last]) last -= 1;
            lo = .{ @min(lo[0], first / 4), @min(lo[1], y) };
            hi = .{ @max(hi[0], last / 4 + 1), @max(hi[1], y + 1) };
        }
    }
    if (hi[0] == 0) return null;
    return .{ .x = @intCast(lo[0]), .y = @intCast(lo[1]), .w = @intCast(hi[0] - lo[0]), .h = @intCast(hi[1] - lo[1]) };
}

fn copy(gpa: Allocator, from: *const Plane, to: *Plane, r: Rect) !void {
    const buf = try gpa.alloc(u16, tile.size * tile.size * 4);
    defer gpa.free(buf);
    var ty = @divFloor(r.y, tile.size);
    while (ty * tile.size < r.y + r.h) : (ty += 1) {
        var tx = @divFloor(r.x, tile.size);
        while (tx * tile.size < r.x + r.w) : (tx += 1) {
            const key: tile.Key = .{ .x = tx, .y = ty };
            // Nothing to copy, and nothing to clear.
            if (!from.tiles.contains(key) and !to.tiles.contains(key)) continue;
            const c = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
            const part = buf[0..@intCast(c.w * c.h * 4)];
            from.readWide(c, part);
            try to.writeWide(gpa, c, part);
        }
    }
}

/// Applies the mask of the list, in the tiles that changed.
fn mix(gpa: Allocator, n: *doc.Node) !void {
    const r = &n.result.?;
    const mask = if (n.filter_mask) |*m| m else return r.unmix(gpa);
    const last = &r.stages.items[r.stages.items.len - 1].out;
    if (r.mixed) |*m| if (m.mask.fill != mask.fill) r.unmix(gpa);
    const none: Plane = .{ .bpp = 4 };
    if (r.mixed == null) r.mixed = try mixedFrom(gpa, &none, &none, &.{ .bpp = 1, .fill = mask.fill }, &none);
    const m = &r.mixed.?;
    m.out.deep = n.pixels.deep;
    var keys: std.AutoArrayHashMapUnmanaged(tile.Key, void) = .empty;
    defer keys.deinit(gpa);
    for ([_][2]*const Plane{ .{ &n.pixels, &m.pixels }, .{ last, &m.last }, .{ mask, &m.mask } }) |pair| for ([2]usize{ 0, 1 }) |i| {
        var it = pair[i].tiles.iterator();
        while (it.next()) |e| {
            const other = pair[1 - i].tiles.get(e.key_ptr.*);
            if (other == null or other.?.gen != e.value_ptr.*.gen) try keys.put(gpa, e.key_ptr.*, {});
        }
    };
    for (keys.keys()) |key| {
        const a = n.pixels.tiles.get(key);
        const b = last.tiles.get(key);
        if (a == null and b == null) {
            if (m.out.tiles.fetchRemove(key)) |e| tile.release(gpa, e.value);
            continue;
        }
        const k = mask.tiles.get(key);
        const to = try m.out.writable(gpa, key);
        if (m.out.deep) try to.deepen(gpa);
        for (0..tile.size * tile.size) |i| {
            const p = pixel(a, i);
            const q = pixel(b, i);
            to.putWide(i * 4, &switch (if (k) |v| tile.narrow(v.wide(i)) else mask.fill) {
                0 => p,
                255 => q,
                else => |v| filter.mixWide(filter.loadWide(p), filter.loadWide(q), v),
            });
        }
    }
    const now = try mixedFrom(gpa, &n.pixels, last, mask, &m.out);
    r.unmix(gpa);
    r.mixed = now;
}

fn pixel(t: ?*const tile.Tile, i: usize) [4]u16 {
    const v = t orelse return @splat(0);
    return .{ v.wide(i * 4), v.wide(i * 4 + 1), v.wide(i * 4 + 2), v.wide(i * 4 + 3) };
}
