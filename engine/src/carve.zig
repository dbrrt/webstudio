//! Content-aware scaling: takes away or repeats the paths across a layer that show least.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Plane = tile.Plane;
const Rect = tile.Rect;
const doc = @import("document.zig");
const Document = doc.Document;
const transform = @import("transform.zig");

/// What a marked pixel costs, which is more than any path without one.
const marked = 1 << 14;
const max_pixels = 40_000_000;

/// Everything of the layer that changes together, row by row.
const Image = struct {
    w: usize,
    h: usize,
    px: [][4]u16,
    guard: []u8,
    masks: [2]?[]u16,

    fn init(gpa: Allocator, w: usize, h: usize, masks: [2]bool) !Image {
        const px = try gpa.alloc([4]u16, w * h);
        errdefer gpa.free(px);
        const guard = try gpa.alloc(u8, w * h);
        errdefer gpa.free(guard);
        const a = if (masks[0]) try gpa.alloc(u16, w * h) else null;
        errdefer if (a) |v| gpa.free(v);
        return .{ .w = w, .h = h, .px = px, .guard = guard, .masks = .{ a, if (masks[1]) try gpa.alloc(u16, w * h) else null } };
    }

    fn deinit(m: *Image, gpa: Allocator) void {
        gpa.free(m.px);
        gpa.free(m.guard);
        for (m.masks) |v| if (v) |q| gpa.free(q);
    }

    fn copy(to: *Image, o: usize, from: *const Image, i: usize) void {
        to.px[o] = from.px[i];
        to.guard[o] = from.guard[i];
        for (to.masks, from.masks) |a, b| if (a) |v| {
            v[o] = b.?[i];
        };
    }

    /// Swaps rows and columns.
    fn turned(m: *const Image, gpa: Allocator) !Image {
        var out: Image = try .init(gpa, m.h, m.w, .{ m.masks[0] != null, m.masks[1] != null });
        for (0..m.h) |y| for (0..m.w) |x| out.copy(x * m.h + y, m, y * m.w + x);
        return out;
    }
};

