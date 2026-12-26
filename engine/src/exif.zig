//! Photo information (Exif) in PNG, JPEG and WebP files: found, cleaned and put into other files.
//! The information is a small TIFF file. It is changed in place, so that every position in it stays right.
const std = @import("std");
const Allocator = std.mem.Allocator;
const doc = @import("document.zig");

/// What fits into a JPEG file.
pub const max_len = 65533 - 6 - 2;

/// The information in a file, or null when there is none that can be read.
pub fn find(b: []const u8) ?[]const u8 {
    const found = blk: {
        if (std.mem.startsWith(u8, b, "\x89PNG\r\n\x1a\n")) {
            var i: usize = 8;
            while (b.len - i >= 12) {
                const n: usize = std.mem.readInt(u32, b[i..][0..4], .big);
                if (n > b.len - i - 12) return null;
                if (std.mem.eql(u8, b[i + 4 ..][0..4], "eXIf")) break :blk b[i + 8 ..][0..n];
                i += n + 12;
            }
        } else if (std.mem.startsWith(u8, b, "\xff\xd8")) {
            var i: usize = 2;
            while (b.len - i >= 4 and b[i] == 0xff and b[i + 1] != 0xda) {
                const n: usize = std.mem.readInt(u16, b[i + 2 ..][0..2], .big);
                if (n < 2 or n > b.len - i - 2) return null;
                const body = b[i + 4 .. i + 2 + n];
                if (b[i + 1] == 0xe1 and std.mem.startsWith(u8, body, "Exif\x00\x00")) break :blk body[6..];
                i += n + 2;
            }
        } else if (b.len >= 12 and std.mem.eql(u8, b[0..4], "RIFF") and std.mem.eql(u8, b[8..12], "WEBP")) {
            var i: usize = 12;
            while (b.len - i >= 8) {
                const n: usize = std.mem.readInt(u32, b[i + 4 ..][0..4], .little);
                if (n > b.len - i - 8) return null;
                const body = b[i + 8 ..][0..n];
                // Some programs repeat the start of the JPEG form here.
                if (std.mem.eql(u8, b[i..][0..4], "EXIF")) break :blk if (std.mem.startsWith(u8, body, "Exif\x00\x00")) body[6..] else body;
                i += n + n % 2;
                if (b.len - i < 8) return null;
                i += 8;
            }
        }
        return null;
    };
    return if (valid(found)) found else null;
}

pub fn valid(b: []const u8) bool {
    if (b.len > max_len or b.len < 14) return false;
    const e = Info.of(b) orelse return false;
    return e.directory(e.int(u32, 4) orelse return false) != null;
}

/// Whether the information says where the picture was taken.
pub fn located(b: []const u8) bool {
    const e = Info.of(b) orelse return false;
    const first = e.directory(e.int(u32, 4) orelse return false) orelse return false;
    for (0..first.count) |i| if (e.int(u16, first.entry(i)) == gps) return true;
    return false;
}

const gps = 0x8825;

const Info = struct {
    b: []const u8,
    order: std.builtin.Endian,

    const Directory = struct {
        at: usize,
        count: usize,

        fn entry(d: Directory, i: usize) usize {
            return d.at + 2 + i * 12;
        }
        fn next(d: Directory) usize {
            return d.at + 2 + d.count * 12;
        }
    };

    fn of(b: []const u8) ?Info {
        if (std.mem.startsWith(u8, b, "II\x2a\x00")) return .{ .b = b, .order = .little };
        if (std.mem.startsWith(u8, b, "MM\x00\x2a")) return .{ .b = b, .order = .big };
        return null;
    }

    fn int(e: Info, comptime T: type, at: usize) ?T {
        const n = @sizeOf(T);
        if (at > e.b.len or e.b.len - at < n) return null;
        return std.mem.readInt(T, e.b[at..][0..n], e.order);
    }

    fn directory(e: Info, at: usize) ?Directory {
        if (at < 8) return null;
        const n = e.int(u16, at) orelse return null;
        const d: Directory = .{ .at = at, .count = n };
        return if (n == 0 or d.next() > e.b.len) null else d;
    }

    /// The bytes of a value that does not fit into its entry.
    fn outside(e: Info, entry: usize) ?[2]usize {
        const size: u64 = switch (e.int(u16, entry + 2) orelse return null) {
            1, 2, 6, 7 => 1,
            3, 8 => 2,
            4, 9, 11 => 4,
            5, 10, 12 => 8,
            else => return null,
        };
        const n = size * (e.int(u32, entry + 4) orelse return null);
        const at = e.int(u32, entry + 8) orelse return null;
        return if (n <= 4 or n > e.b.len or at < 8 or at > e.b.len - @as(usize, @intCast(n))) null else .{ at, @intCast(n) };
    }
};

