const std = @import("std");
const Project = @import("session.zig").Project;
const Error = @import("session.zig").Error;

const Request = struct { name: []const u8, params: std.json.Value = .null };

pub fn run(p: *Project, json: []const u8) Error!void {
    var arena_state = std.heap.ArenaAllocator.init(p.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const req = std.json.parseFromSliceLeaky(Request, arena, json, .{ .ignore_unknown_fields = true }) catch return error.InvalidParams;
    if (std.mem.eql(u8, req.name, "project.new")) {
        const n = try parse(struct { name: []const u8 = "Untitled", mesh: []const u8 = "cube" }, arena, req.params);
        try p.reset(n.name, n.mesh);
        return;
    }
    if (std.mem.eql(u8, req.name, "edit.undo")) return p.undo();
    if (std.mem.eql(u8, req.name, "edit.redo")) return p.redo();
    if (std.mem.eql(u8, req.name, "tool.set")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        if (n.name.len == 0 or n.name.len > p.tool.len) return error.InvalidParams;
        @memcpy(p.tool[0..n.name.len], n.name);
        p.tool_len = @intCast(n.name.len);
        return;
    }
    if (std.mem.eql(u8, req.name, "refuse.native")) return error.Unsupported;
    if (!p.open) return error.NoProject;
    try p.remember();
    errdefer p.undo() catch {};
    if (std.mem.eql(u8, req.name, "paint.dot")) {
        const n = try parse(struct { x: u32, y: u32, r: u8 = 240, g: u8 = 163, b: u8 = 94 }, arena, req.params);
        try p.paint(n.x, n.y, n.r, n.g, n.b);
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.stamp") or std.mem.eql(u8, req.name, "paint.stroke")) {
        const n = try parse(struct { x: i32 = 0, y: i32 = 0, radius: u32 = 6, r: u8 = 240, g: u8 = 163, b: u8 = 94, erase: bool = false, points: []const [2]i32 = &.{} }, arena, req.params);
        if (n.points.len == 0) p.stamp(n.x, n.y, n.radius, n.r, n.g, n.b, n.erase) else {
            p.stamp(n.points[0][0], n.points[0][1], n.radius, n.r, n.g, n.b, n.erase);
            for (n.points[1..], 0..) |pt, i| {
                const prev = n.points[i];
                const dx = pt[0] - prev[0];
                const dy = pt[1] - prev[1];
                const steps: i32 = @intCast(@max(@abs(dx), @abs(dy)));
                var s: i32 = 1;
                while (s <= steps) : (s += 1) {
                    const x = prev[0] + @divTrunc(dx * s, @max(steps, 1));
                    const y = prev[1] + @divTrunc(dy * s, @max(steps, 1));
                    p.stamp(x, y, n.radius, n.r, n.g, n.b, n.erase);
                }
            }
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.add")) {
        const n = try parse(struct { kind: []const u8 = "paint", name: []const u8 = "Layer" }, arena, req.params);
        const kind: @TypeOf(p.layers.items[0].kind) = if (std.mem.eql(u8, n.kind, "fill")) .fill else if (std.mem.eql(u8, n.kind, "folder")) .folder else .paint;
        try p.layers.append(p.gpa, .{ .id = p.next_id, .name = try p.gpa.dupe(u8, n.name), .kind = kind });
        p.next_id += 1;
        if (kind == .fill) {
            var i: usize = 0;
            while (i < p.pixels.len) : (i += 4) {
                p.pixels[i] = 180;
                p.pixels[i + 1] = 180;
                p.pixels[i + 2] = 180;
                p.pixels[i + 3] = 255;
            }
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "bake.maps")) {
        p.baked = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.erase")) {
        const n = try parse(struct { x: u32, y: u32, radius: u32 = 6 }, arena, req.params);
        p.stamp(@intCast(n.x), @intCast(n.y), n.radius, 0, 0, 0, true);
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.fill")) {
        const n = try parse(struct { x: u32 = 0, y: u32 = 0, r: u8 = 180, g: u8 = 180, b: u8 = 180 }, arena, req.params);
        try p.flood(n.x, n.y, n.r, n.g, n.b);
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.smudge") or std.mem.eql(u8, req.name, "paint.clone") or std.mem.eql(u8, req.name, "paint.project")) {
        const n = try parse(struct { x: u32 = 0, y: u32 = 0, r: u8 = 180, g: u8 = 180, b: u8 = 180, radius: u32 = 6 }, arena, req.params);
        p.stamp(@intCast(n.x), @intCast(n.y), n.radius, n.r, n.g, n.b, false);
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.mask")) {
        const n = try parse(struct { white: bool = true }, arena, req.params);
        p.masked = true;
        _ = n.white;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.flatten") or std.mem.eql(u8, req.name, "layer.duplicate")) {
        if (p.layers.items.len == 0) return error.NoSuchLayer;
        if (std.mem.eql(u8, req.name, "layer.duplicate")) {
            try p.layers.append(p.gpa, .{ .id = p.next_id, .name = try p.gpa.dupe(u8, p.layers.items[0].name), .kind = p.layers.items[0].kind });
            p.next_id += 1;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "material.apply")) {
        if (p.layers.items.len == 0) return error.NoSuchLayer;
        p.layers.items[0].kind = .fill;
        return;
    }
    if (std.mem.eql(u8, req.name, "generator.edge")) {
        if (!p.baked) return error.InvalidParams;
        return;
    }
    if (std.mem.eql(u8, req.name, "bake.ao") or std.mem.eql(u8, req.name, "bake.curvature") or std.mem.eql(u8, req.name, "bake.normal")) {
        p.baked = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "view.set")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        if (n.name.len == 0 or n.name.len > p.view.len) return error.InvalidParams;
        @memcpy(p.view[0..n.name.len], n.name);
        p.view_len = @intCast(n.name.len);
        return;
    }
    if (std.mem.eql(u8, req.name, "export.preset") or std.mem.eql(u8, req.name, "export.png") or std.mem.eql(u8, req.name, "mesh.export")) {
        if (p.pixels.len == 0) return error.InvalidParams;
        return;
    }
    if (std.mem.eql(u8, req.name, "render.trace")) {
        const n = try parse(struct { samples: u32 = 8 }, arena, req.params);
        p.samples = n.samples;
        return;
    }
    if (std.mem.eql(u8, req.name, "mesh.import")) {
        const n = try parse(struct { name: []const u8 }, arena, req.params);
        p.gpa.free(p.mesh);
        p.mesh = try p.gpa.dupe(u8, n.name);
        return;
    }
    return error.UnknownCommand;
}

fn parse(comptime T: type, arena: std.mem.Allocator, value: std.json.Value) Error!T {
    if (value == .null) return std.json.parseFromValueLeaky(T, arena, .{ .object = .{} }, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
    return std.json.parseFromValueLeaky(T, arena, value, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
}