/// Finds paths from the top to the bottom, one after the other.
const Paths = struct {
    /// What is left, with `left` pixels in each row of `w`.
    w: usize,
    h: usize,
    left: usize,
    want: usize,
    /// Which column of the image each remaining pixel is from.
    column: []u16,
    /// Brightness times opacity, and what marks cost.
    light: []i16,
    guard: []u8,
    cost: []u32,
    /// Set for the columns that a path went through.
    gone: []bool,

    fn init(gpa: Allocator, m: *const Image, want: usize) !Paths {
        const n = m.w * m.h;
        const column = try gpa.alloc(u16, n);
        errdefer gpa.free(column);
        const light = try gpa.alloc(i16, n);
        errdefer gpa.free(light);
        const guard = try gpa.dupe(u8, m.guard);
        errdefer gpa.free(guard);
        const cost = try gpa.alloc(u32, n);
        errdefer gpa.free(cost);
        const gone = try gpa.alloc(bool, n);
        @memset(gone, false);
        for (column, light, m.px, 0..) |*c, *l, q, i| {
            const p = tile.narrowed(q);
            c.* = @intCast(i % m.w);
            const v = (@as(u32, p[0]) * 299 + @as(u32, p[1]) * 587 + @as(u32, p[2]) * 114) / 1000;
            // Edges to transparency count as well.
            l.* = @intCast((v + 64) * p[3] / 255);
        }
        return .{ .w = m.w, .h = m.h, .left = m.w, .want = want, .column = column, .light = light, .guard = guard, .cost = cost, .gone = gone };
    }

    fn deinit(s: *Paths, gpa: Allocator) void {
        gpa.free(s.column);
        gpa.free(s.light);
        gpa.free(s.guard);
        gpa.free(s.cost);
        gpa.free(s.gone);
    }

    /// Takes the path that changes the picture least: what counts is how different its neighbors are, which meet
    /// when it is gone.
    fn find(s: *Paths) void {
        const n = s.left;
        for (0..s.h) |y| {
            const l = s.light[y * s.w ..][0..n];
            const up = if (y > 0) s.light[(y - 1) * s.w ..][0..n] else l;
            const g = s.guard[y * s.w ..][0..n];
            const c = s.cost[y * s.w ..][0..n];
            const before: []const u32 = if (y > 0) s.cost[(y - 1) * s.w ..][0..n] else &.{};
            for (0..n) |x| {
                const a: i32 = l[x -| 1];
                const b: i32 = l[@min(x + 1, n - 1)];
                const t: i32 = up[x];
                const side = @abs(a - b);
                var best: u32 = side;
                if (y > 0) {
                    best = before[x] + side;
                    if (x > 0) best = @min(best, before[x - 1] + side + @abs(t - a));
                    if (x + 1 < n) best = @min(best, before[x + 1] + side + @abs(t - b));
                }
                c[x] = best +| @as(u32, g[x]) * (marked / 255 + 1);
            }
        }
        // Back up along the cheapest way.
        var x: usize = std.mem.indexOfMin(u32, s.cost[(s.h - 1) * s.w ..][0..n]);
        var y = s.h;
        while (y > 0) {
            y -= 1;
            const row = y * s.w;
            const now = x;
            if (y > 0) {
                const before = s.cost[row - s.w ..][0..n];
                const l = s.light[row..][0..n];
                const up = s.light[row - s.w ..][0..n];
                const t: i32 = up[now];
                var best = before[now];
                if (now > 0) {
                    const v = before[now - 1] + @abs(t - l[now - 1]);
                    if (v < best) {
                        best = v;
                        x = now - 1;
                    }
                }
                if (now + 1 < n and before[now + 1] + @abs(t - l[now + 1]) < best) x = now + 1;
            }
            s.gone[row + s.column[row + now]] = true;
            inline for (.{ s.column, s.light, s.guard }) |v| std.mem.copyForwards(@TypeOf(v[0]), v[row + now .. row + n - 1], v[row + now + 1 .. row + n]);
        }
        s.left -= 1;
    }
};

