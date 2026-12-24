//! Sparse, copy-on-write pixel storage.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const size = 256;
pub const Key = struct { x: i32, y: i32 };

pub const Tile = struct {
    refs: u32,
    /// Changes whenever the content changes, so it identifies the content.
    gen: u32,
    data: []u8,
};

var next_gen: u32 = 1;
/// Bytes held by all live tiles; shared tiles count once.
pub var live_bytes: usize = 0;

pub fn newGen() u32 {
    defer next_gen += 1;
    return next_gen;
}

fn create(gpa: Allocator, bpp: u8) !*Tile {
    const t = try gpa.create(Tile);
    errdefer gpa.destroy(t);
    t.* = .{ .refs = 1, .gen = newGen(), .data = try gpa.alloc(u8, size * size * @as(usize, bpp)) };
    live_bytes += t.data.len;
    return t;
}

pub fn release(gpa: Allocator, t: *Tile) void {
    t.refs -= 1;
    if (t.refs != 0) return;
    live_bytes -= t.data.len;
    gpa.free(t.data);
    gpa.destroy(t);
}

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn intersect(a: Rect, b: Rect) Rect {
        const x = @max(a.x, b.x);
        const y = @max(a.y, b.y);
        return .{
            .x = x,
            .y = y,
            .w = @max(0, @min(a.x + a.w, b.x + b.w) - x),
            .h = @max(0, @min(a.y + a.h, b.y + b.h) - y),
        };
    }
    pub fn empty(r: Rect) bool {
        return r.w <= 0 or r.h <= 0;
    }
};

