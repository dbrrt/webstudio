//! Reads the two kinds of nested settings in PSD files: descriptors, and the text form that describes type.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ BadFile, OutOfMemory };

/// Everything lives in the arena that the reader was given.
pub const Value = union(enum) {
    object: Object,
    list: []const Value,
    number: f64,
    /// A number with a unit, such as "#Pxl".
    measure: struct { unit: [4]u8, value: f64 },
    text: []const u8,
    /// One of several choices.
    choice: []const u8,
    yes: bool,
    numbers: []const f64,
    raw: []const u8,
    nothing,
};

pub const Object = struct {
    class: []const u8 = "",
    keys: []const []const u8 = &.{},
    values: []const Value = &.{},

    pub fn get(o: Object, key: []const u8) ?Value {
        for (o.keys, o.values) |k, v| if (std.mem.eql(u8, k, key)) return v;
        return null;
    }
    pub fn object(o: Object, key: []const u8) ?Object {
        const v = o.get(key) orelse return null;
        return if (v == .object) v.object else null;
    }
    pub fn list(o: Object, key: []const u8) []const Value {
        const v = o.get(key) orelse return &.{};
        return if (v == .list) v.list else &.{};
    }
    pub fn number(o: Object, key: []const u8) ?f64 {
        return switch (o.get(key) orelse return null) {
            .number => |v| v,
            .measure => |v| v.value,
            else => null,
        };
    }
    pub fn choice(o: Object, key: []const u8) []const u8 {
        const v = o.get(key) orelse return "";
        return if (v == .choice) v.choice else "";
    }
    pub fn text(o: Object, key: []const u8) ?[]const u8 {
        const v = o.get(key) orelse return null;
        return if (v == .text) v.text else null;
    }
    pub fn yes(o: Object, key: []const u8, default: bool) bool {
        const v = o.get(key) orelse return default;
        return if (v == .yes) v.yes else default;
    }
};

const max_depth = 40;

const Binary = struct {
    arena: Allocator,
    b: []const u8,
    i: usize = 0,

    fn take(r: *Binary, n: usize) ![]const u8 {
        if (n > r.b.len - r.i) return error.BadFile;
        defer r.i += n;
        return r.b[r.i..][0..n];
    }
    fn int(r: *Binary, comptime T: type) !T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .big);
    }
    fn double(r: *Binary) !f64 {
        return @bitCast(try r.int(u64));
    }
    /// Keys have four letters, or a length and then any number of them.
    fn key(r: *Binary) ![]const u8 {
        const n = try r.int(u32);
        return r.take(if (n == 0) 4 else n);
    }
    fn unicode(r: *Binary) ![]const u8 {
        const n = try r.int(u32);
        if (n > (r.b.len - r.i) / 2) return error.BadFile;
        return utf8(r.arena, try r.take(n * 2));
    }
    /// How many values follow. Each takes at least one byte.
    fn count(r: *Binary) !usize {
        const n = try r.int(u32);
        return if (n > r.b.len - r.i) error.BadFile else n;
    }

    fn object(r: *Binary, depth: usize) Error!Object {
        if (depth > max_depth) return error.BadFile;
        _ = try r.unicode();
        const class = try r.key();
        const n = try r.count();
        const keys = try r.arena.alloc([]const u8, n);
        const values = try r.arena.alloc(Value, n);
        for (keys, values) |*k, *v| {
            k.* = try r.key();
            v.* = try r.value(depth + 1);
        }
        return .{ .class = class, .keys = keys, .values = values };
    }

    fn value(r: *Binary, depth: usize) Error!Value {
        if (depth > max_depth) return error.BadFile;
        const kind = std.meta.stringToEnum(enum { Objc, GlbO, VlLs, doub, UntF, UnFl, TEXT, @"enum", long, comp, bool, type, GlbC, alis, Pth, tdta, @"obj " }, try r.take(4)) orelse return error.BadFile;
        switch (kind) {
            .Objc, .GlbO => return .{ .object = try r.object(depth + 1) },
            .VlLs => {
                const out = try r.arena.alloc(Value, try r.count());
                for (out) |*v| v.* = try r.value(depth + 1);
                return .{ .list = out };
            },
            .doub => return .{ .number = try r.double() },
            .UntF => {
                const unit = (try r.take(4))[0..4].*;
                return .{ .measure = .{ .unit = unit, .value = try r.double() } };
            },
            .UnFl => {
                _ = try r.take(4);
                const out = try r.arena.alloc(f64, try r.count());
                for (out) |*v| v.* = try r.double();
                return .{ .numbers = out };
            },
            .TEXT => return .{ .text = try r.unicode() },
            .@"enum" => {
                _ = try r.key();
                return .{ .choice = try r.key() };
            },
            .long => return .{ .number = @floatFromInt(try r.int(i32)) },
            .comp => return .{ .number = @floatFromInt(try r.int(i64)) },
            .bool => return .{ .yes = (try r.take(1))[0] != 0 },
            .type, .GlbC => {
                _ = try r.unicode();
                _ = try r.key();
                return .nothing;
            },
            .alis, .Pth, .tdta => return .{ .raw = try r.take(try r.int(u32)) },
            .@"obj " => {
                for (0..try r.count()) |_| {
                    const form = std.meta.stringToEnum(enum { prop, Clss, Enmr, rele, Idnt, indx, name }, try r.take(4)) orelse return error.BadFile;
                    if (form != .Idnt and form != .indx) {
                        _ = try r.unicode();
                        _ = try r.key();
                    }
                    switch (form) {
                        .prop => _ = try r.key(),
                        .Clss => {},
                        .Enmr => {
                            _ = try r.key();
                            _ = try r.key();
                        },
                        .rele, .Idnt, .indx => _ = try r.int(u32),
                        .name => _ = try r.unicode(),
                    }
                }
                return .nothing;
            },
        }
    }
};

