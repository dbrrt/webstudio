//! A FigFool document: pages, layers, frames, and undo.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ OutOfMemory, InvalidParams, UnknownCommand, NothingToUndo, NothingToRedo, BadFile, Unsupported, NoDocument, NoSuchLayer };

pub const Kind = enum { frame, rectangle, ellipse, text, pen, component, instance, sticky };

pub const Layer = struct {
    id: u32,
    name: []u8,
    kind: Kind,
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 100,
    h: f32 = 100,
    fill: [4]u8 = .{ 240, 163, 94, 255 },
    text: []u8 = &.{},
    hidden: bool = false,
    locked: bool = false,
    parent: u32 = 0,
    auto: enum { none, row, column, wrap, grid } = .none,
    gap: f32 = 8,
    pad: f32 = 8,
    main: u32 = 0,
};

const Snap = struct { name: []u8, layers: []Layer };

pub const Document = struct {
    gpa: Allocator,
    open: bool = false,
    name: []u8 = &.{},
    layers: std.ArrayList(Layer) = .empty,
    undo_stack: std.ArrayList(Snap) = .empty,
    redo_stack: std.ArrayList(Snap) = .empty,
    next_id: u32 = 1,
    tool: [16]u8 = .{ 'm', 'o', 'v', 'e', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    tool_len: u8 = 4,
    board: bool = false,
    inspect: bool = false,
    variable: []u8 = &.{},
    proto: u32 = 0,
    ready: bool = false,
    vote: u32 = 0,
    css: []u8 = &.{},

    pub fn init(gpa: Allocator) Document {
        return .{ .gpa = gpa };
    }

    pub fn deinit(d: *Document) void {
        d.clearDoc();
        d.clearHistory();
        d.* = undefined;
    }

    pub fn hint(_: *const Document) []const u8 {
        return "Draw a frame to start a screen.";
    }

    fn id(d: *Document) u32 {
        const n = d.next_id;
        d.next_id += 1;
        return n;
    }

    pub fn layer(d: *Document, lid: u32) Error!*Layer {
        for (d.layers.items) |*l| if (l.id == lid) return l;
        return error.NoSuchLayer;
    }

    pub fn reset(d: *Document, name: []const u8, board: bool) Error!void {
        d.clearDoc();
        d.clearHistory();
        d.name = try d.gpa.dupe(u8, name);
        d.open = true;
        d.board = board;
        d.next_id = 1;
    }

    pub fn add(d: *Document, kind: Kind, name: []const u8, x: f32, y: f32, w: f32, h: f32) Error!u32 {
        const lid = d.id();
        try d.layers.append(d.gpa, .{
            .id = lid,
            .name = try d.gpa.dupe(u8, name),
            .kind = kind,
            .x = x,
            .y = y,
            .w = w,
            .h = h,
            .text = try d.gpa.dupe(u8, if (kind == .text) name else ""),
        });
        return lid;
    }

    pub fn remember(d: *Document) Error!void {
        try d.undo_stack.append(d.gpa, try d.snapshot());
        for (d.redo_stack.items) |snap| freeSnap(d.gpa, snap);
        d.redo_stack.clearRetainingCapacity();
    }

    pub fn undo(d: *Document) Error!void {
        if (d.undo_stack.items.len == 0) return error.NothingToUndo;
        try d.redo_stack.append(d.gpa, try d.snapshot());
        d.restore(d.undo_stack.pop().?);
    }

    pub fn redo(d: *Document) Error!void {
        if (d.redo_stack.items.len == 0) return error.NothingToRedo;
        try d.undo_stack.append(d.gpa, try d.snapshot());
        d.restore(d.redo_stack.pop().?);
    }

    pub fn save(d: *Document, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 512);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("FIGFOOL1\n{{\"name\":{f},\"board\":{},\"layers\":[", .{ std.json.fmt(d.name, .{}), d.board }) catch return error.OutOfMemory;
        for (d.layers.items, 0..) |l, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d},\"text\":{f}}}", .{
                l.id, std.json.fmt(l.name, .{}), @tagName(l.kind), l.x, l.y, l.w, l.h, std.json.fmt(l.text, .{}),
            }) catch return error.OutOfMemory;
        }
        w.writeAll("]}") catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    pub fn openBytes(d: *Document, bytes: []const u8) Error!void {
        if (!std.mem.startsWith(u8, bytes, "FIGFOOL1\n")) return error.BadFile;
        var arena_state = std.heap.ArenaAllocator.init(d.gpa);
        defer arena_state.deinit();
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, arena_state.allocator(), bytes["FIGFOOL1\n".len..], .{}) catch return error.BadFile;
        if (parsed != .object) return error.BadFile;
        const name = parsed.object.get("name") orelse return error.BadFile;
        if (name != .string) return error.BadFile;
        const board = if (parsed.object.get("board")) |b| b == .bool and b.bool else false;
        try d.reset(name.string, board);
        if (parsed.object.get("layers")) |layers| if (layers == .array) {
            for (layers.array.items) |item| {
                if (item != .object) continue;
                const n = if (item.object.get("name")) |v| (if (v == .string) v.string else "Layer") else "Layer";
                const kind_s = if (item.object.get("kind")) |v| (if (v == .string) v.string else "rectangle") else "rectangle";
                const kind: Kind = if (std.mem.eql(u8, kind_s, "frame")) .frame else if (std.mem.eql(u8, kind_s, "text")) .text else if (std.mem.eql(u8, kind_s, "ellipse")) .ellipse else .rectangle;
                _ = try d.add(kind, n, num(item.object.get("x")), num(item.object.get("y")), num(item.object.get("w")), num(item.object.get("h")));
            }
        };
    }

    pub fn inspectDoc(d: *Document, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 512);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("{{\"open\":{},\"name\":{f},\"hint\":{f},\"tool\":{f},\"board\":{},\"inspect\":{},\"undo\":{},\"redo\":{},\"layers\":[", .{
            d.open, std.json.fmt(d.name, .{}), std.json.fmt(d.hint(), .{}), std.json.fmt(d.tool[0..d.tool_len], .{}), d.board, d.inspect, d.undo_stack.items.len > 0, d.redo_stack.items.len > 0,
        }) catch return error.OutOfMemory;
        for (d.layers.items, 0..) |l, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d},\"text\":{f},\"hidden\":{},\"auto\":\"{s}\",\"parent\":{d},\"fill\":[{d},{d},{d}]}}", .{
                l.id, std.json.fmt(l.name, .{}), @tagName(l.kind), l.x, l.y, l.w, l.h, std.json.fmt(l.text, .{}), l.hidden, @tagName(l.auto), l.parent, l.fill[0], l.fill[1], l.fill[2],
            }) catch return error.OutOfMemory;
        }
        w.writeAll("]}") catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    fn snapshot(d: *Document) Error!Snap {
        const layers = try d.gpa.alloc(Layer, d.layers.items.len);
        for (d.layers.items, 0..) |l, i| {
            layers[i] = l;
            layers[i].name = try d.gpa.dupe(u8, l.name);
            layers[i].text = try d.gpa.dupe(u8, l.text);
        }
        return .{ .name = try d.gpa.dupe(u8, d.name), .layers = layers };
    }

    fn restore(d: *Document, snap: Snap) void {
        d.clearDoc();
        d.name = snap.name;
        d.layers = .{ .items = snap.layers, .capacity = snap.layers.len };
        d.open = true;
    }

    fn clearDoc(d: *Document) void {
        for (d.layers.items) |l| {
            d.gpa.free(l.name);
            d.gpa.free(l.text);
        }
        d.layers.deinit(d.gpa);
        d.layers = .empty;
        d.gpa.free(d.name);
        d.name = &.{};
        d.gpa.free(d.variable);
        d.variable = &.{};
        d.gpa.free(d.css);
        d.css = &.{};
        d.open = false;
    }

    fn clearHistory(d: *Document) void {
        for (d.undo_stack.items) |snap| freeSnap(d.gpa, snap);
        for (d.redo_stack.items) |snap| freeSnap(d.gpa, snap);
        d.undo_stack.deinit(d.gpa);
        d.redo_stack.deinit(d.gpa);
        d.undo_stack = .empty;
        d.redo_stack = .empty;
    }
};

fn num(v: ?std.json.Value) f32 {
    const value = v orelse return 0;
    return switch (value) {
        .float => |n| @floatCast(n),
        .integer => |n| @floatFromInt(n),
        else => 0,
    };
}

fn freeSnap(gpa: Allocator, snap: Snap) void {
    gpa.free(snap.name);
    for (snap.layers) |l| {
        gpa.free(l.name);
        gpa.free(l.text);
    }
    gpa.free(snap.layers);
}
