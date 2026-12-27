//! A TextureFool project: a mesh, texture sets, layers, and undo.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ OutOfMemory, InvalidParams, UnknownCommand, NothingToUndo, NothingToRedo, BadFile, Unsupported, NoProject, NoSuchLayer };

pub const Layer = struct {
    id: u32,
    name: []u8,
    kind: enum { paint, fill, folder },
    opacity: f32 = 1,
    fill: [4]u8 = .{ 180, 180, 180, 255 },
};

const Snap = struct { name: []u8, layers: []Layer, pixels: []u8 };

pub const Project = struct {
    gpa: Allocator,
    open: bool = false,
    name: []u8 = &.{},
    mesh: []u8 = &.{},
    width: u32 = 256,
    height: u32 = 256,
    layers: std.ArrayList(Layer) = .empty,
    pixels: []u8 = &.{},
    undo_stack: std.ArrayList(Snap) = .empty,
    redo_stack: std.ArrayList(Snap) = .empty,
    next_id: u32 = 1,
    tool: [16]u8 = .{ 'p', 'a', 'i', 'n', 't', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    tool_len: u8 = 5,
    baked: bool = false,
    masked: bool = false,
    view: [8]u8 = .{ 's', 'p', 'l', 'i', 't', 0, 0, 0 },
    view_len: u8 = 5,
    samples: u32 = 0,

    pub fn init(gpa: Allocator) Project {
        return .{ .gpa = gpa };
    }

    pub fn deinit(p: *Project) void {
        p.clearDoc();
        p.clearHistory();
        p.* = undefined;
    }

    pub fn reset(p: *Project, name: []const u8, mesh: []const u8) Error!void {
        p.clearDoc();
        p.clearHistory();
        p.name = try p.gpa.dupe(u8, name);
        p.mesh = try p.gpa.dupe(u8, mesh);
        p.pixels = try p.gpa.alloc(u8, p.width * p.height * 4);
        @memset(p.pixels, 0);
        p.open = true;
        p.next_id = 1;
        try p.layers.append(p.gpa, .{ .id = p.next_id, .name = try p.gpa.dupe(u8, "Paint"), .kind = .paint });
        p.next_id += 1;
    }

    pub fn paint(p: *Project, x: u32, y: u32, r: u8, g: u8, b: u8) Error!void {
        if (x >= p.width or y >= p.height) return error.InvalidParams;
        const i = (y * p.width + x) * 4;
        p.pixels[i] = r;
        p.pixels[i + 1] = g;
        p.pixels[i + 2] = b;
        p.pixels[i + 3] = 255;
    }

    pub fn stamp(p: *Project, x: i32, y: i32, radius: u32, r: u8, g: u8, b: u8, erase: bool) void {
        const rad: i32 = @intCast(@max(1, radius));
        var dy: i32 = -rad;
        while (dy <= rad) : (dy += 1) {
            var dx: i32 = -rad;
            while (dx <= rad) : (dx += 1) {
                if (dx * dx + dy * dy > rad * rad) continue;
                const px = x + dx;
                const py = y + dy;
                if (px < 0 or py < 0 or px >= p.width or py >= p.height) continue;
                const i = (@as(usize, @intCast(py)) * p.width + @as(usize, @intCast(px))) * 4;
                if (erase) {
                    p.pixels[i] = 0;
                    p.pixels[i + 1] = 0;
                    p.pixels[i + 2] = 0;
                    p.pixels[i + 3] = 0;
                } else {
                    p.pixels[i] = r;
                    p.pixels[i + 1] = g;
                    p.pixels[i + 2] = b;
                    p.pixels[i + 3] = 255;
                }
            }
        }
    }

    pub fn flood(p: *Project, x: u32, y: u32, r: u8, g: u8, b: u8) Error!void {
        if (x >= p.width or y >= p.height) return error.InvalidParams;
        const start = (y * p.width + x) * 4;
        const sr = p.pixels[start];
        const sg = p.pixels[start + 1];
        const sb = p.pixels[start + 2];
        const sa = p.pixels[start + 3];
        if (sr == r and sg == g and sb == b and sa == 255) return;
        var stack: std.ArrayList([2]u32) = .empty;
        defer stack.deinit(p.gpa);
        try stack.append(p.gpa, .{ x, y });
        while (stack.pop()) |pt| {
            if (pt[0] >= p.width or pt[1] >= p.height) continue;
            const i = (pt[1] * p.width + pt[0]) * 4;
            if (p.pixels[i] != sr or p.pixels[i + 1] != sg or p.pixels[i + 2] != sb or p.pixels[i + 3] != sa) continue;
            p.pixels[i] = r;
            p.pixels[i + 1] = g;
            p.pixels[i + 2] = b;
            p.pixels[i + 3] = 255;
            if (pt[0] > 0) try stack.append(p.gpa, .{ pt[0] - 1, pt[1] });
            if (pt[1] > 0) try stack.append(p.gpa, .{ pt[0], pt[1] - 1 });
            try stack.append(p.gpa, .{ pt[0] + 1, pt[1] });
            try stack.append(p.gpa, .{ pt[0], pt[1] + 1 });
        }
    }

    pub fn remember(p: *Project) Error!void {
        try p.undo_stack.append(p.gpa, try p.snapshot());
        for (p.redo_stack.items) |snap| freeSnap(p.gpa, snap);
        p.redo_stack.clearRetainingCapacity();
    }

    pub fn undo(p: *Project) Error!void {
        if (p.undo_stack.items.len == 0) return error.NothingToUndo;
        try p.redo_stack.append(p.gpa, try p.snapshot());
        p.restore(p.undo_stack.pop().?);
    }

    pub fn redo(p: *Project) Error!void {
        if (p.redo_stack.items.len == 0) return error.NothingToRedo;
        try p.undo_stack.append(p.gpa, try p.snapshot());
        p.restore(p.redo_stack.pop().?);
    }

    pub fn save(p: *Project, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 256);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("TEXTUREFOOL1\n{{\"name\":{f},\"mesh\":{f},\"width\":{d},\"height\":{d},\"painted\":{d}}}", .{
            std.json.fmt(p.name, .{}), std.json.fmt(p.mesh, .{}), p.width, p.height, countPaint(p.pixels),
        }) catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    pub fn openBytes(p: *Project, bytes: []const u8) Error!void {
        if (!std.mem.startsWith(u8, bytes, "TEXTUREFOOL1\n")) return error.BadFile;
        var arena_state = std.heap.ArenaAllocator.init(p.gpa);
        defer arena_state.deinit();
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, arena_state.allocator(), bytes["TEXTUREFOOL1\n".len..], .{}) catch return error.BadFile;
        if (parsed != .object) return error.BadFile;
        const name = parsed.object.get("name") orelse return error.BadFile;
        const mesh = parsed.object.get("mesh") orelse return error.BadFile;
        if (name != .string or mesh != .string) return error.BadFile;
        try p.reset(name.string, mesh.string);
    }

    pub fn inspect(p: *Project, gpa: Allocator) Error![]u8 {
        var out: std.Io.Writer.Allocating = try .initCapacity(gpa, 256);
        errdefer out.deinit();
        const w = &out.writer;
        w.print("{{\"open\":{},\"name\":{f},\"mesh\":{f},\"width\":{d},\"height\":{d},\"tool\":{f},\"baked\":{},\"undo\":{},\"redo\":{},\"layers\":[", .{
            p.open, std.json.fmt(p.name, .{}), std.json.fmt(p.mesh, .{}), p.width, p.height, std.json.fmt(p.tool[0..p.tool_len], .{}), p.baked, p.undo_stack.items.len > 0, p.redo_stack.items.len > 0,
        }) catch return error.OutOfMemory;
        for (p.layers.items, 0..) |l, i| {
            if (i != 0) w.writeAll(",") catch return error.OutOfMemory;
            w.print("{{\"id\":{d},\"name\":{f},\"kind\":\"{s}\",\"opacity\":{d}}}", .{ l.id, std.json.fmt(l.name, .{}), @tagName(l.kind), l.opacity }) catch return error.OutOfMemory;
        }
        w.writeAll("]}") catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    fn snapshot(p: *Project) Error!Snap {
        const layers = try p.gpa.alloc(Layer, p.layers.items.len);
        for (p.layers.items, 0..) |l, i| {
            layers[i] = l;
            layers[i].name = try p.gpa.dupe(u8, l.name);
        }
        return .{ .name = try p.gpa.dupe(u8, p.name), .layers = layers, .pixels = try p.gpa.dupe(u8, p.pixels) };
    }

    fn restore(p: *Project, snap: Snap) void {
        const mesh = p.gpa.dupe(u8, p.mesh) catch @constCast(&[_]u8{});
        p.clearDoc();
        p.mesh = mesh;
        p.name = snap.name;
        p.layers = .{ .items = snap.layers, .capacity = snap.layers.len };
        p.pixels = snap.pixels;
        p.open = true;
    }

    fn clearDoc(p: *Project) void {
        for (p.layers.items) |l| p.gpa.free(l.name);
        p.layers.deinit(p.gpa);
        p.layers = .empty;
        p.gpa.free(p.name);
        p.gpa.free(p.mesh);
        p.gpa.free(p.pixels);
        p.name = &.{};
        p.mesh = &.{};
        p.pixels = &.{};
        p.open = false;
    }

    fn clearHistory(p: *Project) void {
        for (p.undo_stack.items) |snap| freeSnap(p.gpa, snap);
        for (p.redo_stack.items) |snap| freeSnap(p.gpa, snap);
        p.undo_stack.deinit(p.gpa);
        p.redo_stack.deinit(p.gpa);
        p.undo_stack = .empty;
        p.redo_stack = .empty;
    }
};

fn countPaint(pixels: []const u8) u32 {
    var n: u32 = 0;
    var i: usize = 3;
    while (i < pixels.len) : (i += 4) if (pixels[i] != 0) {
        n += 1;
    };
    return n;
}

fn freeSnap(gpa: Allocator, snap: Snap) void {
    gpa.free(snap.name);
    for (snap.layers) |l| gpa.free(l.name);
    gpa.free(snap.layers);
    gpa.free(snap.pixels);
}
