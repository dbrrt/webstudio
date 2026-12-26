//! Memory for the engine in the browser. Freed memory can be used again for blocks of any size, and a part is
//! kept back so that saving still works when a change does not fit any more.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

pub const page = 64 * 1024;
/// Everything that a 32-bit address can reach.
pub const max_pages = 65536;
/// Kept back in some parts, in pages. Saving takes less than this at a time, and no block as large as a part.
pub const part = 8 * 1024 * 1024 / page;
pub const parts = 4;

/// Small blocks have a power of two as their size, from 16 bytes to half a page.
const classes = 12;
const smallest = 4;

/// `Memory` has `base()`, `pages()`, and `grow(n)`, which returns whether there are n more pages now.
/// Only for one thread.
pub fn Heap(comptime Memory: type) type {
    return struct {
        const Self = @This();

        /// A bit for each page that is ours and free.
        free_pages: std.StaticBitSet(max_pages) = .initEmpty(),
        /// No page before this one is free.
        low: usize = 0,
        /// Pages from here on have never been used.
        end: ?usize = null,
        /// The most pages that there may be.
        limit: usize = max_pages,
        /// The first page of each part of the reserve, while it is kept back.
        held: [parts]?usize = @splat(null),
        /// Whether large blocks need the reserve to be there.
        careful: bool = false,
        /// The first free block of each small size, which holds the address of the next one.
        lists: [classes]usize = @splat(0),

        pub fn allocator(h: *Self) Allocator {
            return .{ .ptr = h, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
        }

        /// Keeps the reserve back until `release`. Large blocks are refused when it is not there.
        pub fn hold(h: *Self) void {
            h.careful = true;
            for (&h.held) |*at| if (at.* == null) {
                at.* = h.take(part);
            };
        }

        pub fn release(h: *Self) void {
            h.careful = false;
            for (&h.held) |*at| {
                if (at.*) |first| h.give(first, part);
                at.* = null;
            }
        }

        /// Whether a large block has to wait until there is more room.
        fn short(h: *const Self) bool {
            return h.careful and for (h.held) |at| {
                if (at == null) break true;
            } else false;
        }

        /// Finds pages next to each other.
        fn take(h: *Self, n: usize) ?usize {
            const end = h.end orelse Memory.pages();
            h.end = end;
            var at = h.low;
            var first = true;
            while (at < end) {
                at = h.nextFree(at, end);
                if (first) h.low = at;
                first = false;
                var stop = at;
                while (stop < end and stop - at < n and h.free_pages.isSet(stop)) stop += 1;
                if (stop - at == n) return h.use(at, n);
                if (stop == end) break;
                at = stop;
            }
            // The last free pages can be the start of the new block.
            var start = end;
            while (start > 0 and h.free_pages.isSet(start - 1)) start -= 1;
            const more = n - (end - start);
            const now = Memory.pages();
            // Nobody else asks for memory, so new pages follow the old ones.
            std.debug.assert(now == end);
            if (more > h.limit -| now or !Memory.grow(more)) return null;
            h.end = now + more;
            h.free_pages.setRangeValue(.{ .start = now, .end = now + more }, true);
            return h.use(start, n);
        }

        fn use(h: *Self, at: usize, n: usize) usize {
            h.free_pages.setRangeValue(.{ .start = at, .end = at + n }, false);
            return at;
        }

        fn give(h: *Self, at: usize, n: usize) void {
            h.free_pages.setRangeValue(.{ .start = at, .end = at + n }, true);
            h.low = @min(h.low, at);
        }

        fn nextFree(h: *const Self, from: usize, end: usize) usize {
            const bits = @bitSizeOf(std.StaticBitSet(max_pages).MaskInt);
            var i = from / bits;
            var word = h.free_pages.masks[i] >> @intCast(from % bits) << @intCast(from % bits);
            while (word == 0) {
                i += 1;
                if (i * bits >= end) return end;
                word = h.free_pages.masks[i];
            }
            return @min(end, i * bits + @ctz(word));
        }

        fn address(at: usize) usize {
            return Memory.base() + at * page;
        }

        /// The class of a small block, or null for one that takes whole pages.
        fn class(len: usize, alignment: Alignment) ?usize {
            const need = @max(len, alignment.toByteUnits(), 1 << smallest);
            return if (need > page / 2) null else std.math.log2_int_ceil(usize, need) - smallest;
        }

        fn pagesFor(len: usize) usize {
            return len / page + @intFromBool(len % page != 0);
        }

        fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, _: usize) ?[*]u8 {
            const h: *Self = @ptrCast(@alignCast(ctx));
            std.debug.assert(alignment.toByteUnits() <= page);
            const c = class(len, alignment) orelse {
                if (h.short()) return null;
                return @ptrFromInt(address(h.take(@max(1, pagesFor(len))) orelse return null));
            };
            if (h.lists[c] == 0) {
                // Small blocks may take from the reserve, because undo and closing need them.
                const at = h.take(1) orelse one: {
                    const spare = for (&h.held) |*at| {
                        if (at.* != null) break at;
                    } else return null;
                    h.give(spare.*.?, part);
                    spare.* = null;
                    break :one h.take(1) orelse return null;
                };
                const size = @as(usize, 1) << @intCast(c + smallest);
                var i: usize = page;
                while (i > 0) {
                    i -= size;
                    h.push(c, address(at) + i);
                }
            }
            const p: *usize = @ptrFromInt(h.lists[c]);
            h.lists[c] = p.*;
            return @ptrCast(p);
        }

        fn push(h: *Self, c: usize, at: usize) void {
            const p: *usize = @ptrFromInt(at);
            p.* = h.lists[c];
            h.lists[c] = at;
        }

        fn resize(ctx: *anyopaque, memory: []u8, alignment: Alignment, len: usize, _: usize) bool {
            const h: *Self = @ptrCast(@alignCast(ctx));
            const old = class(memory.len, alignment);
            const new = class(len, alignment);
            if (old != null or new != null) return if (old) |a| (if (new) |b| a == b else false) else false;
            const had = pagesFor(memory.len);
            const want = pagesFor(len);
            const at = (@intFromPtr(memory.ptr) - Memory.base()) / page;
            if (want < had) h.give(at + want, had - want);
            if (want <= had) return true;
            if (h.short()) return false;
            if (at + want > h.end.?) return false;
            for (at + had..at + want) |i| if (!h.free_pages.isSet(i)) return false;
            _ = h.use(at + had, want - had);
            return true;
        }

        fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ra: usize) ?[*]u8 {
            return if (resize(ctx, memory, alignment, len, ra)) memory.ptr else null;
        }

        fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, _: usize) void {
            const h: *Self = @ptrCast(@alignCast(ctx));
            if (class(memory.len, alignment)) |c| return h.push(c, @intFromPtr(memory.ptr));
            h.give((@intFromPtr(memory.ptr) - Memory.base()) / page, pagesFor(memory.len));
        }
    };
}

