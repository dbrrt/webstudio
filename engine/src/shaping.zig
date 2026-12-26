//! Kerning and ligatures from the OpenType tables GPOS and GSUB, for scripts that need no other shaping.
//! The data is untrusted: every read is checked.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// The parts of a table that apply to Latin text, in their order.
pub const Rules = struct {
    data: []const u8 = &.{},
    /// For each rule, where its variants start. The first one that fits is used. Owned.
    lookups: [][]usize = &.{},

    pub const Kind = enum { kerning, ligatures };

    /// `data` is the table. What is damaged or of another kind is left out.
    pub fn init(gpa: Allocator, data: []const u8, kind: Kind) error{OutOfMemory}!Rules {
        var out: Rules = .{ .data = data };
        out.lookups = out.find(gpa, kind) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory else &.{};
        return out;
    }

    pub fn deinit(r: *Rules, gpa: Allocator) void {
        for (r.lookups) |l| gpa.free(l);
        gpa.free(r.lookups);
    }

    fn get(r: *const Rules, comptime T: type, at: usize) !T {
        const n = @sizeOf(T);
        if (at > r.data.len or n > r.data.len - at) return error.BadFile;
        return std.mem.readInt(T, r.data[at..][0..n], .big);
    }

    fn find(r: *const Rules, gpa: Allocator, kind: Kind) ![][]usize {
        const scripts: usize = try r.get(u16, 4);
        const features: usize = try r.get(u16, 6);
        const all: usize = try r.get(u16, 8);
        var script: ?usize = null;
        for ([_]*const [4]u8{ "latn", "DFLT" }) |want| {
            for (0..try r.get(u16, scripts)) |i| {
                const at = scripts + 2 + i * 6;
                if (script == null and try r.get(u32, at) == std.mem.readInt(u32, want, .big)) script = scripts + try r.get(u16, at + 4);
            }
        }
        const s = script orelse return &.{};
        const language = try r.get(u16, s);
        if (language == 0) return &.{};
        var chosen: std.ArrayList(u16) = .empty;
        defer chosen.deinit(gpa);
        for (0..try r.get(u16, s + language + 4)) |i| {
            const at = features + 2 + @as(usize, try r.get(u16, s + language + 6 + i * 2)) * 6;
            const tag = try r.get(u32, at);
            const wanted = switch (kind) {
                .kerning => tag == std.mem.readInt(u32, "kern", .big),
                .ligatures => tag == std.mem.readInt(u32, "liga", .big) or tag == std.mem.readInt(u32, "rlig", .big),
            };
            if (!wanted) continue;
            const f = features + try r.get(u16, at + 4);
            for (0..try r.get(u16, f + 2)) |k| {
                const l = try r.get(u16, f + 4 + k * 2);
                if (std.mem.indexOfScalar(u16, chosen.items, l) == null) try chosen.append(gpa, l);
            }
        }
        std.mem.sort(u16, chosen.items, {}, std.sort.asc(u16));
        var out: std.ArrayList([]usize) = .empty;
        errdefer {
            for (out.items) |l| gpa.free(l);
            out.deinit(gpa);
        }
        const own: u16 = if (kind == .kerning) 2 else 4;
        const wrapped: u16 = if (kind == .kerning) 9 else 7;
        for (chosen.items) |i| {
            const l = all + try r.get(u16, all + 2 + @as(usize, i) * 2);
            const t = try r.get(u16, l);
            if (t != own and t != wrapped) continue;
            var subs: std.ArrayList(usize) = .empty;
            errdefer subs.deinit(gpa);
            for (0..try r.get(u16, l + 4)) |k| {
                var at = l + try r.get(u16, l + 6 + k * 2);
                if (t == wrapped) {
                    if (try r.get(u16, at + 2) != own) continue;
                    at += try r.get(u32, at + 4);
                }
                try subs.append(gpa, at);
            }
            try out.append(gpa, try subs.toOwnedSlice(gpa));
        }
        return out.toOwnedSlice(gpa);
    }

    /// Where a glyph is in a list of glyphs.
    fn covered(r: *const Rules, at: usize, g: u16) !?usize {
        const format = try r.get(u16, at);
        var lo: usize = 0;
        var hi: usize = try r.get(u16, at + 2);
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (format == 1) {
                const v = try r.get(u16, at + 4 + mid * 2);
                if (v == g) return mid;
                if (v < g) lo = mid + 1 else hi = mid;
            } else {
                const e = at + 4 + mid * 6;
                const first = try r.get(u16, e);
                if (g < first) hi = mid else if (g > try r.get(u16, e + 2)) lo = mid + 1 else return @as(usize, try r.get(u16, e + 4)) + g - first;
            }
        }
        return null;
    }

    fn class(r: *const Rules, at: usize, g: u16) !usize {
        if (try r.get(u16, at) == 1) {
            const first = try r.get(u16, at + 2);
            return if (g < first or g - first >= try r.get(u16, at + 4)) 0 else try r.get(u16, at + 6 + @as(usize, g - first) * 2);
        }
        var lo: usize = 0;
        var hi: usize = try r.get(u16, at + 2);
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const e = at + 4 + mid * 6;
            if (g < try r.get(u16, e)) hi = mid else if (g > try r.get(u16, e + 2)) lo = mid + 1 else return try r.get(u16, e + 4);
        }
        return 0;
    }

    /// The change of distance between two glyphs, in font units.
    pub fn pair(r: *const Rules, left: u16, right: u16) f64 {
        var sum: f64 = 0;
        for (r.lookups) |subs| for (subs) |at| {
            sum += (r.between(at, left, right) catch null) orelse continue;
            break;
        };
        return sum;
    }

    fn between(r: *const Rules, at: usize, left: u16, right: u16) !?f64 {
        const i = try r.covered(at + try r.get(u16, at + 2), left) orelse return null;
        const has = [2]u16{ try r.get(u16, at + 4), try r.get(u16, at + 6) };
        const sizes = [2]usize{ 2 * @as(usize, @popCount(has[0])), 2 * @as(usize, @popCount(has[1])) };
        // Only the advance of the first glyph matters here, which comes after two placements.
        const skip = 2 * @as(usize, @popCount(has[0] & 3));
        const size = sizes[0] + sizes[1];
        const value = switch (try r.get(u16, at)) {
            1 => blk: {
                const set = at + try r.get(u16, at + 10 + i * 2);
                var lo: usize = 0;
                var hi: usize = try r.get(u16, set);
                while (lo < hi) {
                    const mid = lo + (hi - lo) / 2;
                    const e = set + 2 + mid * (2 + size);
                    const g = try r.get(u16, e);
                    if (g == right) break :blk e + 2;
                    if (g < right) lo = mid + 1 else hi = mid;
                }
                return null;
            },
            2 => blk: {
                const a = try r.class(at + try r.get(u16, at + 8), left);
                const b = try r.class(at + try r.get(u16, at + 10), right);
                const across: usize = try r.get(u16, at + 14);
                if (a >= try r.get(u16, at + 12) or b >= across) return error.BadFile;
                break :blk at + 16 + (a * across + b) * size;
            },
            else => return null,
        };
        return if (has[0] & 4 == 0) 0 else @floatFromInt(try r.get(i16, value + skip));
    }

    /// The glyph that replaces the first ones of `all`, and how many it replaces.
    pub fn ligature(r: *const Rules, all: []const u16) ?struct { u16, usize } {
        if (all.len < 2) return null;
        for (r.lookups) |subs| for (subs) |at| {
            const found = r.joined(at, all) catch continue;
            if (found) |v| return .{ v[0], v[1] };
        };
        return null;
    }

    fn joined(r: *const Rules, at: usize, all: []const u16) !?[2]u16 {
        const i = try r.covered(at + try r.get(u16, at + 2), all[0]) orelse return null;
        const set = at + try r.get(u16, at + 6 + i * 2);
        next: for (0..try r.get(u16, set)) |k| {
            const l = set + try r.get(u16, set + 2 + k * 2);
            const count = try r.get(u16, l + 2);
            if (count < 2 or count > all.len) continue;
            for (all[1..count], 0..) |g, j| if (g != try r.get(u16, l + 4 + j * 2)) continue :next;
            return .{ try r.get(u16, l), count };
        }
        return null;
    }
};