pub const Carve = struct {
    id: u32,
    /// Where the old content was, in the layer.
    from: Rect,
    size: [2]usize,
    image: Image,
    /// Whether rows and columns are swapped right now.
    turned: bool = false,
    paths: ?Paths = null,
    total: f64,

    pub fn init(gpa: Allocator, d: *Document, id: u32, width: i32, height: i32) doc.Error!Carve {
        const n = try d.node(id);
        const from = transform.content(&n.pixels) orelse return error.Empty;
        if (width < 1 or height < 1 or width > doc.max_side or height > doc.max_side) return error.InvalidParams;
        const most = @as(i64, @max(width, from.w)) * @max(height, from.h);
        if (most > max_pixels) return error.TooLarge;
        if (@max(width, height, from.w, from.h) > std.math.maxInt(u16)) return error.TooLarge;
        const m: Image = try .init(gpa, @intCast(from.w), @intCast(from.h), .{ n.mask != null, n.filter_mask != null });
        n.pixels.readWide(from, @ptrCast(m.px));
        if (n.mask) |*p| p.readWide(from, m.masks[0].?);
        if (n.filter_mask) |*p| p.readWide(from, m.masks[1].?);
        if (d.selection) |*s| s.read(.{ .x = from.x + n.x, .y = from.y + n.y, .w = from.w, .h = from.h }, m.guard) else @memset(m.guard, 0);
        return .{
            .id = id,
            .from = from,
            .size = .{ @intCast(width), @intCast(height) },
            .image = m,
            .total = @floatFromInt(@max(1, @abs(width - from.w) + @abs(height - from.h))),
        };
    }

    pub fn deinit(c: *Carve, gpa: Allocator) void {
        c.image.deinit(gpa);
        if (c.paths) |*p| p.deinit(gpa);
    }

    pub fn progress(c: *const Carve) f64 {
        const w = if (c.turned) c.image.h else c.image.w;
        const h = if (c.turned) c.image.w else c.image.h;
        const left = @as(f64, @floatFromInt(@max(w, c.size[0]) - @min(w, c.size[0]) + @max(h, c.size[1]) - @min(h, c.size[1])));
        const done: f64 = if (c.paths) |*p| @floatFromInt(p.w - p.left) else 0;
        return std.math.clamp(1 - (left - done) / c.total, 0, 1);
    }

    /// Returns whether the layer has its new size.
    pub fn step(c: *Carve, gpa: Allocator, d: *Document) doc.Error!bool {
        if (c.paths) |*p| {
            if (p.w - p.left < p.want) {
                p.find();
                return false;
            }
            const next = try c.apply(gpa, p);
            p.deinit(gpa);
            c.paths = null;
            c.image.deinit(gpa);
            c.image = next;
            return false;
        }
        const goal = c.size[if (c.turned) 1 else 0];
        const w = c.image.w;
        if (w != goal) {
            // No more than half is repeated at a time, so that the same paths do not show again and again.
            const want = if (goal < w) w - goal else @min(goal - w, @max(1, w / 2));
            c.paths = try .init(gpa, &c.image, want);
            return false;
        }
        if (!c.turned) {
            if (c.image.h == c.size[1]) return c.finish(gpa, d);
            try c.turn(gpa);
            return false;
        }
        try c.turn(gpa);
        return c.finish(gpa, d);
    }

    fn turn(c: *Carve, gpa: Allocator) !void {
        const next = try c.image.turned(gpa);
        c.image.deinit(gpa);
        c.image = next;
        c.turned = !c.turned;
    }

    /// Leaves the paths out, or puts a pixel between each one and its neighbor.
    fn apply(c: *const Carve, gpa: Allocator, p: *const Paths) !Image {
        const m = &c.image;
        const less = c.size[if (c.turned) 1 else 0] < m.w;
        const n = m.w - p.left;
        var out: Image = try .init(gpa, if (less) m.w - n else m.w + n, m.h, .{ m.masks[0] != null, m.masks[1] != null });
        for (0..m.h) |y| {
            var o = y * out.w;
            for (0..m.w) |x| {
                const i = y * m.w + x;
                if (less and p.gone[i]) continue;
                out.copy(o, m, i);
                o += 1;
                if (less or !p.gone[i]) continue;
                out.copy(o, m, i);
                const q = m.px[if (x + 1 < m.w) i + 1 else i];
                const a = [2]u64{ m.px[i][3], q[3] };
                if (a[0] + a[1] > 0) {
                    for (0..3) |k| out.px[o][k] = @intCast((m.px[i][k] * a[0] + q[k] * a[1] + (a[0] + a[1]) / 2) / (a[0] + a[1]));
                    out.px[o][3] = @intCast((a[0] + a[1] + 1) / 2);
                }
                o += 1;
            }
        }
        return out;
    }

    /// The top left corner stays where it was.
    fn finish(c: *Carve, gpa: Allocator, d: *Document) doc.Error!bool {
        const n = try d.node(c.id);
        const r: Rect = .{ .x = c.from.x, .y = c.from.y, .w = @intCast(c.image.w), .h = @intCast(c.image.h) };
        var out: Plane = .{ .bpp = 4, .deep = d.deep };
        errdefer out.deinit(gpa);
        try out.writeWide(gpa, r, @ptrCast(c.image.px));
        out.trim(gpa);
        for ([2]*?Plane{ &n.mask, &n.filter_mask }, c.image.masks) |place, bytes| if (place.*) |*p| {
            try p.writeWide(gpa, r, bytes.?);
        };
        n.pixels.deinit(gpa);
        n.pixels = out;
        return true;
    }
};