pub const Plane = struct {
    bpp: u8,
    /// Value of every byte in an absent tile.
    fill: u8 = 0,
    tiles: std.AutoHashMapUnmanaged(Key, *Tile) = .empty,

    pub fn deinit(p: *Plane, gpa: Allocator) void {
        var it = p.tiles.valueIterator();
        while (it.next()) |t| release(gpa, t.*);
        p.tiles.deinit(gpa);
        p.* = undefined;
    }

    pub fn clone(p: *const Plane, gpa: Allocator) !Plane {
        const c: Plane = .{ .bpp = p.bpp, .fill = p.fill, .tiles = try p.tiles.clone(gpa) };
        var it = c.tiles.valueIterator();
        while (it.next()) |t| t.*.refs += 1;
        return c;
    }

    /// Returns a tile that only this plane uses, with a fresh generation.
    pub fn writable(p: *Plane, gpa: Allocator, key: Key) !*Tile {
        const slot = try p.tiles.getOrPut(gpa, key);
        if (!slot.found_existing) {
            slot.value_ptr.* = create(gpa, p.bpp) catch |e| {
                _ = p.tiles.remove(key);
                return e;
            };
            @memset(slot.value_ptr.*.data, p.fill);
            return slot.value_ptr.*;
        }
        const t = slot.value_ptr.*;
        if (t.refs == 1) {
            t.gen = newGen();
            return t;
        }
        const copy = try create(gpa, p.bpp);
        @memcpy(copy.data, t.data);
        t.refs -= 1;
        slot.value_ptr.* = copy;
        return copy;
    }

    /// One pixel's bytes, or null where the plane holds only its fill value.
    pub fn at(p: *const Plane, x: i32, y: i32) ?[]const u8 {
        const t = p.tiles.get(.{ .x = @divFloor(x, size), .y = @divFloor(y, size) }) orelse return null;
        const i = (@as(usize, @intCast(@mod(y, size))) * size + @as(usize, @intCast(@mod(x, size)))) * p.bpp;
        return t.data[i..][0..p.bpp];
    }

    pub fn byte(p: *const Plane, x: i32, y: i32) u8 {
        return if (p.at(x, y)) |v| v[0] else p.fill;
    }

    pub fn rgba(p: *const Plane, x: i32, y: i32) [4]u8 {
        return if (p.at(x, y)) |v| v[0..4].* else @splat(p.fill);
    }

    const Mode = enum { read, write };

    fn transfer(p: anytype, gpa: Allocator, r: Rect, buf: anytype, comptime mode: Mode) !void {
        if (r.empty()) return;
        const bpp: usize = p.bpp;
        var ty = @divFloor(r.y, size);
        while (ty * size < r.y + r.h) : (ty += 1) {
            var tx = @divFloor(r.x, size);
            while (tx * size < r.x + r.w) : (tx += 1) {
                const key: Key = .{ .x = tx, .y = ty };
                const c = r.intersect(.{ .x = tx * size, .y = ty * size, .w = size, .h = size });
                const n = @as(usize, @intCast(c.w)) * bpp;
                const t: ?*Tile = if (mode == .write) try p.writable(gpa, key) else p.tiles.get(key);
                var y = c.y;
                while (y < c.y + c.h) : (y += 1) {
                    const b = (@as(usize, @intCast(y - r.y)) * @as(usize, @intCast(r.w)) + @as(usize, @intCast(c.x - r.x))) * bpp;
                    const i = (@as(usize, @intCast(y - ty * size)) * size + @as(usize, @intCast(c.x - tx * size))) * bpp;
                    if (mode == .write) {
                        @memcpy(t.?.data[i..][0..n], buf[b..][0..n]);
                    } else if (t) |tile| {
                        @memcpy(buf[b..][0..n], tile.data[i..][0..n]);
                    } else @memset(buf[b..][0..n], p.fill);
                }
            }
        }
    }

    pub fn write(p: *Plane, gpa: Allocator, r: Rect, src: []const u8) !void {
        return transfer(p, gpa, r, src, .write);
    }

    pub fn read(p: *const Plane, r: Rect, dst: []u8) void {
        transfer(p, undefined, r, dst, .read) catch unreachable;
    }

    /// Averages 2^level × 2^level tiles into one, for zoomed-out views. Color comes out premultiplied.
    pub fn coarse(p: *const Plane, key: Key, level: u5, out: []u8) void {
        const n = @as(i32, 1) << level; // tiles per side, and pixels averaged per side
        const step: usize = @intCast(n);
        const cells: usize = size / step;
        @memset(out, p.fill);
        var ty: i32 = 0;
        while (ty < n) : (ty += 1) {
            var tx: i32 = 0;
            while (tx < n) : (tx += 1) {
                const t = p.tiles.get(.{ .x = key.x * n + tx, .y = key.y * n + ty }) orelse continue;
                for (0..cells) |cy| for (0..cells) |cx| {
                    var sum: [4]u32 = @splat(0);
                    for (0..step) |y| {
                        const row = t.data[((cy * step + y) * size + cx * step) * p.bpp ..][0 .. step * p.bpp];
                        if (p.bpp == 1) {
                            for (row) |v| sum[0] += v;
                        } else for (0..step) |x| {
                            const q = row[x * 4 ..][0..4];
                            const a: u32 = q[3];
                            sum[0] += q[0] * a;
                            sum[1] += q[1] * a;
                            sum[2] += q[2] * a;
                            sum[3] += a;
                        }
                    }
                    const o = ((@as(usize, @intCast(ty)) * cells + cy) * size + @as(usize, @intCast(tx)) * cells + cx) * p.bpp;
                    const count: u32 = @intCast(step * step);
                    if (p.bpp == 1) {
                        out[o] = @intCast((sum[0] + count / 2) / count);
                    } else {
                        for (0..3) |i| out[o + i] = @intCast((sum[i] + count * 127) / (count * 255));
                        out[o + 3] = @intCast((sum[3] + count / 2) / count);
                    }
                };
            }
        }
    }

    /// Drops tiles that hold nothing but the fill value.
    pub fn trim(p: *Plane, gpa: Allocator) void {
        var again = true;
        while (again) {
            again = false;
            var it = p.tiles.iterator();
            while (it.next()) |e| {
                if (std.mem.allEqual(u8, e.value_ptr.*.data, p.fill)) {
                    release(gpa, e.value_ptr.*);
                    p.tiles.removeByPtr(e.key_ptr);
                    again = true;
                    break;
                }
            }
        }
    }

    /// The tile-aligned area holding data.
    pub fn bounds(p: *const Plane) Rect {
        var it = p.tiles.keyIterator();
        const first = it.next() orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        var lo = first.*;
        var hi = first.*;
        while (it.next()) |k| {
            lo = .{ .x = @min(lo.x, k.x), .y = @min(lo.y, k.y) };
            hi = .{ .x = @max(hi.x, k.x), .y = @max(hi.y, k.y) };
        }
        return .{ .x = lo.x * size, .y = lo.y * size, .w = (hi.x - lo.x + 1) * size, .h = (hi.y - lo.y + 1) * size };
    }

    pub fn eql(a: *const Plane, b: *const Plane, r: Rect) bool {
        var y = r.y;
        while (y < r.y + r.h) : (y += 1) {
            var x = r.x;
            while (x < r.x + r.w) : (x += 1) {
                if (a.bpp == 4) {
                    if (!std.mem.eql(u8, &a.rgba(x, y), &b.rgba(x, y))) return false;
                } else if (a.byte(x, y) != b.byte(x, y)) return false;
            }
        }
        return true;
    }
};
