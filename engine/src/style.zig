//! Layer styles. Shadows, glows and outer outlines lie behind the pixels, and everything else on them. Both are
//! drawn into planes next to the stored pixels, tile by tile, and both compositors use those planes. Stored
//! pixels never change.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const Mode = @import("blend.zig").Mode;
const over = @import("composite.zig").over;
const Gradient = @import("paint.zig").Gradient;
const transform = @import("transform.zig");
const source = @import("source.zig");
const doc = @import("document.zig");
const filter = @import("filter.zig");
const flat = @import("flat.zig");
const list = @import("kept.zig");
const Color = @import("adjust.zig").Color;
const validColor = @import("adjust.zig").validColor;

pub const Style = struct {
    /// `angle` is where the light comes from, in degrees counterclockwise from the right.
    shadow: ?struct { color: Color = .{ 0, 0, 0 }, opacity: f32 = 0.6, angle: f32 = 120, distance: f32 = 8, size: f32 = 12, mode: Mode = .normal } = null,
    glow: ?struct { color: Color = .{ 255, 240, 170 }, opacity: f32 = 0.8, size: f32 = 20, mode: Mode = .normal } = null,
    /// Around the edge of the pixels.
    stroke: ?struct { color: Color = .{ 0, 0, 0 }, opacity: f32 = 1, width: f32 = 3, position: Position = .outside, mode: Mode = .normal } = null,
    overlay: ?struct { color: Color = .{ 200, 60, 40 }, opacity: f32 = 1, mode: Mode = .normal } = null,
    inner_shadow: ?struct { color: Color = .{ 0, 0, 0 }, opacity: f32 = 0.6, angle: f32 = 120, distance: f32 = 5, size: f32 = 8, mode: Mode = .normal } = null,
    inner_glow: ?struct { color: Color = .{ 255, 240, 170 }, opacity: f32 = 0.8, size: f32 = 12, mode: Mode = .normal } = null,
    /// Slopes of `size` pixels along the edge, with light on one side and shade on the other.
    bevel: ?struct {
        size: f32 = 8,
        soft: f32 = 2,
        strength: f32 = 1,
        angle: f32 = 120,
        light: Color = .{ 255, 255, 255 },
        light_opacity: f32 = 0.75,
        light_mode: Mode = .screen,
        shade: Color = .{ 0, 0, 0 },
        shade_opacity: f32 = 0.75,
        shade_mode: Mode = .multiply,
    } = null,
    /// Stretched over what the layer holds. `angle` is the direction, counterclockwise from the right.
    gradient: ?struct { color: Color = .{ 0, 0, 0 }, end: Color = .{ 255, 255, 255 }, opacity: f32 = 1, end_opacity: f32 = 1, angle: f32 = 90, radial: bool = false, mode: Mode = .normal } = null,
    /// `id` names the pattern, whose pixels are in the layer's texture.
    pattern: ?struct { id: u32, size: [2]u16 = .{ 0, 0 }, opacity: f32 = 1, mode: Mode = .normal } = null,

    pub const Position = enum { outside, center, inside };

    pub fn valid(s: Style) bool {
        const in = struct {
            fn f(v: f32, lo: f32, hi: f32) bool {
                return v >= lo and v <= hi; // false for NaN
            }
        }.f;
        inline for (std.meta.fields(Style)) |f| if (@field(s, f.name)) |v| {
            inline for (.{ "color", "end", "light", "shade" }) |c| if (@hasField(@TypeOf(v), c)) {
                if (!validColor(@field(v, c))) return false;
            };
            inline for (.{ "opacity", "end_opacity", "light_opacity", "shade_opacity" }) |c| if (@hasField(@TypeOf(v), c)) {
                if (!in(@field(v, c), 0, 1)) return false;
            };
            if (@hasField(@TypeOf(v), "angle")) if (!in(v.angle, -360, 360)) return false;
            if (@hasField(@TypeOf(v), "distance")) if (!in(v.distance, 0, 500)) return false;
        };
        if (s.shadow) |v| if (!in(v.size, 0, 250)) return false;
        if (s.glow) |v| if (!in(v.size, 0, 250)) return false;
        if (s.inner_shadow) |v| if (!in(v.size, 0, 250)) return false;
        if (s.inner_glow) |v| if (!in(v.size, 0, 250)) return false;
        if (s.bevel) |v| if (!in(v.size, 1, 250) or !in(v.soft, 0, 100) or !in(v.strength, 0, 10)) return false;
        if (s.stroke) |v| if (!in(v.width, 0, 100)) return false;
        if (s.pattern) |v| if (v.size[0] < 1 or v.size[1] < 1 or v.size[0] > 1024 or v.size[1] > 1024) return false;
        return true;
    }

    /// Only what lies behind the pixels, or only what lies on them.
    fn half(s: Style, part: Part) Style {
        const inside = if (s.stroke) |v| v.position == .inside else false;
        const outside = if (s.stroke) |v| v.position == .outside else false;
        if (part == .behind) return .{ .shadow = s.shadow, .glow = s.glow, .stroke = if (inside) null else s.stroke };
        var o = s;
        o.shadow = null;
        o.glow = null;
        if (outside) o.stroke = null;
        return o;
    }

    fn none(s: Style) bool {
        return std.meta.eql(s, .{});
    }

    /// How far around a changed pixel a part can change.
    fn reach(all: Style, part: Part) i32 {
        const s = all.half(part);
        var r: i32 = 0;
        if (s.shadow) |v| r = @max(r, whole(v.distance) + softness(v.size));
        if (s.inner_shadow) |v| r = @max(r, whole(v.distance) + softness(v.size));
        if (s.glow) |v| r = @max(r, softness(v.size));
        if (s.inner_glow) |v| r = @max(r, softness(v.size));
        if (s.stroke) |v| r = @max(r, whole(v.width) + 1);
        if (s.bevel) |v| r = @max(r, whole(v.size) + 2 + softness(v.soft));
        return r;
    }

    fn whole(v: f32) i32 {
        return @intFromFloat(@ceil(v));
    }

    fn softness(size: f32) i32 {
        return if (size < 0.5) 0 else filter.Box.of(size / 2).reach();
    }

    /// The modes of the planes behind the pixels, from the lowest. Neighbors with the same mode share one.
    pub fn modes(s: Style) [3]?Mode {
        var out: [3]?Mode = @splat(null);
        var n: usize = 0;
        for ([_]Effect{ .shadow, .glow, .stroke }) |e| {
            const m = s.modeOf(e, .behind) orelse continue;
            if (n > 0 and out[n - 1] == m) continue;
            out[n] = m;
            n += 1;
        }
        return out;
    }

    /// Null for an effect that draws nothing in this part.
    fn modeOf(s: Style, e: Effect, part: Part) ?Mode {
        const h = s.half(part);
        return switch (e) {
            .shadow => if (h.shadow) |v| v.mode else null,
            .glow => if (h.glow) |v| v.mode else null,
            .stroke => if (h.stroke) |v| (if (v.width > 0) v.mode else null) else null,
            .inner_glow => if (h.inner_glow) |v| v.mode else null,
            .inner_shadow => if (h.inner_shadow) |v| v.mode else null,
            .bevel => if (h.bevel) |v| v.light_mode else null,
        };
    }

    /// Which plane an effect behind the pixels is in.
    fn place(s: Style, e: Effect) usize {
        var n: usize = 0;
        var last: ?Mode = null;
        for ([_]Effect{ .shadow, .glow, .stroke }) |o| {
            const m = s.modeOf(o, .behind) orelse continue;
            if (last != null and last != m) n += 1;
            last = m;
            if (o == e) break;
        }
        return n;
    }
};