/// Prepares information for a picture of this size that is upright. The small preview goes, because it shows
/// the picture before it was edited, and so does the location unless it is wanted.
pub fn clean(gpa: Allocator, from: []const u8, location: bool, w: u32, h: u32) doc.Error![]u8 {
    if (!valid(from)) return error.BadFile;
    const b = try gpa.dupe(u8, from);
    const e = Info.of(b).?;
    const first = e.directory(e.int(u32, 4).?).?;
    // The preview is in the second directory.
    if (first.next() + 4 <= b.len) {
        if (e.directory(e.int(u32, first.next()).?)) |second| if (second.at != first.at) {
            var at: ?usize = null;
            var n: ?usize = null;
            for (0..second.count) |i| switch (e.int(u16, second.entry(i)).?) {
                0x201 => at = if (e.int(u32, second.entry(i) + 8)) |v| v else null,
                0x202 => n = if (e.int(u32, second.entry(i) + 8)) |v| v else null,
                else => {},
            };
            if (at != null and n != null and at.? >= 8 and at.? <= b.len and n.? <= b.len - at.?) @memset(b[at.?..][0..n.?], 0);
            wipe(b, e, second, first);
        };
        @memset(b[first.next()..][0..4], 0);
    }
    var i: usize = 0;
    var d = first;
    while (i < d.count) {
        const at = d.entry(i);
        switch (e.int(u16, at).?) {
            0x112 => set(b, e, at, 1),
            0x8769 => if (e.int(u32, at + 8)) |p| if (e.directory(p)) |more| {
                for (0..more.count) |k| switch (e.int(u16, more.entry(k)).?) {
                    0xa002 => set(b, e, more.entry(k), w),
                    0xa003 => set(b, e, more.entry(k), h),
                    else => {},
                };
            },
            gps => if (!location) {
                if (e.directory(e.int(u32, at + 8).?)) |place| if (place.at != d.at) wipe(b, e, place, d);
                // The entries after it move up, and so does the end of the list.
                const end = d.next() + @as(usize, if (d.next() + 4 <= b.len) 4 else 0);
                std.mem.copyForwards(u8, b[at .. end - 12], b[at + 12 .. end]);
                @memset(b[end - 12 .. end], 0);
                d.count -= 1;
                std.mem.writeInt(u16, b[d.at..][0..2], @intCast(d.count), e.order);
                continue;
            },
            else => {},
        }
        i += 1;
    }
    return b;
}

/// Clears a directory and its values, but nothing of the main one, which damaged files can point into.
fn wipe(b: []u8, e: Info, d: Info.Directory, main: Info.Directory) void {
    for (0..d.count) |i| if (e.outside(d.entry(i))) |v| {
        if (v[0] >= main.next() or v[0] + v[1] <= main.at) @memset(b[v[0]..][0..v[1]], 0);
    };
    if (d.at >= main.next() or d.next() <= main.at) @memset(b[d.at..d.next()], 0);
}

fn set(b: []u8, e: Info, entry: usize, v: u32) void {
    switch (e.int(u16, entry + 2).?) {
        3 => {
            @memset(b[entry + 8 ..][0..4], 0);
            std.mem.writeInt(u16, b[entry + 8 ..][0..2], @truncate(@min(v, 65535)), e.order);
        },
        4 => std.mem.writeInt(u32, b[entry + 8 ..][0..4], v, e.order),
        else => {},
    }
}

/// Returns a copy of a PNG, JPEG or WebP file with the information in it. The file must not have any yet.
pub fn insert(gpa: Allocator, file: []const u8, info: []const u8) doc.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var n4: [4]u8 = undefined;
    if (std.mem.startsWith(u8, file, "\x89PNG\r\n\x1a\n") and file.len >= 33) {
        try out.appendSlice(gpa, file[0..33]);
        std.mem.writeInt(u32, &n4, @intCast(info.len), .big);
        try out.appendSlice(gpa, &n4);
        const from = out.items.len;
        try out.appendSlice(gpa, "eXIf");
        try out.appendSlice(gpa, info);
        std.mem.writeInt(u32, &n4, std.hash.Crc32.hash(out.items[from..]), .big);
        try out.appendSlice(gpa, &n4);
        try out.appendSlice(gpa, file[33..]);
    } else if (std.mem.startsWith(u8, file, "\xff\xd8\xff")) {
        if (info.len > max_len) return error.TooLarge;
        // The JFIF block, where there is one, stays first.
        const at: usize = if (file.len > 6 and file[3] == 0xe0) 4 + @as(usize, std.mem.readInt(u16, file[4..6], .big)) else 2;
        if (at > file.len) return error.BadFile;
        try out.appendSlice(gpa, file[0..at]);
        try out.appendSlice(gpa, "\xff\xe1");
        std.mem.writeInt(u16, n4[0..2], @intCast(info.len + 8), .big);
        try out.appendSlice(gpa, n4[0..2]);
        try out.appendSlice(gpa, "Exif\x00\x00");
        try out.appendSlice(gpa, info);
        try out.appendSlice(gpa, file[at..]);
    } else if (file.len >= 30 and std.mem.eql(u8, file[0..4], "RIFF") and std.mem.eql(u8, file[8..12], "WEBP")) {
        try out.appendSlice(gpa, file[0..12]);
        if (std.mem.eql(u8, file[12..16], "VP8X")) {
            try out.appendSlice(gpa, file[12..]);
            out.items[20] |= 8;
        } else {
            // The simple form has no place for more than the picture.
            const probe = @import("probe.zig");
            const s = try probe.probe(file);
            const clear = std.mem.eql(u8, file[12..16], "VP8L") and file[24] & 0x10 != 0;
            var head: [18]u8 = "VP8X\x0a\x00\x00\x00".* ++ .{ if (clear) @as(u8, 0x18) else 8, 0, 0, 0 } ++ @as([6]u8, @splat(0));
            std.mem.writeInt(u24, head[12..15], @intCast(s.width - 1), .little);
            std.mem.writeInt(u24, head[15..18], @intCast(s.height - 1), .little);
            try out.appendSlice(gpa, &head);
            try out.appendSlice(gpa, file[12..]);
        }
        if (out.items.len % 2 == 1) try out.append(gpa, 0);
        try out.appendSlice(gpa, "EXIF");
        std.mem.writeInt(u32, &n4, @intCast(info.len), .little);
        try out.appendSlice(gpa, &n4);
        try out.appendSlice(gpa, info);
        if (info.len % 2 == 1) try out.append(gpa, 0);
        std.mem.writeInt(u32, out.items[4..8], @intCast(out.items.len - 8), .little);
    } else return error.Unsupported;
    return out.toOwnedSlice(gpa);
}
