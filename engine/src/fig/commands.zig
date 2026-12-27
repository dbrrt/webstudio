const std = @import("std");
const Document = @import("session.zig").Document;
const Error = @import("session.zig").Error;
const Kind = @import("session.zig").Kind;

const Request = struct { name: []const u8, params: std.json.Value = .null };

pub fn run(d: *Document, json: []const u8) Error!void {
    var arena_state = std.heap.ArenaAllocator.init(d.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const req = std.json.parseFromSliceLeaky(Request, arena, json, .{ .ignore_unknown_fields = true }) catch return error.InvalidParams;
    if (std.mem.eql(u8, req.name, "document.new")) {
        const p = try parse(struct { name: []const u8 = "Untitled", board: bool = false }, arena, req.params);
        try d.reset(p.name, p.board);
        return;
    }
    if (std.mem.eql(u8, req.name, "edit.undo")) return d.undo();
    if (std.mem.eql(u8, req.name, "edit.redo")) return d.redo();
    if (std.mem.eql(u8, req.name, "tool.set")) {
        const p = try parse(struct { name: []const u8 }, arena, req.params);
        if (p.name.len == 0 or p.name.len > d.tool.len) return error.InvalidParams;
        @memcpy(d.tool[0..p.name.len], p.name);
        d.tool_len = @intCast(p.name.len);
        return;
    }
    if (std.mem.eql(u8, req.name, "refuse.native")) return error.Unsupported;
    if (!d.open) return error.NoDocument;
    try d.remember();
    errdefer d.undo() catch {};
    if (std.mem.startsWith(u8, req.name, "layer.add.")) {
        const p = try parse(struct { x: f32 = 40, y: f32 = 40, w: f32 = 160, h: f32 = 100, name: []const u8 = "Layer", parent: u32 = 0 }, arena, req.params);
        const kind: Kind = if (std.mem.eql(u8, req.name, "layer.add.frame")) .frame else if (std.mem.eql(u8, req.name, "layer.add.ellipse")) .ellipse else if (std.mem.eql(u8, req.name, "layer.add.text")) .text else if (std.mem.eql(u8, req.name, "layer.add.sticky")) .sticky else .rectangle;
        const id = try d.add(kind, p.name, p.x, p.y, @max(1, p.w), @max(1, p.h));
        if (p.parent != 0) (try d.layer(id)).parent = p.parent;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.move")) {
        const p = try parse(struct { id: u32, x: f32, y: f32 }, arena, req.params);
        const l = try d.layer(p.id);
        l.x = p.x;
        l.y = p.y;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.resize")) {
        const p = try parse(struct { id: u32, x: ?f32 = null, y: ?f32 = null, w: f32, h: f32 }, arena, req.params);
        const l = try d.layer(p.id);
        if (p.x) |x| l.x = x;
        if (p.y) |y| l.y = y;
        l.w = @max(1, p.w);
        l.h = @max(1, p.h);
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.remove")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        for (d.layers.items, 0..) |l, i| if (l.id == p.id) {
            d.gpa.free(l.name);
            d.gpa.free(l.text);
            _ = d.layers.orderedRemove(i);
            return;
        };
        return error.NoSuchLayer;
    }
    if (std.mem.eql(u8, req.name, "layer.fill")) {
        const p = try parse(struct { id: u32, r: u8, g: u8, b: u8 }, arena, req.params);
        (try d.layer(p.id)).fill = .{ p.r, p.g, p.b, 255 };
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.text")) {
        const p = try parse(struct { id: u32, text: []const u8 }, arena, req.params);
        const l = try d.layer(p.id);
        d.gpa.free(l.text);
        l.text = try d.gpa.dupe(u8, p.text);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.auto")) {
        const p = try parse(struct { id: u32, dir: []const u8 = "row" }, arena, req.params);
        const l = try d.layer(p.id);
        l.auto = if (std.mem.eql(u8, p.dir, "column")) .column else if (std.mem.eql(u8, p.dir, "wrap")) .wrap else if (std.mem.eql(u8, p.dir, "grid")) .grid else .row;
        layout(d, l.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "component.create")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        (try d.layer(p.id)).kind = .component;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.instance")) {
        const p = try parse(struct { id: u32, x: f32 = 80, y: f32 = 80 }, arena, req.params);
        const main = try d.layer(p.id);
        const nid = try d.add(.instance, main.name, p.x, p.y, main.w, main.h);
        (try d.layer(nid)).main = p.id;
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.set")) {
        const p = try parse(struct { on: bool }, arena, req.params);
        d.inspect = p.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.section") or std.mem.eql(u8, req.name, "layer.slice") or std.mem.eql(u8, req.name, "layer.group")) {
        _ = try d.add(.frame, "Group", 10, 10, 200, 120);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.wrap") or std.mem.eql(u8, req.name, "layout.grid") or std.mem.eql(u8, req.name, "layout.column")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        l.auto = if (std.mem.eql(u8, req.name, "layout.grid")) .grid else if (std.mem.eql(u8, req.name, "layout.wrap")) .wrap else .column;
        layout(d, l.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.align") or std.mem.eql(u8, req.name, "layout.round") or std.mem.eql(u8, req.name, "layout.nudge")) {
        const p = try parse(struct { id: u32, dx: f32 = 0 }, arena, req.params);
        const l = try d.layer(p.id);
        l.x = @round(l.x + p.dx);
        l.y = @round(l.y);
        return;
    }
    if (std.mem.eql(u8, req.name, "component.sync")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const main = try d.layer(p.id);
        for (d.layers.items) |*l| if (l.kind == .instance and l.main == p.id) {
            l.w = main.w;
            l.h = main.h;
            l.fill = main.fill;
        };
        return;
    }
    if (std.mem.eql(u8, req.name, "boolean.union") or std.mem.eql(u8, req.name, "boolean.subtract") or std.mem.eql(u8, req.name, "vector.pen") or std.mem.eql(u8, req.name, "vector.offset")) {
        _ = try d.add(.pen, "Path", 30, 30, 80, 80);
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.gradient") or std.mem.eql(u8, req.name, "paint.shadow") or std.mem.eql(u8, req.name, "paint.blur") or std.mem.eql(u8, req.name, "text.mixed")) {
        const p = try parse(struct { id: u32, r: u8 = 20, g: u8 = 40, b: u8 = 80 }, arena, req.params);
        (try d.layer(p.id)).fill = .{ p.r, p.g, p.b, 255 };
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.set")) {
        const p = try parse(struct { name: []const u8 = "accent", value: []const u8 = "#f0a35e" }, arena, req.params);
        d.gpa.free(d.variable);
        d.variable = try std.fmt.allocPrint(d.gpa, "{s}={s}", .{ p.name, p.value });
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.bind")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        _ = try d.layer(p.id);
        if (d.variable.len == 0) return error.InvalidParams;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.link")) {
        const p = try parse(struct { from: u32, to: u32 }, arena, req.params);
        _ = try d.layer(p.from);
        _ = try d.layer(p.to);
        d.proto = p.to;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.present")) {
        if (d.proto == 0) return error.InvalidParams;
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.css")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        d.gpa.free(d.css);
        d.css = try std.fmt.allocPrint(d.gpa, "width:{d}px;height:{d}px;", .{ l.w, l.h });
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.ready")) {
        d.ready = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "comment.add") or std.mem.eql(u8, req.name, "version.save") or std.mem.eql(u8, req.name, "branch.create")) return;
    if (std.mem.eql(u8, req.name, "board.sticky")) {
        _ = try d.add(.sticky, "Note", 20, 20, 120, 80);
        return;
    }
    if (std.mem.eql(u8, req.name, "board.vote")) {
        d.vote += 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "board.connect") or std.mem.eql(u8, req.name, "export.svg") or std.mem.eql(u8, req.name, "export.png")) {
        if (d.layers.items.len == 0) return error.InvalidParams;
        return;
    }
    return error.UnknownCommand;
}

fn layout(d: *Document, parent: u32) void {
    const frame = d.layer(parent) catch return;
    var x = frame.x + frame.pad;
    var y = frame.y + frame.pad;
    for (d.layers.items) |*l| {
        if (l.parent != parent and l.id != parent) continue;
        if (l.id == parent) continue;
        l.x = x;
        l.y = y;
        if (frame.auto == .column) y += l.h + frame.gap else x += l.w + frame.gap;
    }
}

fn parse(comptime T: type, arena: std.mem.Allocator, value: std.json.Value) Error!T {
    if (value == .null) return std.json.parseFromValueLeaky(T, arena, .{ .object = .{} }, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
    return std.json.parseFromValueLeaky(T, arena, value, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
}
