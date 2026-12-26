//! Sparse, copy-on-write pixel storage.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const size = 256;
pub const Key = struct { x: i32, y: i32 };

pub const Tile = struct {
    refs: u32,
    /// Changes whenever the content changes, so it identifies the content.
    gen: u32,
    /// The upper 8 bits of every value.
    data: []u8,
    /// The lower 8 bits, right behind `data` in memory. Empty where 8 bits are enough: then a value is 257
    /// times its byte, so that 255 stands for 65535.
    low: []u8 = &.{},

    /// Everything the tile holds.
    pub fn whole(t: *const Tile) []u8 {
        return t.data.ptr[0 .. t.data.len + t.low.len];
    }

    pub fn wide(t: *const Tile, i: usize) u16 {
        return if (t.low.len == 0) widen(t.data[i]) else @as(u16, t.data[i]) << 8 | t.low[i];
    }

    /// Stores a value, in 8 bits where the tile has no more.
    pub fn set(t: *Tile, i: usize, v: u16) void {
        if (t.low.len == 0) {
            t.data[i] = narrow(v);
        } else {
            t.data[i] = @intCast(v >> 8);
            t.low[i] = @truncate(v);
        }
    }

    /// Stores 8-bit values. Those that stay the same keep their lower bits.
    pub fn put(t: *Tile, at: usize, from: []const u8) void {
        const to = t.data[at..][0..from.len];
        if (t.low.len == 0) return @memcpy(to, from);
        for (to, from, t.low[at..][0..from.len]) |*o, v, *l| if (narrow(@as(u16, o.*) << 8 | l.*) != v) {
            o.* = v;
            l.* = v;
        };
    }

    /// Stores 16-bit values. The tile needs to have the lower bits if any value needs them.
    pub fn putWide(t: *Tile, at: usize, from: []const u16) void {
        for (from, at..) |v, i| t.set(i, v);
    }

    /// Makes room for the lower bits.
    pub fn deepen(t: *Tile, gpa: Allocator) !void {
        if (t.low.len > 0) return;
        const n = t.data.len;
        const all = try gpa.alloc(u8, n * 2);
        @memcpy(all[0..n], t.data);
        @memcpy(all[n..], t.data);
        gpa.free(t.data);
        t.data = all[0..n];
        t.low = all[n..];
        live_bytes += n;
    }
};

pub fn widen(v: u8) u16 {
    return @as(u16, v) * 257;
}

pub fn narrow(v: u16) u8 {
    return @intCast((@as(u32, v) + 128) / 257);
}

/// In the range of 8-bit values, but with a fraction.
pub fn value(v: u16) f32 {
    return @as(f32, @floatFromInt(v)) / 257;
}

/// The other way around.
pub fn stored(v: f32) u16 {
    return @intFromFloat(@round(std.math.clamp(v, 0, 255) * 257));
}

pub fn widened(c: [4]u8) [4]u16 {
    return .{ widen(c[0]), widen(c[1]), widen(c[2]), widen(c[3]) };
}

