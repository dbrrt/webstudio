//! The .figfool file: a version line, then JSON. A value that is at its default is left out.
//! Version 1 kept fewer values and is still read.
const std = @import("std");
const Allocator = std.mem.Allocator;
const session = @import("session.zig");
const Document = session.Document;
const Error = session.Error;
const Value = std.json.Value;

const header = "FIGFOOL2\n";
const header_1 = "FIGFOOL1\n";
const max_id = 1 << 30;

/// What a file keeps of a document, next to its lists. The rest belongs to the view.
const kept = .{
    "name",       "board",       "next_id",    "active_page", "next_page_id", "variable",   "var_kind",   "var_value",
    "mode",       "dark_value",  "proto",      "start_frame", "device",       "ready",      "vote",       "variant_prop",
    "library",    "snap",        "pixel_grid", "pixel_scale", "style_name",   "style_fill", "style_size", "style_shadow",
    "style_grid", "missing_font",
};
const lists = .{ "pages", "layers", "slices", "guides", "links", "notes" };

pub fn save(d: *const Document, gpa: Allocator) Error![]u8 {
    var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 512);
    errdefer out.deinit();
    write(d, &out.writer) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn write(d: *const Document, w: *std.Io.Writer) !void {
    try w.writeAll(header ++ "{");
    var first = true;
    inline for (kept) |name| try writeField(Document, d, name, w, &first);
    inline for (lists) |name| {
        try w.print(",\"{s}\":[", .{name});
        for (@field(d, name).items, 0..) |item, i| {
            if (i != 0) try w.writeAll(",");
            try w.writeAll("{");
            var first_field = true;
            inline for (std.meta.fields(@TypeOf(item))) |f| try writeField(@TypeOf(item), &item, f.name, w, &first_field);
            try w.writeAll("}");
        }
        try w.writeAll("]");
    }
    try w.writeAll("}");
}

fn writeField(comptime T: type, value: *const T, comptime name: []const u8, w: *std.Io.Writer, first: *bool) !void {
    if (comptime isLength(T, name)) return;
    const v = @field(value, name);
    const F = @TypeOf(v);
    if (comptime defaultOf(T, name)) |default| {
        const same = if (F == []u8) v.len == 0 else std.meta.eql(v, default);
        if (same) return;
    }
    if (!first.*) try w.writeAll(",");
    first.* = false;
    try w.print("\"{s}\":", .{name});
    if (comptime @hasField(T, name ++ "_len")) {
        const text: []const u8 = v[0..@field(value, name ++ "_len")];
        return w.print("{f}", .{std.json.fmt(text, .{})});
    }
    switch (@typeInfo(F)) {
        .bool => try w.print("{}", .{v}),
        .int, .float => try w.print("{d}", .{v}),
        .@"enum" => try w.print("\"{s}\"", .{@tagName(v)}),
        .array => {
            try w.writeAll("[");
            for (v, 0..) |n, i| try w.print("{s}{d}", .{ if (i == 0) "" else ",", n });
            try w.writeAll("]");
        },
        else => try w.print("{f}", .{std.json.fmt(@as([]const u8, v), .{})}),
    }
}

/// Reads a whole file before the open document is touched.
pub fn open(gpa: Allocator, bytes: []const u8) Error!Document {
    const body = if (std.mem.startsWith(u8, bytes, header)) bytes[header.len..] else if (std.mem.startsWith(u8, bytes, header_1)) bytes[header_1.len..] else return error.BadFile;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = std.json.parseFromSliceLeaky(Value, arena, body, .{}) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    if (root != .object) return error.BadFile;
    if (root.object.get("name") == null) return error.BadFile;

    var d = Document.init(gpa);
    errdefer d.deinit();
    d.open = true;
    inline for (kept) |name| try readField(Document, &d, name, gpa, root.object);
    inline for (lists) |name| if (root.object.get(name)) |list| {
        if (list != .array) return error.BadFile;
        const T = std.meta.Child(@TypeOf(@field(d, name).items));
        for (list.array.items) |item| {
            if (item != .object) return error.BadFile;
            try @field(d, name).append(gpa, blank(T));
            const target = &@field(d, name).items[@field(d, name).items.len - 1];
            inline for (std.meta.fields(T)) |f| try readField(T, target, f.name, gpa, item.object);
        }
    };
    try settle(&d, arena);
    return d;
}