/// Reads a descriptor behind its version, and says how long both are.
pub fn read(arena: Allocator, b: []const u8, used: ?*usize) Error!Object {
    var r: Binary = .{ .arena = arena, .b = b };
    if (try r.int(u32) != 16) return error.BadFile;
    const o = try r.object(0);
    if (used) |n| n.* = r.i;
    return o;
}

/// Turns UTF-16 with the high byte first into UTF-8, without the zeros at its end.
fn utf8(arena: Allocator, b: []const u8) Error![]const u8 {
    const units = try arena.alloc(u16, b.len / 2);
    for (units, 0..) |*u, i| u.* = std.mem.nativeToLittle(u16, std.mem.readInt(u16, b[i * 2 ..][0..2], .big));
    var n = units.len;
    while (n > 0 and units[n - 1] == 0) n -= 1;
    return std.unicode.utf16LeToUtf8Alloc(arena, units[0..n]) catch |e| if (e == error.OutOfMemory) error.OutOfMemory else "";
}

/// The text form: names in << >>, lists in [ ], and texts in ( ).
const Words = struct {
    arena: Allocator,
    b: []const u8,
    i: usize = 0,

    fn next(r: *Words) u8 {
        while (r.i < r.b.len and (std.ascii.isWhitespace(r.b[r.i]) or r.b[r.i] == 0)) r.i += 1;
        return if (r.i < r.b.len) r.b[r.i] else 0;
    }

    fn word(r: *Words) []const u8 {
        const from = r.i;
        while (r.i < r.b.len and !std.ascii.isWhitespace(r.b[r.i]) and std.mem.indexOfScalar(u8, "<>[]()/\x00", r.b[r.i]) == null) r.i += 1;
        return r.b[from..r.i];
    }

    fn value(r: *Words, depth: usize) Error!Value {
        if (depth > max_depth) return error.BadFile;
        switch (r.next()) {
            '<' => {
                if (!std.mem.startsWith(u8, r.b[r.i..], "<<")) return error.BadFile;
                r.i += 2;
                var keys: std.ArrayList([]const u8) = .empty;
                var values: std.ArrayList(Value) = .empty;
                while (true) switch (r.next()) {
                    '>' => {
                        if (!std.mem.startsWith(u8, r.b[r.i..], ">>")) return error.BadFile;
                        r.i += 2;
                        return .{ .object = .{ .keys = keys.items, .values = values.items } };
                    },
                    '/' => {
                        r.i += 1;
                        try keys.append(r.arena, r.word());
                        try values.append(r.arena, try r.value(depth + 1));
                    },
                    else => return error.BadFile,
                };
            },
            '[' => {
                r.i += 1;
                var out: std.ArrayList(Value) = .empty;
                while (r.next() != ']') try out.append(r.arena, try r.value(depth + 1));
                r.i += 1;
                return .{ .list = out.items };
            },
            '(' => {
                r.i += 1;
                var out: std.ArrayList(u8) = .empty;
                while (true) {
                    if (r.i >= r.b.len) return error.BadFile;
                    var c = r.b[r.i];
                    r.i += 1;
                    if (c == ')') break;
                    if (c == '\\') {
                        if (r.i >= r.b.len) return error.BadFile;
                        c = r.b[r.i];
                        r.i += 1;
                    }
                    try out.append(r.arena, c);
                }
                if (std.mem.startsWith(u8, out.items, "\xfe\xff")) return .{ .text = try utf8(r.arena, out.items[2..]) };
                return .{ .text = if (std.unicode.utf8ValidateSlice(out.items)) out.items else "" };
            },
            '/' => {
                r.i += 1;
                return .{ .choice = r.word() };
            },
            else => {
                const w = r.word();
                if (w.len == 0) return error.BadFile;
                if (std.mem.eql(u8, w, "true")) return .{ .yes = true };
                if (std.mem.eql(u8, w, "false")) return .{ .yes = false };
                return if (std.fmt.parseFloat(f64, w)) |v| .{ .number = v } else |_| .nothing;
            },
        }
    }
};

pub fn words(arena: Allocator, b: []const u8) Error!Object {
    var r: Words = .{ .arena = arena, .b = b };
    const v = try r.value(0);
    return if (v == .object) v.object else error.BadFile;
}