const Part = enum { behind, face };

/// What a style adds to a layer.
pub const Drawn = struct {
    /// From the lowest; see `Style.modes`.
    behind: [3]Plane = @splat(.{ .bpp = 4 }),
    /// Replaces the pixels when anything lies on them.
    face: ?Plane = null,
    /// What each part was drawn from.
    from: [2]Plane = @splat(.{ .bpp = 4 }),
    style: Style = .{},
    /// The fill opacity that `face` was drawn with, and what the layer held, which gradients depend on.
    fill: f32 = 1,
    box: ?Rect = null,

    pub fn deinit(d: *Drawn, gpa: Allocator) void {
        for (&d.behind) |*p| p.deinit(gpa);
        for (&d.from) |*p| p.deinit(gpa);
        if (d.face) |*f| f.deinit(gpa);
    }

    pub fn clone(d: *const Drawn, gpa: Allocator) !Drawn {
        var c: Drawn = .{ .style = d.style, .fill = d.fill, .box = d.box };
        errdefer c.deinit(gpa);
        for (&c.behind, &d.behind) |*o, *p| o.* = try p.clone(gpa);
        for (&c.from, &d.from) |*o, *p| o.* = try p.clone(gpa);
        if (d.face) |*f| c.face = try f.clone(gpa);
        return c;
    }

    fn reset(d: *Drawn, gpa: Allocator, part: Part) void {
        const i = @intFromEnum(part);
        d.from[i].deinit(gpa);
        d.from[i] = .{ .bpp = 4 };
        if (part == .face) {
            if (d.face) |*f| f.deinit(gpa);
            d.face = null;
        } else for (&d.behind) |*p| {
            p.deinit(gpa);
            p.* = .{ .bpp = 4 };
        }
    }
};

const Keys = std.AutoArrayHashMapUnmanaged(tile.Key, void);
const Rects = std.AutoArrayHashMapUnmanaged(tile.Key, Rect);

/// How much of the effects shows behind a pixel of alpha `a`, of which `left` is drawn. Together with what the
/// pixel then covers, this hides as much of them as a pixel that has not faded.
pub fn behindShare(a: f32, left: f32) f32 {
    return if (left >= a or a <= 0) 1 else (1 - a) / (1 - left);
}

/// Brings what is drawn from filters and styles up to date in every layer, redrawing only what changed.
pub fn refresh(gpa: Allocator, d: *doc.Document) doc.Error!void {
    try source.refresh(gpa, d);
    var i: usize = 0;
    while (nth(d, i)) |n| : (i += 1) try update(gpa, d, n, false);
}