/// Checks the ids, and moves a layer whose parent is missing or inside it to the page.
fn settle(d: *Document, arena: Allocator) Error!void {
    if (d.next_id == 0 or d.next_id > max_id) return error.BadFile;
    if (d.next_page_id == 0 or d.next_page_id > max_id) return error.BadFile;
    var page_seen: std.AutoHashMapUnmanaged(u32, void) = .empty;
    if (d.pages.items.len == 0) {
        try d.pages.append(d.gpa, .{ .id = 1, .name = try d.gpa.dupe(u8, "Page 1") });
    }
    for (d.pages.items) |p| {
        if (p.id == 0 or p.id >= max_id) return error.BadFile;
        if ((try page_seen.getOrPut(arena, p.id)).found_existing) return error.BadFile;
        d.next_page_id = @max(d.next_page_id, p.id + 1);
    }
    if (!page_seen.contains(d.active_page)) d.active_page = d.pages.items[0].id;

    var seen: std.AutoHashMapUnmanaged(u32, void) = .empty;
    for (d.layers.items) |l| {
        if (l.id == 0 or l.id >= max_id or l.point_count > l.pts.len / 2) return error.BadFile;
        if ((try seen.getOrPut(arena, l.id)).found_existing) return error.BadFile;
        d.next_id = @max(d.next_id, l.id + 1);
    }
    for (d.layers.items) |*l| {
        if (l.parent != 0 and (!seen.contains(l.parent) or d.isInside(l.parent, l.id))) l.parent = 0;
        if (!page_seen.contains(l.page)) l.page = d.pages.items[0].id;
    }
}

fn readField(comptime T: type, target: *T, comptime name: []const u8, gpa: Allocator, from: std.json.ObjectMap) Error!void {
    if (comptime isLength(T, name)) return;
    const v = from.get(name) orelse return;
    const F = @FieldType(T, name);
    const field = &@field(target, name);
    if (comptime @hasField(T, name ++ "_len")) {
        const len = &@field(target, name ++ "_len");
        if (v != .string or v.string.len > field.len) return error.BadFile;
        @memset(field, 0);
        @memcpy(field[0..v.string.len], v.string);
        len.* = @intCast(v.string.len);
        return;
    }
    switch (@typeInfo(F)) {
        .bool => field.* = if (v == .bool) v.bool else return error.BadFile,
        .int, .float => field.* = try number(F, v),
        .@"enum" => field.* = if (v == .string) std.meta.stringToEnum(F, v.string) orelse return error.BadFile else return error.BadFile,
        .array => |a| {
            if (v != .array or v.array.items.len > a.len) return error.BadFile;
            for (v.array.items, 0..) |n, i| field[i] = try number(a.child, n);
        },
        else => {
            if (v != .string) return error.BadFile;
            const text = try gpa.dupe(u8, v.string);
            gpa.free(field.*);
            field.* = text;
        },
    }
}

fn number(comptime T: type, v: Value) Error!T {
    if (@typeInfo(T) == .int) return if (v == .integer) std.math.cast(T, v.integer) orelse error.BadFile else error.BadFile;
    const n: f64 = switch (v) {
        .integer => |n| @floatFromInt(n),
        .float => |n| n,
        .number_string => |s| std.fmt.parseFloat(f64, s) catch return error.BadFile,
        else => return error.BadFile,
    };
    if (!std.math.isFinite(n)) return error.BadFile;
    return @floatCast(std.math.clamp(n, -session.limit, session.limit));
}

/// An item with every required value empty, so that it can be freed when reading stops halfway.
fn blank(comptime T: type) T {
    var item: T = undefined;
    inline for (std.meta.fields(T)) |f| {
        @field(item, f.name) = if (comptime f.defaultValue()) |v| v else switch (@typeInfo(f.type)) {
            .int, .float => 0,
            .@"enum" => .rectangle,
            else => &.{},
        };
    }
    return item;
}

fn isLength(comptime T: type, comptime name: []const u8) bool {
    return std.mem.endsWith(u8, name, "_len") and @hasField(T, name[0 .. name.len - 4]);
}

fn defaultOf(comptime T: type, comptime name: []const u8) ?@FieldType(T, name) {
    for (std.meta.fields(T)) |f| if (std.mem.eql(u8, f.name, name)) return f.defaultValue();
    unreachable;
}
