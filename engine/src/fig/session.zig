//! A FigFool document: pages, layers, frames, and undo.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ OutOfMemory, InvalidParams, UnknownCommand, NothingToUndo, NothingToRedo, BadFile, Unsupported, NoDocument, NoSuchLayer };

pub const Kind = enum { frame, rectangle, ellipse, text, pen, component, instance, sticky, section, group, boolean, slice };

pub const Layer = struct {
    id: u32,
    name: []u8,
    kind: Kind,
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 100,
    h: f32 = 100,
    fill: [4]u8 = .{ 240, 163, 94, 255 },
    fill2: [4]u8 = .{ 240, 163, 94, 255 },
    text: []u8 = &.{},
    hidden: bool = false,
    locked: bool = false,
    parent: u32 = 0,
    auto: enum { none, row, column, wrap, grid } = .none,
    gap: f32 = 8,
    pad: f32 = 8,
    main: u32 = 0,
    size_mode: enum { fixed, hug, fill } = .fixed,
    pin: [8]u8 = .{0} ** 8,
    pin_len: u8 = 0,
    grid_on: bool = false,
    grid_count: u8 = 0,
    order_b: u32 = 0,
    override_fill: bool = false,
    hidden_lib: bool = false,
    slot: u32 = 0,
    prop: [16]u8 = .{0} ** 16,
    prop_len: u8 = 0,
    font_size: u32 = 14,
    shadow: bool = false,
    inner_shadow: bool = false,
    opacity: f32 = 1,
    blend: [12]u8 = .{ 'n', 'o', 'r', 'm', 'a', 'l', 0, 0, 0, 0, 0, 0 },
    blend_len: u8 = 6,
    gradient: bool = false,
    image_fill: bool = false,
    blur: f32 = 0,
    noise: f32 = 0,
    glass: f32 = 0,
    weight: u32 = 400,
    list: [8]u8 = .{0} ** 8,
    list_len: u8 = 0,
    liga: bool = false,
    rtl: bool = false,
    mask: u32 = 0,
    closed: bool = false,
    arrow: bool = false,
    pts: [16]f32 = .{0} ** 16,
    point_count: u8 = 0,
    stroke: f32 = 0,
    scroll: f32 = 0,
    ready: bool = false,
    ready_w: f32 = 0,
    mode: [8]u8 = .{0} ** 8,
    mode_len: u8 = 0,

    pub fn propName(l: *const Layer) []const u8 {
        return l.prop[0..l.prop_len];
    }
    pub fn listName(l: *const Layer) []const u8 {
        return l.list[0..l.list_len];
    }
};

pub const Slice = struct { x: f32, y: f32, w: f32, h: f32 };
pub const Guide = struct { axis: u8, at: f32 };
pub const Note = struct { text: []u8, x: f32, y: f32 };
pub const Link = struct {
    from: u32,
    to: u32,
    trigger: [8]u8 = .{ 'c', 'l', 'i', 'c', 'k', 0, 0, 0 },
    trigger_len: u8 = 5,
    action: [8]u8 = .{ 'n', 'a', 'v', 0, 0, 0, 0, 0 },
    action_len: u8 = 3,
    trans: [8]u8 = .{ 'i', 'n', 's', 't', 'a', 'n', 't', 0 },
    trans_len: u8 = 7,
    when: [12]u8 = .{0} ** 12,
    when_len: u8 = 0,

    pub fn triggerName(l: *const Link) []const u8 {
        return l.trigger[0..l.trigger_len];
    }
    pub fn actionName(l: *const Link) []const u8 {
        return l.action[0..l.action_len];
    }
    pub fn transName(l: *const Link) []const u8 {
        return l.trans[0..l.trans_len];
    }
};

const Snap = struct {
    name: []u8,
    layers: []Layer,
    slices: []Slice,
    guides: []Guide,
    links: []Link,
    notes: []Note,
};