/// The nodes in the order in which they are drawn: a group comes after everything in it.
fn nth(d: *const doc.Document, i: usize) ?*doc.Node {
    var left = i;
    for (d.nodes.items) |*n| if (n.kind != .group) {
        if (left == 0) return n;
        left -= 1;
    };
    var depth: usize = doc.max_depth + 1;
    while (depth > 0) {
        depth -= 1;
        for (d.nodes.items) |*n| if (n.kind == .group and d.depth(n.id) == depth) {
            if (left == 0) return n;
            left -= 1;
        };
    }
    return null;
}

/// Brings a layer up to date, and the groups with effects that it is in.
pub fn updateUp(gpa: Allocator, d: *doc.Document, id: u32) doc.Error!void {
    var at = id;
    while (at != 0) {
        const n = try d.node(at);
        if (at == id or n.style != null) try update(gpa, d, n, true);
        at = n.parent;
    }
}

/// Does nothing when the planes are up to date.
pub fn update(gpa: Allocator, d: *const doc.Document, n: *doc.Node, rough: bool) doc.Error!void {
    var u: Update = .{ .rough = rough };
    defer u.deinit(gpa);
    while (!try u.step(gpa, d, n)) {}
}

/// The same as `refresh`, in steps of a few milliseconds.
pub const Refresh = struct {
    node: usize = 0,
    first: bool = true,
    update: Update = .{},

    pub fn deinit(r: *Refresh, gpa: Allocator) void {
        r.update.deinit(gpa);
    }

    pub fn progress(r: *const Refresh, d: *const doc.Document) f64 {
        const n: f64 = @floatFromInt(@max(1, d.nodes.items.len));
        return (@as(f64, @floatFromInt(r.node)) + (if (nth(d, r.node)) |v| r.update.progress(v) else 0)) / n;
    }

    /// Returns whether every layer is up to date.
    pub fn step(r: *Refresh, gpa: Allocator, d: *doc.Document) doc.Error!bool {
        if (r.first) try source.refresh(gpa, d);
        r.first = false;
        const n = nth(d, r.node) orelse return true;
        if (!try r.update.step(gpa, d, n)) return false;
        r.update.deinit(gpa);
        r.update = .{};
        r.node += 1;
        return r.node == d.nodes.items.len;
    }
};