pub const Wasm = struct {
    pub fn base() usize {
        return 0;
    }
    pub fn pages() usize {
        return @wasmMemorySize(0);
    }
    pub fn grow(n: usize) bool {
        return @wasmMemoryGrow(0, n) != -1;
    }
};

const t = std.testing;

/// Address space of the machine that runs the tests.
const Fake = struct {
    const most = 4096;
    var space: []align(page) u8 = &.{};
    var count: usize = 0;
    /// Growing fails above this, as it does on a device with little memory.
    var room: usize = most;

    fn start(room_: usize) !void {
        space = try std.heap.page_allocator.alignedAlloc(u8, .fromByteUnits(page), most * page);
        count = 3;
        room = room_;
    }
    fn stop() void {
        std.heap.page_allocator.free(space);
    }
    pub fn base() usize {
        return @intFromPtr(space.ptr);
    }
    pub fn pages() usize {
        return count;
    }
    pub fn grow(n: usize) bool {
        if (count + n > room) return false;
        count += n;
        return true;
    }
};

test "blocks of every size keep what is in them, and freed memory is used again" {
    try Fake.start(Fake.most);
    defer Fake.stop();
    const h = try t.allocator.create(Heap(Fake));
    defer t.allocator.destroy(h);
    h.* = .{};
    const a = h.allocator();
    var rng = std.Random.DefaultPrng.init(3);
    const r = rng.random();
    var list: [60][]u8 = @splat(&.{});
    for (0..20000) |i| {
        const k = r.uintLessThan(usize, list.len);
        for (list[k]) |v| if (v != k) return error.Overwritten;
        const top: usize = if (r.uintLessThan(u8, 40) == 0) 40 * page else if (r.boolean()) page * 2 else 300;
        const len = r.uintLessThan(usize, top);
        if (i % 3 == 0) list[k] = try a.realloc(list[k], len) else {
            a.free(list[k]);
            list[k] = try a.alloc(u8, len);
        }
        @memset(list[k], @intCast(k));
    }
    for (list) |b| a.free(b);
    // Everything but the pages for small blocks is one piece again.
    const before = Fake.count;
    const all = try a.alloc(u8, (before - 3 - 200) * page);
    try t.expectEqual(before, Fake.count);
    a.free(all);
}

test "a full memory still has the reserve, and gets well again" {
    try Fake.start(2000);
    defer Fake.stop();
    const h = try t.allocator.create(Heap(Fake));
    defer t.allocator.destroy(h);
    h.* = .{};
    const a = h.allocator();
    var list: std.ArrayList([]u8) = .empty;
    defer list.deinit(t.allocator);
    h.hold();
    while (a.alloc(u8, 4 * page)) |b| try list.append(t.allocator, b) else |e| try t.expectEqual(error.OutOfMemory, e);
    h.release();
    try t.expect(list.items.len > 300);
    var saved: [parts][]u8 = undefined;
    for (&saved) |*b| b.* = try a.alloc(u8, part * page);
    // While the reserve is in use, changes are refused, but not small blocks.
    h.hold();
    try t.expectError(error.OutOfMemory, a.alloc(u8, page));
    const small = try a.alloc(u8, 100);
    a.free(small);
    h.release();
    for (saved) |b| a.free(b);
    for (list.items) |b| a.free(b);
    h.hold();
    const large = try a.alloc(u8, 1400 * page);
    a.free(large);
    h.release();
}

test "a limit is kept" {
    try Fake.start(Fake.most);
    defer Fake.stop();
    const h = try t.allocator.create(Heap(Fake));
    defer t.allocator.destroy(h);
    h.* = .{ .limit = 100 };
    const a = h.allocator();
    try t.expectError(error.OutOfMemory, a.alloc(u8, 98 * page));
    const b = try a.alloc(u8, 97 * page);
    try t.expectError(error.OutOfMemory, a.alloc(u8, 1));
    a.free(b);
    a.free(try a.alloc(u8, 1));
}