pub const Document = struct {
    gpa: Allocator,
    open: bool = false,
    name: []u8 = &.{},
    layers: std.ArrayList(Layer) = .empty,
    slices: std.ArrayList(Slice) = .empty,
    guides: std.ArrayList(Guide) = .empty,
    links: std.ArrayList(Link) = .empty,
    notes: std.ArrayList(Note) = .empty,
    undo_stack: std.ArrayList(Snap) = .empty,
    redo_stack: std.ArrayList(Snap) = .empty,
    next_id: u32 = 1,
    tool: [16]u8 = .{ 'm', 'o', 'v', 'e', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    tool_len: u8 = 4,
    board: bool = false,
    inspect: bool = false,
    variable: []u8 = &.{},
    var_kind: [8]u8 = .{0} ** 8,
    var_kind_len: u8 = 0,
    var_value: [24]u8 = .{0} ** 24,
    var_value_len: u8 = 0,
    mode: [8]u8 = .{ 'L', 'i', 'g', 'h', 't', 0, 0, 0 },
    mode_len: u8 = 5,
    dark_value: [24]u8 = .{0} ** 24,
    dark_value_len: u8 = 0,
    proto: u32 = 0,
    ready: bool = false,
    vote: u32 = 0,
    css: []u8 = &.{},
    variant_prop: []u8 = &.{},
    library: []u8 = &.{},
    export_text: []u8 = &.{},
    import_skipped: u32 = 0,
    snap: bool = false,
    pixel_grid: bool = false,
    pixel_scale: u8 = 1,
    present: u32 = 0,
    present_stack: [8]u32 = .{0} ** 8,
    present_len: u8 = 0,
    preview: bool = false,
    start_frame: u32 = 0,
    device: [8]u8 = .{0} ** 8,
    device_len: u8 = 0,
    show_links: bool = false,
    measure: f32 = 0,
    changed: bool = false,
    missing_font: [16]u8 = .{0} ** 16,
    missing_font_len: u8 = 0,
    style_name: [16]u8 = .{0} ** 16,
    style_name_len: u8 = 0,
    style_fill: [4]u8 = .{ 0, 0, 0, 255 },
    style_size: u32 = 14,
    style_shadow: bool = false,
    style_grid: u8 = 0,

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

    pub fn varKind(d: *const Document) []const u8 {
        return d.var_kind[0..d.var_kind_len];
    }
    pub fn varValue(d: *const Document) []const u8 {
        return d.var_value[0..d.var_value_len];
    }
    pub fn modeName(d: *const Document) []const u8 {
        return d.mode[0..d.mode_len];
    }
    pub fn deviceName(d: *const Document) []const u8 {
        return d.device[0..d.device_len];
    }
    pub fn missingFont(d: *const Document) []const u8 {
        return d.missing_font[0..d.missing_font_len];
    }
    pub fn assetCount(d: *const Document) usize {
        var n: usize = 0;
        for (d.layers.items) |l| if (l.kind == .component and !l.hidden_lib) {
            n += 1;
        };
        return n;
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
        d.inspect = false;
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
            w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d},\"text\":{f},\"parent\":{d},\"fill\":[{d},{d},{d}]}}", .{
                l.id, std.json.fmt(l.name, .{}), @tagName(l.kind), l.x, l.y, l.w, l.h, std.json.fmt(l.text, .{}), l.parent, l.fill[0], l.fill[1], l.fill[2],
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
                const kind: Kind = if (std.mem.eql(u8, kind_s, "frame")) .frame else if (std.mem.eql(u8, kind_s, "text")) .text else if (std.mem.eql(u8, kind_s, "ellipse")) .ellipse else if (std.mem.eql(u8, kind_s, "component")) .component else if (std.mem.eql(u8, kind_s, "instance")) .instance else if (std.mem.eql(u8, kind_s, "pen")) .pen else .rectangle;
                const lid = try d.add(kind, n, num(item.object.get("x")), num(item.object.get("y")), num(item.object.get("w")), num(item.object.get("h")));
                if (item.object.get("parent")) |p| (try d.layer(lid)).parent = @intFromFloat(num(p));
                if (item.object.get("fill")) |f| {
                    if (f == .array and f.array.items.len >= 3) {
                        const l = try d.layer(lid);
                        l.fill[0] = @intFromFloat(num(f.array.items[0]));
                        l.fill[1] = @intFromFloat(num(f.array.items[1]));
                        l.fill[2] = @intFromFloat(num(f.array.items[2]));
                    }
                }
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
        const notes = try d.gpa.alloc(Note, d.notes.items.len);
        for (d.notes.items, 0..) |n, i| notes[i] = .{ .text = try d.gpa.dupe(u8, n.text), .x = n.x, .y = n.y };
        return .{
            .name = try d.gpa.dupe(u8, d.name),
            .layers = layers,
            .slices = try d.gpa.dupe(Slice, d.slices.items),
            .guides = try d.gpa.dupe(Guide, d.guides.items),
            .links = try d.gpa.dupe(Link, d.links.items),
            .notes = notes,
        };
    }

    fn restore(d: *Document, snap: Snap) void {
        d.clearDoc();
        d.name = snap.name;
        d.layers = .{ .items = snap.layers, .capacity = snap.layers.len };
        d.slices = .{ .items = snap.slices, .capacity = snap.slices.len };
        d.guides = .{ .items = snap.guides, .capacity = snap.guides.len };
        d.links = .{ .items = snap.links, .capacity = snap.links.len };
        d.notes = .{ .items = snap.notes, .capacity = snap.notes.len };
        d.open = true;
    }

    fn clearDoc(d: *Document) void {
        for (d.layers.items) |l| {
            d.gpa.free(l.name);
            d.gpa.free(l.text);
        }
        d.layers.deinit(d.gpa);
        d.layers = .empty;
        d.slices.deinit(d.gpa);
        d.slices = .empty;
        d.guides.deinit(d.gpa);
        d.guides = .empty;
        d.links.deinit(d.gpa);
        d.links = .empty;
        for (d.notes.items) |n| d.gpa.free(n.text);
        d.notes.deinit(d.gpa);
        d.notes = .empty;
        d.gpa.free(d.name);
        d.name = &.{};
        d.gpa.free(d.variable);
        d.variable = &.{};
        d.gpa.free(d.css);
        d.css = &.{};
        d.gpa.free(d.variant_prop);
        d.variant_prop = &.{};
        d.gpa.free(d.library);
        d.library = &.{};
        d.gpa.free(d.export_text);
        d.export_text = &.{};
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

pub fn setName(buf: []u8, len: *u8, name: []const u8) Error!void {
    if (name.len == 0 or name.len > buf.len) return error.InvalidParams;
    @memset(buf, 0);
    @memcpy(buf[0..name.len], name);
    len.* = @intCast(name.len);
}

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
    gpa.free(snap.slices);
    gpa.free(snap.guides);
    gpa.free(snap.links);
    for (snap.notes) |n| gpa.free(n.text);
    gpa.free(snap.notes);
}