/// Brings one layer up to date in steps. The layer must not change in between.
pub const Update = struct {
    stage: enum { filters, start, compare, draw } = .filters,
    filters: list.Update = .{},
    /// For a group, what is in it.
    picture: flat.Update = .{},
    /// During a stroke, slow filters can wait.
    rough: bool = false,
    at: usize = 0,
    part: Part = .behind,
    /// Tiles whose pixels changed since the part was drawn.
    changed: Keys = .empty,
    /// What has to be drawn again in each block, as one area.
    dirty: Rects = .empty,
    area: ?Area = null,

    pub fn deinit(u: *Update, gpa: Allocator) void {
        u.filters.deinit(gpa);
        u.picture.deinit(gpa);
        u.changed.deinit(gpa);
        u.dirty.deinit(gpa);
        if (u.area) |*a| a.deinit();
    }

    fn progress(u: *const Update, n: *const doc.Node) f64 {
        const share: f64 = if (n.kind == .group) 0.5 else if (n.filters.len == 0) 0 else if (n.style == null) 1 else 0.7;
        if (u.stage == .filters) return share * if (n.kind == .group) u.picture.progress() else u.filters.progress(n);
        const drawn = if (u.stage == .draw) filter.ratio(u.at, u.dirty.count()) else 0;
        return share + (1 - share) * (@as(f64, @floatFromInt(@intFromEnum(u.part))) + drawn) / 2;
    }

    /// Returns whether the layer is up to date.
    pub fn step(u: *Update, gpa: Allocator, d: *const doc.Document, n: *doc.Node) doc.Error!bool {
        if (u.stage == .filters and n.kind == .group) {
            if (n.style == null) {
                if (n.flat) |*f| f.deinit(gpa);
                n.flat = null;
                u.stage = .start;
            } else if (try u.picture.step(gpa, d, n)) u.stage = .start;
            return false;
        }
        if (u.stage == .filters) {
            if (try u.filters.step(gpa, d, n, u.rough)) u.stage = .start;
            return false;
        }
        const s = n.style orelse {
            if (n.drawn) |*old| old.deinit(gpa);
            n.drawn = null;
            return true;
        };
        const i = @intFromEnum(u.part);
        const pad = s.reach(u.part);
        switch (u.stage) {
            .filters => unreachable,
            .start => {
                if (n.drawn == null) n.drawn = .{};
                const drawn = &n.drawn.?;
                const half = s.half(u.part);
                var same = std.meta.eql(drawn.style.half(u.part), half);
                if (u.part == .face) {
                    const box = if (s.gradient != null) transform.content(n.shown()) else null;
                    same = same and drawn.fill == n.fill and std.meta.eql(drawn.box, box);
                    drawn.fill = n.fill;
                    drawn.box = box;
                }
                if (!same) drawn.reset(gpa, u.part);
                // The half that is still to come compares with what it was drawn with.
                drawn.style = if (u.part == .behind) join: {
                    var o = drawn.style.half(.face);
                    o.shadow = s.shadow;
                    o.glow = s.glow;
                    // An outline can be in both halves.
                    if (std.meta.eql(drawn.style.stroke, s.stroke)) o.stroke = s.stroke else drawn.reset(gpa, .face);
                    break :join o;
                } else s;
                if (half.none()) return u.next(gpa);
                if (u.part == .face and drawn.face == null) drawn.face = .{ .bpp = 4 };
                if (u.part == .face) drawn.face.?.deep = n.shown().deep;
                for ([2][2]*const Plane{ .{ n.shown(), &drawn.from[i] }, .{ &drawn.from[i], n.shown() } }) |p| {
                    var it = p[0].tiles.iterator();
                    while (it.next()) |e| {
                        const other = p[1].tiles.get(e.key_ptr.*);
                        if (other == null or other.?.gen != e.value_ptr.*.gen) try u.changed.put(gpa, e.key_ptr.*, {});
                    }
                }
                if (u.changed.count() == 0) return u.next(gpa);
                u.stage = .compare;
                return false;
            },
            .compare => {
                const until = @min(u.changed.count(), u.at + 8);
                for (u.changed.keys()[u.at..until]) |k| try u.compare(gpa, n, k, pad);
                u.at = until;
                if (u.at < u.changed.count()) return false;
                u.at = 0;
                u.stage = .draw;
            },
            .draw => {},
        }
        if (u.at < u.dirty.count()) {
            if (u.area == null) u.area = try .init(gpa, u.dirty.values()[u.at], pad, u.part);
            if (try u.area.?.step(gpa, n, s)) {
                u.area.?.deinit();
                u.area = null;
                u.at += 1;
            }
            if (u.at < u.dirty.count()) return false;
        }
        const now = try n.shown().clone(gpa);
        n.drawn.?.from[i].deinit(gpa);
        n.drawn.?.from[i] = now;
        return u.next(gpa);
    }

    /// Goes to the other part. Returns whether both are done.
    fn next(u: *Update, gpa: Allocator) bool {
        if (u.part == .face) return true;
        u.part = .face;
        u.stage = .start;
        u.at = 0;
        u.changed.clearAndFree(gpa);
        u.dirty.clearAndFree(gpa);
        return false;
    }

    fn compare(u: *Update, gpa: Allocator, n: *const doc.Node, k: tile.Key, pad: i32) !void {
        const old = &n.drawn.?.from[@intFromEnum(u.part)];
        if (difference(n.shown(), old, k, false)) |c|
            try u.mark(gpa, .{ .x = c.x - pad, .y = c.y - pad, .w = c.w + 2 * pad, .h = c.h + 2 * pad });
        // Colors matter only where they are.
        if (u.part == .face) if (difference(n.shown(), old, k, true)) |c| try u.mark(gpa, c);
    }

    fn mark(u: *Update, gpa: Allocator, r: Rect) !void {
        var y = @divFloor(r.y, block);
        while (y * block < r.y + r.h) : (y += 1) {
            var x = @divFloor(r.x, block);
            while (x * block < r.x + r.w) : (x += 1) {
                const part = r.intersect(.{ .x = x * block, .y = y * block, .w = block, .h = block });
                const e = try u.dirty.getOrPut(gpa, .{ .x = x, .y = y });
                e.value_ptr.* = if (e.found_existing) join(e.value_ptr.*, part) else part;
            }
        }
    }
};

fn drop(gpa: Allocator, p: *Plane, key: tile.Key) void {
    if (p.tiles.fetchRemove(key)) |e| tile.release(gpa, e.value);
}

/// Effects are drawn in blocks of this size, because the area around each block is read as well.
const block = 4 * tile.size;

fn join(a: Rect, b: Rect) Rect {
    const x = @min(a.x, b.x);
    const y = @min(a.y, b.y);
    return .{ .x = x, .y = y, .w = @max(a.x + a.w, b.x + b.w) - x, .h = @max(a.y + a.h, b.y + b.h) - y };
}

/// The part of a tile where two planes differ, in their colors or only in their alpha.
fn difference(a: *const Plane, b: *const Plane, key: tile.Key, colors: bool) ?Rect {
    const size = tile.size;
    const p = a.tiles.get(key);
    const q = b.tiles.get(key);
    var lo: [2]usize = @splat(size);
    var hi: [2]usize = @splat(0);
    const plain = (p == null or p.?.low.len == 0) and (q == null or q.?.low.len == 0);
    for (0..size) |y| {
        const from = y * size * 4;
        if (p != null and q != null and plain and std.mem.eql(u8, p.?.data[from..][0 .. size * 4], q.?.data[from..][0 .. size * 4])) continue;
        for (0..size) |x| {
            const c = pixel(p, from + x * 4);
            const e = pixel(q, from + x * 4);
            if (if (colors) std.mem.eql(u16, &c, &e) else c[3] == e[3]) continue;
            lo = .{ @min(lo[0], x), @min(lo[1], y) };
            hi = .{ @max(hi[0], x + 1), y + 1 };
        }
    }
    if (hi[0] == 0) return null;
    return .{
        .x = key.x * size + @as(i32, @intCast(lo[0])),
        .y = key.y * size + @as(i32, @intCast(lo[1])),
        .w = @intCast(hi[0] - lo[0]),
        .h = @intCast(hi[1] - lo[1]),
    };
}