pub fn narrowed(c: [4]u16) [4]u8 {
    return .{ narrow(c[0]), narrow(c[1]), narrow(c[2]), narrow(c[3]) };
}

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
    live_bytes -= t.whole().len;
    gpa.free(t.whole());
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
    /// Whether what is written keeps 16 bits. Tiles that do not need them still have only 8.
    deep: bool = false,
    tiles: std.AutoHashMapUnmanaged(Key, *Tile) = .empty,

    pub fn deinit(p: *Plane, gpa: Allocator) void {
        var it = p.tiles.valueIterator();
        while (it.next()) |t| release(gpa, t.*);
        p.tiles.deinit(gpa);
        p.* = undefined;
    }

    pub fn clone(p: *const Plane, gpa: Allocator) !Plane {
        const c: Plane = .{ .bpp = p.bpp, .fill = p.fill, .deep = p.deep, .tiles = try p.tiles.clone(gpa) };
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
        errdefer release(gpa, copy);
        if (t.low.len > 0) try copy.deepen(gpa);
        @memcpy(copy.whole(), t.whole());
        t.refs -= 1;
        slot.value_ptr.* = copy;
        return copy;
    }

    pub fn byte(p: *const Plane, x: i32, y: i32) u8 {
        return narrow(p.wideByte(x, y));
    }

    pub fn rgba(p: *const Plane, x: i32, y: i32) [4]u8 {
        return narrowed(p.wideRgba(x, y));
    }

    /// The same in 16 bits.
    pub fn wideByte(p: *const Plane, x: i32, y: i32) u16 {
        const t = p.tiles.get(.{ .x = @divFloor(x, size), .y = @divFloor(y, size) }) orelse return widen(p.fill);
        return t.wide((@as(usize, @intCast(@mod(y, size))) * size + @as(usize, @intCast(@mod(x, size)))) * p.bpp);
    }

    pub fn wideRgba(p: *const Plane, x: i32, y: i32) [4]u16 {
        const t = p.tiles.get(.{ .x = @divFloor(x, size), .y = @divFloor(y, size) }) orelse return @splat(widen(p.fill));
        const i = (@as(usize, @intCast(@mod(y, size))) * size + @as(usize, @intCast(@mod(x, size)))) * 4;
        return .{ t.wide(i), t.wide(i + 1), t.wide(i + 2), t.wide(i + 3) };
    }

    /// Drops or allows the lower bits.
    pub fn setDeep(p: *Plane, gpa: Allocator, deep: bool) !void {
        if (p.deep == deep) return;
        if (!deep) {
            var it = p.tiles.iterator();
            while (it.next()) |e| {
                const t = e.value_ptr.*;
                if (t.low.len == 0) continue;
                const flat = try create(gpa, p.bpp);
                for (flat.data, 0..) |*o, i| o.* = narrow(t.wide(i));
                release(gpa, t);
                e.value_ptr.* = flat;
            }
        }
        p.deep = deep;
    }

    const Mode = enum { read, write, read_wide, write_wide };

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
                const t: ?*Tile = if (mode == .write or mode == .write_wide) try p.writable(gpa, key) else p.tiles.get(key);
                if (mode == .write_wide) if (p.deep and t.?.low.len == 0 and needs(r, c, bpp, buf)) try t.?.deepen(gpa);
                var y = c.y;
                while (y < c.y + c.h) : (y += 1) {
                    const b = (@as(usize, @intCast(y - r.y)) * @as(usize, @intCast(r.w)) + @as(usize, @intCast(c.x - r.x))) * bpp;
                    const i = (@as(usize, @intCast(y - ty * size)) * size + @as(usize, @intCast(c.x - tx * size))) * bpp;
                    switch (mode) {
                        .write => t.?.put(i, buf[b..][0..n]),
                        .read => if (t) |tile| {
                            if (tile.low.len == 0) {
                                @memcpy(buf[b..][0..n], tile.data[i..][0..n]);
                            } else for (buf[b..][0..n], tile.data[i..][0..n], tile.low[i..][0..n]) |*o, v, l| o.* = narrow(@as(u16, v) << 8 | l);
                        } else @memset(buf[b..][0..n], p.fill),
                        .write_wide => if (t.?.low.len == 0) {
                            for (t.?.data[i..][0..n], buf[b..][0..n]) |*o, v| o.* = narrow(v);
                        } else for (t.?.data[i..][0..n], t.?.low[i..][0..n], buf[b..][0..n]) |*o, *l, v| {
                            o.* = @intCast(v >> 8);
                            l.* = @truncate(v);
                        },
                        .read_wide => if (t) |tile| {
                            if (tile.low.len == 0) {
                                for (buf[b..][0..n], tile.data[i..][0..n]) |*o, v| o.* = widen(v);
                            } else for (buf[b..][0..n], tile.data[i..][0..n], tile.low[i..][0..n]) |*o, v, l| o.* = @as(u16, v) << 8 | l;
                        } else @memset(buf[b..][0..n], widen(p.fill)),
                    }
                }
            }
        }
    }

    /// Whether the part `c` of `r` has values that 8 bits cannot hold.
    fn needs(r: Rect, c: Rect, bpp: usize, buf: []const u16) bool {
        for (0..@intCast(c.h)) |y| {
            const from = ((@as(usize, @intCast(c.y - r.y)) + y) * @as(usize, @intCast(r.w)) + @as(usize, @intCast(c.x - r.x))) * bpp;
            for (buf[from..][0 .. @as(usize, @intCast(c.w)) * bpp]) |v| if (v >> 8 != v & 255) return true;
        }
        return false;
    }

    /// Writes 16-bit values, which are rounded unless the plane is deep.
    pub fn writeWide(p: *Plane, gpa: Allocator, r: Rect, src: []const u16) !void {
        return transfer(p, gpa, r, src, .write_wide);
    }

    pub fn readWide(p: *const Plane, r: Rect, dst: []u16) void {
        transfer(p, undefined, r, dst, .read_wide) catch unreachable;
    }

    pub fn write(p: *Plane, gpa: Allocator, r: Rect, src: []const u8) !void {
        return transfer(p, gpa, r, src, .write);
    }

    pub fn read(p: *const Plane, r: Rect, dst: []u8) void {
        transfer(p, undefined, r, dst, .read) catch unreachable;
    }

    /// Averages 2^level × 2^level tiles into one, for zoomed-out views. Color comes out premultiplied.
    /// With `T` as `u8`, values are bytes, and with `f32`, they are in 0..1 and come from all 16 bits.
    pub fn coarse(p: *const Plane, comptime T: type, key: Key, level: u5, out: []T) void {
        const n = @as(i32, 1) << level; // tiles per side, and pixels averaged per side
        const step: usize = @intCast(n);
        const cells: usize = size / step;
        @memset(out, if (T == u8) p.fill else @as(f32, @floatFromInt(p.fill)) / 255);
        var ty: i32 = 0;
        while (ty < n) : (ty += 1) {
            var tx: i32 = 0;
            while (tx < n) : (tx += 1) {
                const t = p.tiles.get(.{ .x = key.x * n + tx, .y = key.y * n + ty }) orelse continue;
                for (0..cells) |cy| for (0..cells) |cx| {
                    const o = ((@as(usize, @intCast(ty)) * cells + cy) * size + @as(usize, @intCast(tx)) * cells + cx) * p.bpp;
                    if (T == f32) {
                        var all: [4]f32 = @splat(0);
                        for (0..step) |y| for (0..step) |x| {
                            const i = ((cy * step + y) * size + cx * step + x) * p.bpp;
                            if (p.bpp == 1) {
                                all[0] += @floatFromInt(t.wide(i));
                                continue;
                            }
                            const a = @as(f32, @floatFromInt(t.wide(i + 3)));
                            for (0..3) |k| all[k] += @as(f32, @floatFromInt(t.wide(i + k))) * a / 65535;
                            all[3] += a;
                        };
                        for (out[o..][0..p.bpp], all[0..p.bpp]) |*q, v| q.* = v / @as(f32, @floatFromInt(step * step * 65535));
                        continue;
                    }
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
                if (std.mem.allEqual(u8, e.value_ptr.*.whole(), p.fill)) {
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
                    if (!std.mem.eql(u16, &a.wideRgba(x, y), &b.wideRgba(x, y))) return false;
                } else if (a.wideByte(x, y) != b.wideByte(x, y)) return false;
            }
        }
        return true;
    }
};
