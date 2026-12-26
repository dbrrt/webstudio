//! Identifies files and reads image dimensions before anything is decoded.
const std = @import("std");
const doc = @import("document.zig");
const svg = @import("svg.zig");

pub const Format = enum { png, jpeg, webp, psd, native, svg };
pub const Info = struct { format: Format, width: u32 = 0, height: u32 = 0 };

pub fn probe(b: []const u8) doc.Error!Info {
    const info = try detect(b);
    if (info.format != .native and info.format != .svg) {
        if (info.width == 0 or info.height == 0) return error.BadFile;
        try doc.checkSize(info.width, info.height);
    }
    return info;
}

fn detect(b: []const u8) doc.Error!Info {
    if (std.mem.startsWith(u8, b, "\x89PNG\r\n\x1a\n")) return png(b);
    if (std.mem.startsWith(u8, b, "\xff\xd8\xff")) return jpeg(b);
    if (b.len >= 12 and std.mem.eql(u8, b[0..4], "RIFF") and std.mem.eql(u8, b[8..12], "WEBP")) return webp(b);
    if (std.mem.startsWith(u8, b, "8BPS")) {
        if (b.len < 26) return error.BadFile;
        return .{ .format = .psd, .height = be(u32, b[14..]), .width = be(u32, b[18..]) };
    }
    if (std.mem.startsWith(u8, b, "WSTUDIO")) return .{ .format = .native };
    if (svg.detect(b)) return .{ .format = .svg };
    return error.Unsupported;
}

fn be(comptime T: type, b: []const u8) T {
    return std.mem.readInt(T, b[0..@sizeOf(T)], .big);
}

fn png(b: []const u8) doc.Error!Info {
    var i: usize = 8;
    var info: Info = .{ .format = .png };
    while (b.len - i >= 12) {
        const n: usize = be(u32, b[i..]);
        if (n > b.len - i - 12) return error.BadFile;
        const body = b[i + 4 .. i + 8 + n];
        if (std.hash.Crc32.hash(body) != be(u32, b[i + 8 + n ..])) return error.BadFile;
        if (std.mem.eql(u8, body[0..4], "IHDR") and n == 13) {
            info.width = be(u32, body[4..]);
            info.height = be(u32, body[8..]);
        }
        if (std.mem.eql(u8, body[0..4], "IEND")) return info;
        i += n + 12;
    }
    return error.BadFile;
}

fn jpeg(b: []const u8) doc.Error!Info {
    if (std.mem.lastIndexOf(u8, b, "\xff\xd9") == null) return error.BadFile;
    var i: usize = 2;
    while (i + 9 < b.len) {
        if (b[i] != 0xff) return error.BadFile;
        const m = b[i + 1];
        if (m == 0xff) {
            i += 1;
            continue;
        }
        if (m >= 0xc0 and m <= 0xcf and m != 0xc4 and m != 0xc8 and m != 0xcc)
            return .{ .format = .jpeg, .height = be(u16, b[i + 5 ..]), .width = be(u16, b[i + 7 ..]) };
        if (m == 0xda) return error.BadFile;
        const n = be(u16, b[i + 2 ..]);
        if (n < 2) return error.BadFile;
        i += 2 + @as(usize, n);
    }
    return error.BadFile;
}

fn webp(b: []const u8) doc.Error!Info {
    if (b.len < 30 or std.mem.readInt(u32, b[4..8], .little) > b.len - 8) return error.BadFile;
    var info: Info = .{ .format = .webp };
    if (std.mem.eql(u8, b[12..16], "VP8X")) {
        info.width = 1 + @as(u32, std.mem.readInt(u24, b[24..27], .little));
        info.height = 1 + @as(u32, std.mem.readInt(u24, b[27..30], .little));
    } else if (std.mem.eql(u8, b[12..16], "VP8L")) {
        const v = std.mem.readInt(u32, b[21..25], .little);
        info.width = 1 + (v & 0x3fff);
        info.height = 1 + ((v >> 14) & 0x3fff);
    } else if (std.mem.eql(u8, b[12..16], "VP8 ")) {
        info.width = std.mem.readInt(u16, b[26..28], .little) & 0x3fff;
        info.height = std.mem.readInt(u16, b[28..30], .little) & 0x3fff;
    } else return error.BadFile;
    return info;
}