fn pixel(t: ?*const tile.Tile, i: usize) [4]u16 {
    const v = t orelse return @splat(0);
    return .{ v.wide(i), v.wide(i + 1), v.wide(i + 2), v.wide(i + 3) };
}

const Effect = enum { shadow, glow, inner_glow, inner_shadow, bevel, stroke };

/// The size of the blur, and whether it starts from what is outside the pixels.
const Soft = struct { size: f32, inverted: bool };

/// Draws one part of the effects again inside one area, which is at most one block in size.
const Area = struct {
    memory: std.heap.ArenaAllocator,
    part: Part,
    r: Rect,
    pad: i32,
    /// Size with the surroundings.
    w: usize,
    h: usize,
    /// Size of the area itself.
    inner: [2]usize,
    stage: enum { read, plain, spread, blur, columns, rows, turn, add, finish, store } = .read,
    effect: Effect = .shadow,
    /// The next row, or column, of the current stage.
    at: usize = 0,
    /// The next plane to finish and to store.
    plane: usize = 0,
    /// Whether every pixel has the same alpha, which makes most steps trivial.
    even: bool = true,
    alpha: []u8,
    /// In 16 bits, which the planes behind the pixels round to 8.
    bytes: []u16,
    px: []filter.Px = &.{},
    /// Behind the pixels, colors go up to 255. On them, they go up to 1, as in the compositor.
    outs: [3][][4]f32 = @splat(&.{}),
    /// Squared distances, and memory for one line of them.
    dist: []f32 = &.{},
    line: []f32 = &.{},
    texture: []u8 = &.{},
    blur: ?filter.Blur = null,

    fn init(gpa: Allocator, r: Rect, pad: i32, part: Part) !Area {
        var memory = std.heap.ArenaAllocator.init(gpa);
        errdefer memory.deinit();
        const w: usize = @intCast(r.w + 2 * pad);
        const h: usize = @intCast(r.h + 2 * pad);
        const inner: [2]usize = .{ @intCast(r.w), @intCast(r.h) };
        const alpha = try memory.allocator().alloc(u8, w * h);
        const bytes = try memory.allocator().alloc(u16, inner[0] * inner[1] * 4);
        return .{ .memory = memory, .part = part, .r = r, .pad = pad, .w = w, .h = h, .inner = inner, .alpha = alpha, .bytes = bytes };
    }

    fn deinit(a: *Area) void {
        a.memory.deinit();
    }

    fn planes(a: *const Area, s: Style) usize {
        if (a.part == .face) return 1;
        var n: usize = 0;
        for (s.modes()) |m| n += @intFromBool(m != null);
        return n;
    }

    /// Goes to the first stage of the next effect that is on, or to the last stages.
    fn begin(a: *Area, s: Style, from: usize) !void {
        a.at = 0;
        inline for (std.meta.fields(Effect)) |f| {
            const e: Effect = @enumFromInt(f.value);
            if (f.value >= from and s.modeOf(e, a.part) != null) {
                a.effect = e;
                a.stage = .spread;
                if ((e == .stroke or e == .bevel) and a.dist.len == 0) {
                    a.dist = try a.memory.allocator().alloc(f32, a.w * a.h);
                    a.line = try a.memory.allocator().alloc(f32, @max(a.w, a.h) * 3 + 1);
                }
                return;
            }
        }
        a.stage = .finish;
    }

    fn soft(a: *const Area, s: Style) Soft {
        return switch (a.effect) {
            .shadow => .{ .size = s.shadow.?.size, .inverted = false },
            .glow => .{ .size = s.glow.?.size, .inverted = false },
            .inner_shadow => .{ .size = s.inner_shadow.?.size, .inverted = true },
            .inner_glow => .{ .size = s.inner_glow.?.size, .inverted = true },
            .bevel => .{ .size = s.bevel.?.soft, .inverted = true },
            .stroke => .{ .size = 0, .inverted = a.part == .face },
        };
    }

    fn soften(a: *Area, size: f32) !void {
        a.at = 0;
        a.stage = .add;
        if (size < 0.5 or a.even) return;
        a.blur = try .init(a.memory.allocator(), a.px, a.w, a.h, .of(size / 2), false);
        a.stage = .blur;
    }

    /// Returns whether the area is finished.
    fn step(a: *Area, gpa: Allocator, n: *doc.Node, s: Style) !bool {
        const w = a.w;
        switch (a.stage) {
            .read => {
                const row = try gpa.alloc(u8, w * 4);
                defer gpa.free(row);
                const rows = filter.advance(&a.at, a.h, w);
                for (rows[0]..rows[1]) |y| {
                    n.shown().read(.{ .x = a.r.x - a.pad, .y = a.r.y - a.pad + @as(i32, @intCast(y)), .w = @intCast(w), .h = 1 }, row);
                    for (a.alpha[y * w ..][0..w], 0..) |*o, x| o.* = row[x * 4 + 3];
                    a.even = a.even and std.mem.allEqual(u8, a.alpha[y * w ..][0..w], a.alpha[0]);
                }
                if (a.at < a.h) return false;
                a.at = 0;
                if (a.even and a.alpha[0] == 0) {
                    @memset(a.bytes, 0);
                    a.stage = .store;
                    return false;
                }
                const memory = a.memory.allocator();
                a.px = try memory.alloc(filter.Px, w * a.h);
                for (a.outs[0..a.planes(s)]) |*o| {
                    o.* = try memory.alloc([4]f32, a.inner[0] * a.inner[1]);
                    @memset(o.*, @splat(0));
                }
                if (a.part == .behind) return a.begun(s);
                if (s.pattern) |v| {
                    a.texture = try memory.alloc(u8, @as(usize, v.size[0]) * v.size[1] * 4);
                    if (n.texture) |*p| p.read(.{ .x = 0, .y = 0, .w = v.size[0], .h = v.size[1] }, a.texture) else @memset(a.texture, 0);
                }
                a.stage = .plain;
            },
            // The pixels with their fill opacity, and what covers all of them.
            .plain => {
                a.plain(n, s);
                if (a.at == a.inner[1]) return a.begun(s);
            },
            // Puts the alpha in the last channel of `px`, or the start of the distances in `dist`.
            .spread => {
                const rows = filter.advance(&a.at, a.h, w);
                const alpha = a.alpha[rows[0] * w .. rows[1] * w];
                const how = a.soft(s);
                const flip: u8 = if (how.inverted) 255 else 0;
                const far = a.effect == .stroke or a.effect == .bevel;
                if (far) {
                    for (a.dist[rows[0] * w .. rows[1] * w], alpha) |*o, v| {
                        if (a.effect == .bevel) {
                            // The edge is where a shape is half covered, so that soft shapes have one as well.
                            const part = @as(f32, @floatFromInt(v)) / 255;
                            o.* = if (v >= 128) 1e12 else part * part;
                            continue;
                        }
                        // A partly covered pixel counts as that much further away.
                        const gap = 1 - @as(f32, @floatFromInt(v ^ flip)) / 255;
                        o.* = if (v ^ flip == 0) 1e12 else gap * gap;
                    }
                } else {
                    for (a.px[rows[0] * w .. rows[1] * w], alpha) |*o, v| o.* = .{ 0, 0, 0, @as(u16, v ^ flip) * 255 };
                }
                if (a.at < a.h) return false;
                a.at = 0;
                if (far) a.stage = if (a.even) .turn else .columns else try a.soften(how.size);
            },
            .blur => if (a.blur.?.step()) {
                a.stage = .add;
            },
            // Squared distance to the nearest solid pixel (Felzenszwalb and Huttenlocher).
            .columns => {
                const columns = filter.advance(&a.at, w, a.h);
                for (columns[0]..columns[1]) |x| parabolas(a.dist[x..], w, a.h, a.line);
                if (a.at < w) return false;
                a.at = 0;
                a.stage = .rows;
            },
            .rows => {
                const rows = filter.advance(&a.at, a.h, w);
                for (rows[0]..rows[1]) |y| parabolas(a.dist[y * w ..], 1, w, a.line);
                if (a.at < a.h) return false;
                a.at = 0;
                a.stage = .turn;
            },
            .turn => {
                const rows = filter.advance(&a.at, a.h, w);
                if (a.effect == .bevel) {
                    const size = s.bevel.?.size;
                    for (a.px[rows[0] * w .. rows[1] * w], a.dist[rows[0] * w .. rows[1] * w]) |*p, q|
                        p.* = .{ 0, 0, 0, @intFromFloat(std.math.clamp(@sqrt(q) / size, 0, 1) * 65025) };
                } else {
                    const v = s.stroke.?;
                    const width = if (v.position == .center) v.width / 2 else v.width;
                    for (a.px[rows[0] * w .. rows[1] * w], a.dist[rows[0] * w .. rows[1] * w]) |*p, q|
                        p.* = .{ 0, 0, 0, @intFromFloat(std.math.clamp(width + 1 - @sqrt(q), 0, 1) * 65025) };
                }
                if (a.at < a.h) return false;
                try a.soften(a.soft(s).size);
            },
            .add => {
                switch (a.effect) {
                    .shadow => a.add(s, away(s.shadow.?.angle, s.shadow.?.distance), s.shadow.?.color, s.shadow.?.opacity),
                    .glow => a.add(s, .{ 0, 0 }, s.glow.?.color, s.glow.?.opacity),
                    .stroke => a.add(s, .{ 0, 0 }, s.stroke.?.color, s.stroke.?.opacity),
                    .inner_shadow => a.add(s, away(s.inner_shadow.?.angle, s.inner_shadow.?.distance), s.inner_shadow.?.color, s.inner_shadow.?.opacity),
                    .inner_glow => a.add(s, .{ 0, 0 }, s.inner_glow.?.color, s.inner_glow.?.opacity),
                    .bevel => a.slopes(s),
                }
                if (a.at == a.inner[1]) try a.begin(s, @as(usize, @intFromEnum(a.effect)) + 1);
            },
            .finish => {
                a.finish();
                if (a.at < a.inner[1]) return false;
                a.at = 0;
                a.stage = .store;
            },
            .store => {
                const drawn = &n.drawn.?;
                try a.store(gpa, if (a.part == .face) &drawn.face.? else &drawn.behind[a.plane]);
                a.plane += 1;
                if (a.plane >= a.planes(s)) return true;
                // An empty area is empty in every plane.
                if (a.outs[a.plane].len > 0) a.stage = .finish;
            },
        }
        return false;
    }

    fn begun(a: *Area, s: Style) !bool {
        try a.begin(s, 0);
        return false;
    }

    fn away(degrees: f32, distance: f32) [2]i32 {
        const angle = std.math.degreesToRadians(degrees);
        return .{ @intFromFloat(@round(-@cos(angle) * distance)), @intFromFloat(@round(@sin(angle) * distance)) };
    }

    fn unit(c: Color) [3]f32 {
        return .{ @as(f32, @floatFromInt(c[0])) / 255, @as(f32, @floatFromInt(c[1])) / 255, @as(f32, @floatFromInt(c[2])) / 255 };
    }

    fn put(o: *[4]f32, mode: Mode, c: [3]f32, k: f32) void {
        o.* = over(mode, o.*, .{ c[0] * k, c[1] * k, c[2] * k, k });
    }

    fn plain(a: *Area, n: *const doc.Node, s: Style) void {
        const width = a.inner[0];
        const rows = filter.advance(&a.at, a.inner[1], width);
        const box: Rect = n.drawn.?.box orelse .{ .x = 0, .y = 0, .w = 1, .h = 1 };
        var g: Gradient = .{ .brush = .{ .layer = 0 }, .from = .{ 0, 0 }, .to = .{ 1, 0 }, .end = @splat(0) };
        if (s.gradient) |v| {
            const angle = std.math.degreesToRadians(v.angle);
            const way = [2]f32{ @cos(angle), -@sin(angle) };
            const size = [2]f32{ @floatFromInt(box.w), @floatFromInt(box.h) };
            const mid = [2]f32{ @as(f32, @floatFromInt(box.x)) + size[0] / 2, @as(f32, @floatFromInt(box.y)) + size[1] / 2 };
            // From corner to corner, whatever the direction.
            const far = if (v.radial) @max(size[0], size[1]) / 2 else (@abs(way[0]) * size[0] + @abs(way[1]) * size[1]) / 2;
            g.kind = if (v.radial) .radial else .linear;
            g.from = if (v.radial) mid else .{ mid[0] - way[0] * far, mid[1] - way[1] * far };
            g.to = .{ mid[0] + way[0] * far, mid[1] + way[1] * far };
        }
        for (rows[0]..rows[1]) |y| {
            const line = a.bytes[y * width * 4 ..][0 .. width * 4];
            const py = a.r.y + @as(i32, @intCast(y));
            n.shown().readWide(.{ .x = a.r.x, .y = py, .w = a.r.w, .h = 1 }, line);
            for (a.outs[0][y * width ..][0..width], 0..) |*o, x| {
                const p = line[x * 4 ..][0..4];
                if (p[3] == 0) continue;
                const px = a.r.x + @as(i32, @intCast(x));
                const c = [3]f32{ tile.value(p[0]) / 255, tile.value(p[1]) / 255, tile.value(p[2]) / 255 };
                o.* = .{ c[0] * n.fill, c[1] * n.fill, c[2] * n.fill, n.fill };
                if (s.pattern) |v| {
                    const i: usize = @intCast(@mod(py, @as(i32, v.size[1])) * v.size[0] + @mod(px, @as(i32, v.size[0])));
                    const q = a.texture[i * 4 ..][0..4];
                    put(o, v.mode, unit(.{ q[0], q[1], q[2] }), v.opacity * @as(f32, @floatFromInt(q[3])) / 255);
                }
                if (s.gradient) |v| {
                    const t = g.part(.{ @as(f32, @floatFromInt(px)) + 0.5, @as(f32, @floatFromInt(py)) + 0.5 });
                    const from = unit(v.color);
                    const to = unit(v.end);
                    var m: [3]f32 = undefined;
                    for (&m, from, to) |*q, e, f| q.* = e + (f - e) * t;
                    put(o, v.mode, m, v.opacity + (v.end_opacity - v.opacity) * t);
                }
                if (s.overlay) |v| put(o, v.mode, unit(v.color), v.opacity);
            }
        }
    }

    /// Puts a color, through the last channel of `px` moved by `by`, over what is there.
    fn add(a: *Area, s: Style, by: [2]i32, color: Color, opacity: f32) void {
        const rows = filter.advance(&a.at, a.inner[1], a.inner[0]);
        const out = a.outs[if (a.part == .face) 0 else s.place(a.effect)];
        const mode = s.modeOf(a.effect, a.part).?;
        const on = unit(color);
        for (rows[0]..rows[1]) |y| for (0..a.inner[0]) |x| {
            const sx: usize = @intCast(@as(i32, @intCast(x)) + a.pad - by[0]);
            const sy: usize = @intCast(@as(i32, @intCast(y)) + a.pad - by[1]);
            const k = @as(f32, @floatFromInt(a.px[sy * a.w + sx][3])) / 65025 * opacity;
            if (k <= 0) continue;
            const o = &out[y * a.inner[0] + x];
            if (a.part == .face) {
                put(o, mode, on, k);
                continue;
            }
            for (0..3) |i| o[i] = @as(f32, @floatFromInt(color[i])) * k + o[i] * (1 - k);
            o[3] = k + o[3] * (1 - k);
        };
    }

    /// Light and shade, from the heights in the last channel of `px`.
    fn slopes(a: *Area, s: Style) void {
        const v = s.bevel.?;
        const rows = filter.advance(&a.at, a.inner[1], a.inner[0]);
        const angle = std.math.degreesToRadians(v.angle);
        const toward = [2]f32{ @cos(angle), -@sin(angle) };
        const pad: usize = @intCast(a.pad);
        for (rows[0]..rows[1]) |y| for (0..a.inner[0]) |x| {
            const i = (y + pad) * a.w + x + pad;
            if (a.alpha[i] == 0) continue;
            const dx = @as(f32, @floatFromInt(a.px[i + 1][3])) - @as(f32, @floatFromInt(a.px[i - 1][3]));
            const dy = @as(f32, @floatFromInt(a.px[i + a.w][3])) - @as(f32, @floatFromInt(a.px[i - a.w][3]));
            const lit = std.math.clamp(-(dx * toward[0] + dy * toward[1]) / 65025 * v.size / 2 * v.strength, -1, 1);
            const o = &a.outs[0][y * a.inner[0] + x];
            if (lit > 0) put(o, v.light_mode, unit(v.light), lit * v.light_opacity) else if (lit < 0) put(o, v.shade_mode, unit(v.shade), -lit * v.shade_opacity);
        };
    }

    fn finish(a: *Area) void {
        const width = a.inner[0];
        const rows = filter.advance(&a.at, a.inner[1], width);
        const face = a.part == .face;
        const scale: f32 = if (face) 255 else 1;
        for (rows[0]..rows[1]) |y| for (0..width) |x| {
            const i = y * width + x;
            const p = a.outs[a.plane][i];
            const o = a.bytes[i * 4 ..][0..4];
            // The alpha of the pixels is still there from `plain`.
            const own: f32 = if (face) tile.value(o[3]) else 255;
            for (0..3) |c| o[c] = if (p[3] > 0) tile.stored(p[c] / p[3] * scale) else 0;
            o[3] = tile.stored(@min(1, p[3]) * own);
            if (!face) o.* = tile.widened(tile.narrowed(o.*));
            if (o[3] == 0) o.* = @splat(0);
        };
    }

    /// Tiles without anything in them are not kept.
    fn store(a: *const Area, gpa: Allocator, plane: *Plane) !void {
        const r = a.r;
        var ty = @divFloor(r.y, tile.size);
        while (ty * tile.size < r.y + r.h) : (ty += 1) {
            var tx = @divFloor(r.x, tile.size);
            while (tx * tile.size < r.x + r.w) : (tx += 1) {
                const key: tile.Key = .{ .x = tx, .y = ty };
                const part = r.intersect(.{ .x = tx * tile.size, .y = ty * tile.size, .w = tile.size, .h = tile.size });
                const from = (@as(usize, @intCast(part.y - r.y)) * a.inner[0] + @as(usize, @intCast(part.x - r.x))) * 4;
                const n4 = @as(usize, @intCast(part.w)) * 4;
                var empty = true;
                for (0..@intCast(part.h)) |y| empty = empty and std.mem.allEqual(u16, a.bytes[from + y * a.inner[0] * 4 ..][0..n4], 0);
                if (empty and !plane.tiles.contains(key)) continue;
                const t = try plane.writable(gpa, key);
                const at = (@as(usize, @intCast(part.y - ty * tile.size)) * tile.size + @as(usize, @intCast(part.x - tx * tile.size))) * 4;
                if (plane.deep) try t.deepen(gpa);
                for (0..@intCast(part.h)) |y| t.putWide(at + y * tile.size * 4, a.bytes[from + y * a.inner[0] * 4 ..][0..n4]);
                if (empty and std.mem.allEqual(u8, t.whole(), 0)) drop(gpa, plane, key);
            }
        }
    }
};

fn parabolas(d: []f32, step: usize, n: usize, memory: []f32) void {
    const f = memory[0..n];
    const v = memory[n..][0..n];
    const z = memory[2 * n ..][0 .. n + 1];
    for (f, 0..) |*o, i| o.* = d[i * step];
    var k: usize = 0;
    v[0] = 0;
    z[0] = -std.math.inf(f32);
    z[1] = std.math.inf(f32);
    for (1..n) |q| {
        const at: f32 = @floatFromInt(q);
        while (true) {
            const p = v[k];
            const s = ((f[q] - f[@intFromFloat(p)]) + at * at - p * p) / (2 * (at - p));
            if (s <= z[k] and k > 0) {
                k -= 1;
                continue;
            }
            k += 1;
            v[k] = at;
            z[k] = s;
            z[k + 1] = std.math.inf(f32);
            break;
        }
    }
    k = 0;
    for (0..n) |q| {
        const at: f32 = @floatFromInt(q);
        while (z[k + 1] < at) k += 1;
        d[q * step] = (at - v[k]) * (at - v[k]) + f[@intFromFloat(v[k])];
    }
}
