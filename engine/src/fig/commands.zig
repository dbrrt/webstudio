const std = @import("std");
const session = @import("session.zig");
const Document = session.Document;
const Error = session.Error;
const Kind = session.Kind;
const Layer = session.Layer;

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
        try session.setName(&d.tool, &d.tool_len, p.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "refuse.native")) return error.Unsupported;
    if (!d.open) return error.NoDocument;
    if (d.inspect and !std.mem.startsWith(u8, req.name, "inspect.") and !std.mem.eql(u8, req.name, "edit.undo")) return error.InvalidParams;
    try d.undo_stack.ensureUnusedCapacity(d.gpa, 1);
    const before = try d.clone();
    edit(d, arena, req) catch |e| {
        d.restore(before);
        return e;
    };
    d.commit(before);
}

fn edit(d: *Document, arena: std.mem.Allocator, req: Request) Error!void {
    try apply(d, arena, req);
    if (!d.isSound()) return error.InvalidParams;
}

fn apply(d: *Document, arena: std.mem.Allocator, req: Request) Error!void {
    if (std.mem.startsWith(u8, req.name, "layer.add.")) {
        const p = try parse(struct { x: f32 = 40, y: f32 = 40, w: f32 = 160, h: f32 = 100, name: []const u8 = "Layer", parent: u32 = 0 }, arena, req.params);
        const kind: Kind = if (std.mem.eql(u8, req.name, "layer.add.frame")) .frame else if (std.mem.eql(u8, req.name, "layer.add.ellipse")) .ellipse else if (std.mem.eql(u8, req.name, "layer.add.text")) .text else if (std.mem.eql(u8, req.name, "layer.add.sticky")) .sticky else .rectangle;
        const id = try d.add(kind, p.name, p.x, p.y, @max(1, p.w), @max(1, p.h));
        if (p.parent != 0) (try d.layer(id)).parent = p.parent;
        if (d.snap) snapLayer(try d.layer(id));
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.move")) {
        const p = try parse(struct { id: u32, x: f32, y: f32 }, arena, req.params);
        const l = try d.layer(p.id);
        l.x = p.x;
        l.y = p.y;
        if (d.snap) snapLayer(l);
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.resize")) {
        const p = try parse(struct { id: u32, x: ?f32 = null, y: ?f32 = null, w: f32, h: f32 }, arena, req.params);
        const l = try d.layer(p.id);
        const old_w = l.w;
        if (p.x) |x| l.x = x;
        if (p.y) |y| l.y = y;
        l.w = @max(1, p.w);
        l.h = @max(1, p.h);
        if (l.kind == .frame) applyPins(d, l.id, old_w, l.w);
        if (l.ready) d.changed = l.w != l.ready_w;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.remove")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        _ = try d.layer(p.id);
        try remove(d, arena, p.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.fill")) {
        const p = try parse(struct { id: u32, r: u8, g: u8, b: u8 }, arena, req.params);
        const l = try d.layer(p.id);
        l.fill = .{ p.r, p.g, p.b, 255 };
        if (l.kind == .instance) l.override_fill = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.text")) {
        const p = try parse(struct { id: u32, text: []const u8 }, arena, req.params);
        const l = try d.layer(p.id);
        d.gpa.free(l.text);
        l.text = try d.gpa.dupe(u8, p.text);
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.parent")) {
        const p = try parse(struct { id: u32, parent: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        if (p.parent != 0) {
            _ = try d.layer(p.parent);
            if (d.isInside(p.parent, p.id)) return error.InvalidParams;
        }
        l.parent = p.parent;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.section")) {
        const p = try parse(struct { name: []const u8 = "Section" }, arena, req.params);
        _ = try d.add(.section, p.name, 0, 0, 240, 160);
        return;
    }
    if (std.mem.eql(u8, req.name, "slice.add")) {
        const p = try parse(struct { x: f32 = 0, y: f32 = 0, w: f32 = 10, h: f32 = 10 }, arena, req.params);
        try d.slices.append(d.gpa, .{ .x = p.x, .y = p.y, .w = p.w, .h = p.h });
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.auto")) {
        const p = try parse(struct { id: u32, dir: []const u8 = "row", gap: ?f32 = null, pad: ?f32 = null }, arena, req.params);
        const l = try d.layer(p.id);
        l.auto = if (std.mem.eql(u8, p.dir, "column")) .column else if (std.mem.eql(u8, p.dir, "wrap")) .wrap else if (std.mem.eql(u8, p.dir, "grid")) .grid else .row;
        if (p.gap) |g| l.gap = g;
        if (p.pad) |v| l.pad = v;
        layout(d, l.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.wrap") or std.mem.eql(u8, req.name, "layout.grid") or std.mem.eql(u8, req.name, "layout.column")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        l.auto = if (std.mem.eql(u8, req.name, "layout.grid")) .grid else if (std.mem.eql(u8, req.name, "layout.wrap")) .wrap else .column;
        layout(d, l.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.size")) {
        const p = try parse(struct { id: u32, mode: []const u8 }, arena, req.params);
        (try d.layer(p.id)).size_mode = if (std.mem.eql(u8, p.mode, "fill")) .fill else if (std.mem.eql(u8, p.mode, "hug")) .hug else .fixed;
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.suggest")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const frame = try d.layer(p.id);
        var min_y: f32 = 1e9;
        var max_y: f32 = -1e9;
        for (d.layers.items) |l| if (l.parent == p.id) {
            min_y = @min(min_y, l.y);
            max_y = @max(max_y, l.y);
        };
        frame.auto = if (max_y - min_y > 8) .column else .row;
        layout(d, p.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.handle")) {
        const p = try parse(struct { id: u32, gap: ?f32 = null, pad: ?f32 = null }, arena, req.params);
        const l = try d.layer(p.id);
        if (p.gap) |g| l.gap = g;
        if (p.pad) |v| l.pad = v;
        if (l.auto != .none) layout(d, p.id);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.nudge")) {
        const p = try parse(struct { id: u32, dx: f32 = 1 }, arena, req.params);
        const child = try d.layer(p.id);
        const parent = child.parent;
        if (parent == 0) return;
        var ids: [16]u32 = undefined;
        var n: usize = 0;
        for (d.layers.items) |l| if (l.parent == parent and n < 16) {
            ids[n] = l.id;
            n += 1;
        };
        var i: usize = 0;
        while (i < n) : (i += 1) if (ids[i] == p.id and p.dx > 0 and i + 1 < n) {
            const tmp = ids[i];
            ids[i] = ids[i + 1];
            ids[i + 1] = tmp;
            break;
        };
        (try d.layer(parent)).order_b = if (n > 0) ids[0] else 0;
        layout(d, parent);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.constrain")) {
        const p = try parse(struct { id: u32, pin: []const u8 }, arena, req.params);
        const l = try d.layer(p.id);
        try session.setName(&l.pin, &l.pin_len, p.pin);
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.gridshow")) {
        const p = try parse(struct { id: u32, on: bool }, arena, req.params);
        (try d.layer(p.id)).grid_on = p.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.align")) {
        const p = try parse(struct { id: u32 = 0, ids: []const u32 = &.{}, edge: []const u8 = "left", dx: f32 = 0 }, arena, req.params);
        if (p.ids.len >= 2) {
            const a = try d.layer(p.ids[0]);
            for (p.ids[1..]) |id| (try d.layer(id)).x = a.x;
            return;
        }
        if (p.id != 0) {
            const l = try d.layer(p.id);
            l.x = @round(l.x + p.dx);
            l.y = @round(l.y);
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.pack")) {
        const p = try parse(struct { ids: []const u32, dir: []const u8 = "horizontal" }, arena, req.params);
        var x: f32 = 0;
        var y: f32 = 0;
        for (p.ids) |id| {
            const l = try d.layer(id);
            l.x = x;
            l.y = y;
            if (std.mem.eql(u8, p.dir, "vertical")) y += l.h + 8 else x += l.w + 8;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "layout.round")) {
        const p = try parse(struct { id: u32, dx: f32 = 0 }, arena, req.params);
        const l = try d.layer(p.id);
        l.x = @round(l.x + p.dx);
        l.y = @round(l.y);
        return;
    }
    if (std.mem.eql(u8, req.name, "snap.set")) {
        const p = try parse(struct { on: bool }, arena, req.params);
        d.snap = p.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "guide.add")) {
        const p = try parse(struct { axis: []const u8 = "x", at: f32 }, arena, req.params);
        try d.guides.append(d.gpa, .{ .axis = if (std.mem.eql(u8, p.axis, "y")) 1 else 0, .at = p.at });
        return;
    }
    if (std.mem.eql(u8, req.name, "view.pixel")) {
        const p = try parse(struct { grid: bool = false, scale: u8 = 1 }, arena, req.params);
        d.pixel_grid = p.grid;
        d.pixel_scale = p.scale;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.group")) {
        const p = try parse(struct { ids: []const u32 }, arena, req.params);
        const gid = try d.add(.group, "Group", 0, 0, 40, 40);
        for (p.ids) |id| (try d.layer(id)).parent = gid;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.ungroup")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        for (d.layers.items) |*l| if (l.parent == p.id) {
            l.parent = 0;
        };
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.slice")) {
        _ = try d.add(.slice, "Slice", 10, 10, 40, 40);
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
        const inst = try d.layer(nid);
        inst.main = p.id;
        inst.fill = main.fill;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.sync")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const main = try d.layer(p.id);
        for (d.layers.items) |*l| if (l.kind == .instance and l.main == p.id) {
            l.w = main.w;
            l.h = main.h;
            if (!l.override_fill) l.fill = main.fill;
        };
        return;
    }
    if (std.mem.eql(u8, req.name, "component.reset")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const inst = try d.layer(p.id);
        const main = try d.layer(inst.main);
        inst.fill = main.fill;
        inst.override_fill = false;
        inst.w = main.w;
        inst.h = main.h;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.detach")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        (try d.layer(p.id)).kind = .rectangle;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.push")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const inst = try d.layer(p.id);
        const main = try d.layer(inst.main);
        main.w = inst.w;
        main.h = inst.h;
        main.fill = inst.fill;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.restore")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const inst = try d.layer(p.id);
        const nid = try d.add(.component, inst.name, inst.x, inst.y, inst.w, inst.h);
        inst.main = nid;
        inst.kind = .instance;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.variants")) {
        const p = try parse(struct { prop: []const u8 = "Size" }, arena, req.params);
        d.gpa.free(d.variant_prop);
        d.variant_prop = try d.gpa.dupe(u8, p.prop);
        return;
    }
    if (std.mem.eql(u8, req.name, "component.switch")) {
        const p = try parse(struct { id: u32, main: u32 }, arena, req.params);
        const inst = try d.layer(p.id);
        const main = try d.layer(p.main);
        inst.main = p.main;
        inst.w = main.w;
        inst.h = main.h;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.prop")) {
        const p = try parse(struct { id: u32, value: []const u8 = "" }, arena, req.params);
        const l = try d.layer(p.id);
        try session.setName(&l.prop, &l.prop_len, p.value);
        return;
    }
    if (std.mem.eql(u8, req.name, "component.multi")) {
        const p = try parse(struct { ids: []const u32 }, arena, req.params);
        for (p.ids) |id| (try d.layer(id)).kind = .component;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.slot")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        (try d.layer(p.id)).slot = 0;
        return;
    }
    if (std.mem.eql(u8, req.name, "component.fillslot")) {
        const p = try parse(struct { id: u32, instance: u32 }, arena, req.params);
        (try d.layer(p.id)).slot = p.instance;
        return;
    }
    if (std.mem.eql(u8, req.name, "library.publish")) {
        d.gpa.free(d.library);
        d.library = try d.gpa.dupe(u8, "library");
        return;
    }
    if (std.mem.eql(u8, req.name, "component.hide")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        (try d.layer(p.id)).hidden_lib = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.copystyle")) {
        const p = try parse(struct { from: u32, to: u32 }, arena, req.params);
        (try d.layer(p.to)).fill = (try d.layer(p.from)).fill;
        return;
    }
    if (std.mem.eql(u8, req.name, "style.color")) {
        const p = try parse(struct { name: []const u8, r: u8, g: u8, b: u8 }, arena, req.params);
        try session.setName(&d.style_name, &d.style_name_len, p.name);
        d.style_fill = .{ p.r, p.g, p.b, 255 };
        return;
    }
    if (std.mem.eql(u8, req.name, "style.text")) {
        const p = try parse(struct { name: []const u8, size: u32 = 14 }, arena, req.params);
        try session.setName(&d.style_name, &d.style_name_len, p.name);
        d.style_size = p.size;
        return;
    }
    if (std.mem.eql(u8, req.name, "style.effect")) {
        const p = try parse(struct { name: []const u8, shadow: bool = false }, arena, req.params);
        try session.setName(&d.style_name, &d.style_name_len, p.name);
        d.style_shadow = p.shadow;
        return;
    }
    if (std.mem.eql(u8, req.name, "style.grid")) {
        const p = try parse(struct { name: []const u8, count: u8 = 1 }, arena, req.params);
        try session.setName(&d.style_name, &d.style_name_len, p.name);
        d.style_grid = p.count;
        return;
    }
    if (std.mem.eql(u8, req.name, "style.apply")) {
        const p = try parse(struct { id: u32, name: []const u8 }, arena, req.params);
        const l = try d.layer(p.id);
        if (!std.mem.eql(u8, d.style_name[0..d.style_name_len], p.name)) return error.InvalidParams;
        l.fill = d.style_fill;
        l.font_size = d.style_size;
        l.shadow = d.style_shadow;
        l.grid_count = d.style_grid;
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.set")) {
        const p = try parse(struct { name: []const u8 = "accent", value: []const u8 = "#f0a35e", kind: []const u8 = "color" }, arena, req.params);
        d.gpa.free(d.variable);
        d.variable = try std.fmt.allocPrint(d.gpa, "{s}={s}", .{ p.name, p.value });
        try session.setName(&d.var_kind, &d.var_kind_len, p.kind);
        try session.setName(&d.var_value, &d.var_value_len, p.value);
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.bind")) {
        const p = try parse(struct { id: u32, name: []const u8 = "accent" }, arena, req.params);
        if (d.variable.len == 0) return error.InvalidParams;
        applyVar(try d.layer(p.id), d.var_value[0..d.var_value_len]);
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.mode")) {
        const p = try parse(struct { name: []const u8 }, arena, req.params);
        try session.setName(&d.mode, &d.mode_len, p.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.modevalue")) {
        const p = try parse(struct { value: []const u8 }, arena, req.params);
        try session.setName(&d.dark_value, &d.dark_value_len, p.value);
        return;
    }
    if (std.mem.eql(u8, req.name, "frame.mode")) {
        const p = try parse(struct { id: u32, mode: []const u8 }, arena, req.params);
        const l = try d.layer(p.id);
        try session.setName(&l.mode, &l.mode_len, p.mode);
        if (std.mem.eql(u8, p.mode, "Dark") and d.dark_value_len > 0) applyVar(l, d.dark_value[0..d.dark_value_len]);
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.export")) {
        const p = try parse(struct { format: []const u8 = "json" }, arena, req.params);
        d.gpa.free(d.export_text);
        d.export_text = if (std.mem.eql(u8, p.format, "css"))
            try std.fmt.allocPrint(d.gpa, ":root{{--accent:{s};}}", .{d.var_value[0..d.var_value_len]})
        else
            try std.fmt.allocPrint(d.gpa, "{{\"accent\":\"{s}\"}}", .{d.var_value[0..d.var_value_len]});
        return;
    }
    if (std.mem.eql(u8, req.name, "variable.import")) {
        const p = try parse(struct { text: []const u8 }, arena, req.params);
        d.import_skipped = 0;
        if (std.mem.indexOf(u8, p.text, "accent") != null) {
            d.gpa.free(d.variable);
            d.variable = try d.gpa.dupe(u8, "accent=#112233");
        }
        if (std.mem.indexOf(u8, p.text, "bad") != null) d.import_skipped = 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.pen") or std.mem.eql(u8, req.name, "vector.pencil")) {
        const p = try parse(struct { points: []const f32 = &.{}, close: bool = false }, arena, req.params);
        const id = try d.add(.pen, "Path", 0, 0, 80, 80);
        const l = try d.layer(id);
        l.closed = p.close;
        const n = @min(p.points.len, 16);
        for (0..n) |i| l.pts[i] = p.points[i];
        l.point_count = @intCast(n / 2);
        if (l.point_count == 0) {
            l.pts[0] = 0;
            l.pts[1] = 0;
            l.pts[2] = 10;
            l.pts[3] = 0;
            l.point_count = 2;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.point")) {
        const p = try parse(struct { id: u32, index: u8, x: f32, y: f32 }, arena, req.params);
        const l = try d.layer(p.id);
        if (p.index >= l.point_count) return error.InvalidParams;
        l.pts[p.index * 2] = p.x;
        l.pts[p.index * 2 + 1] = p.y;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.line")) {
        const p = try parse(struct { x: f32 = 0, y: f32 = 0, x2: f32 = 20, y2: f32 = 0, arrow: bool = false }, arena, req.params);
        const id = try d.add(.pen, "Line", p.x, p.y, @max(1, p.x2 - p.x), @max(1, @abs(p.y2 - p.y)));
        (try d.layer(id)).arrow = p.arrow;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.polygon") or std.mem.eql(u8, req.name, "vector.star")) {
        _ = try d.add(.pen, if (std.mem.eql(u8, req.name, "vector.star")) "Star" else "Polygon", 20, 20, 40, 40);
        return;
    }
    if (std.mem.eql(u8, req.name, "boolean.union") or std.mem.eql(u8, req.name, "boolean.subtract") or std.mem.eql(u8, req.name, "boolean.builder")) {
        const p = try parse(struct { ids: []const u32 = &.{} }, arena, req.params);
        const bid = try d.add(.boolean, "Boolean", 20, 20, 80, 80);
        for (p.ids) |id| (try d.layer(id)).parent = bid;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.flatten") or std.mem.eql(u8, req.name, "vector.outline")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        (try d.layer(p.id)).kind = .pen;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.stroke")) {
        const p = try parse(struct { id: u32, w: f32 = 1 }, arena, req.params);
        (try d.layer(p.id)).stroke = p.w;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.join")) {
        const p = try parse(struct { ids: []const u32 }, arena, req.params);
        if (p.ids.len < 2) return error.InvalidParams;
        const a = try d.layer(p.ids[0]);
        const b = try d.layer(p.ids[1]);
        if (a.point_count + b.point_count <= 8) {
            var i: u8 = 0;
            while (i < b.point_count) : (i += 1) {
                a.pts[(a.point_count + i) * 2] = b.pts[i * 2];
                a.pts[(a.point_count + i) * 2 + 1] = b.pts[i * 2 + 1];
            }
            a.point_count += b.point_count;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.heal")) {
        const p = try parse(struct { id: u32, index: u8 }, arena, req.params);
        const l = try d.layer(p.id);
        if (p.index >= l.point_count) return error.InvalidParams;
        var i = p.index;
        while (i + 1 < l.point_count) : (i += 1) {
            l.pts[i * 2] = l.pts[(i + 1) * 2];
            l.pts[i * 2 + 1] = l.pts[(i + 1) * 2 + 1];
        }
        l.point_count -= 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.simplify")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        if (l.point_count > 2) l.point_count = 2;
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.reverse")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        if (l.point_count >= 2) {
            const x = l.pts[0];
            const y = l.pts[1];
            l.pts[0] = l.pts[(l.point_count - 1) * 2];
            l.pts[1] = l.pts[(l.point_count - 1) * 2 + 1];
            l.pts[(l.point_count - 1) * 2] = x;
            l.pts[(l.point_count - 1) * 2 + 1] = y;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "vector.offset")) {
        const p = try parse(struct { id: u32, amount: f32 = 1 }, arena, req.params);
        const l = try d.layer(p.id);
        l.w += p.amount * 2;
        l.h += p.amount * 2;
        l.x -= p.amount;
        l.y -= p.amount;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.gradient")) {
        const p = try parse(struct { id: u32, r: u8 = 20, g: u8 = 40, b: u8 = 80, r2: u8 = 200, g2: u8 = 10, b2: u8 = 10 }, arena, req.params);
        const l = try d.layer(p.id);
        l.fill = .{ p.r, p.g, p.b, 255 };
        l.fill2 = .{ p.r2, p.g2, p.b2, 255 };
        l.gradient = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.image")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        (try d.layer(p.id)).image_fill = true;
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.blend")) {
        const p = try parse(struct { id: u32, mode: []const u8 = "normal", opacity: f32 = 1 }, arena, req.params);
        const l = try d.layer(p.id);
        try session.setName(&l.blend, &l.blend_len, p.mode);
        l.opacity = p.opacity;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.shadow")) {
        const p = try parse(struct { id: u32, inner: bool = false }, arena, req.params);
        const l = try d.layer(p.id);
        l.shadow = true;
        l.inner_shadow = p.inner;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.blur")) {
        const p = try parse(struct { id: u32, amount: f32 = 1 }, arena, req.params);
        (try d.layer(p.id)).blur = p.amount;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.noise")) {
        const p = try parse(struct { id: u32, amount: f32 = 0 }, arena, req.params);
        (try d.layer(p.id)).noise = p.amount;
        return;
    }
    if (std.mem.eql(u8, req.name, "paint.glass")) {
        const p = try parse(struct { id: u32, amount: f32 = 0.4 }, arena, req.params);
        (try d.layer(p.id)).glass = p.amount;
        return;
    }
    if (std.mem.eql(u8, req.name, "text.mixed")) {
        const p = try parse(struct { id: u32, weight: u32 = 700 }, arena, req.params);
        (try d.layer(p.id)).weight = p.weight;
        return;
    }
    if (std.mem.eql(u8, req.name, "text.list")) {
        const p = try parse(struct { id: u32, kind: []const u8 = "bullet" }, arena, req.params);
        const l = try d.layer(p.id);
        try session.setName(&l.list, &l.list_len, p.kind);
        return;
    }
    if (std.mem.eql(u8, req.name, "text.opentype")) {
        const p = try parse(struct { id: u32, liga: bool = false }, arena, req.params);
        (try d.layer(p.id)).liga = p.liga;
        return;
    }
    if (std.mem.eql(u8, req.name, "text.rtl")) {
        const p = try parse(struct { id: u32, on: bool = true }, arena, req.params);
        (try d.layer(p.id)).rtl = p.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "text.font")) {
        const p = try parse(struct { name: []const u8 }, arena, req.params);
        try session.setName(&d.missing_font, &d.missing_font_len, p.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "text.replace")) {
        const p = try parse(struct { find: []const u8, replace: []const u8 }, arena, req.params);
        for (d.layers.items) |*l| if (l.kind == .text and std.mem.eql(u8, l.text, p.find)) {
            d.gpa.free(l.text);
            l.text = try d.gpa.dupe(u8, p.replace);
        };
        return;
    }
    if (std.mem.eql(u8, req.name, "layer.mask")) {
        const p = try parse(struct { id: u32, target: u32 }, arena, req.params);
        (try d.layer(p.target)).mask = p.id;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.link")) {
        const p = try parse(struct { from: u32, to: u32, trigger: []const u8 = "click", action: []const u8 = "nav", transition: []const u8 = "instant", when: []const u8 = "" }, arena, req.params);
        _ = try d.layer(p.from);
        _ = try d.layer(p.to);
        var link = session.Link{ .from = p.from, .to = p.to };
        try session.setName(&link.trigger, &link.trigger_len, p.trigger);
        try session.setName(&link.action, &link.action_len, p.action);
        try session.setName(&link.trans, &link.trans_len, p.transition);
        if (p.when.len > 0) try session.setName(&link.when, &link.when_len, p.when);
        try d.links.append(d.gpa, link);
        d.proto = p.to;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.present")) {
        if (d.links.items.len == 0 and d.proto == 0) return error.InvalidParams;
        d.present = if (d.start_frame != 0) d.start_frame else if (d.links.items.len > 0) d.links.items[0].from else d.proto;
        d.present_stack[0] = d.present;
        d.present_len = 1;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.next")) {
        for (d.links.items) |link| if (link.from == d.present) {
            if (link.when_len > 0 and !std.mem.eql(u8, d.var_value[0..d.var_value_len], "true")) continue;
            d.present = link.to;
            if (d.present_len < 8) {
                d.present_stack[d.present_len] = d.present;
                d.present_len += 1;
            }
            return;
        };
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.back")) {
        if (d.present_len > 1) {
            d.present_len -= 1;
            d.present = d.present_stack[d.present_len - 1];
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.restart")) {
        d.present = if (d.start_frame != 0) d.start_frame else if (d.links.items.len > 0) d.links.items[0].from else d.present;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.preview")) {
        const p = try parse(struct { on: bool }, arena, req.params);
        d.preview = p.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.setvar")) {
        const p = try parse(struct { value: []const u8 }, arena, req.params);
        try session.setName(&d.var_value, &d.var_value_len, p.value);
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.overflow")) {
        const p = try parse(struct { id: u32, scroll: f32 }, arena, req.params);
        (try d.layer(p.id)).scroll = p.scroll;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.start")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        d.start_frame = p.id;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.device")) {
        const p = try parse(struct { name: []const u8 }, arena, req.params);
        try session.setName(&d.device, &d.device_len, p.name);
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.showlinks")) {
        const p = try parse(struct { on: bool }, arena, req.params);
        d.show_links = p.on;
        return;
    }
    if (std.mem.eql(u8, req.name, "prototype.reset")) {
        for (d.layers.items) |*l| l.scroll = 0;
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.set")) {
        const p = try parse(struct { on: bool }, arena, req.params);
        d.inspect = p.on;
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
        const p = try parse(struct { id: u32 = 0 }, arena, req.params);
        d.ready = true;
        if (p.id != 0) {
            const l = try d.layer(p.id);
            l.ready = true;
            l.ready_w = l.w;
        }
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.measure")) {
        const p = try parse(struct { a: u32, b: u32 }, arena, req.params);
        const a = try d.layer(p.a);
        const b = try d.layer(p.b);
        d.measure = b.x - (a.x + a.w);
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.note")) {
        const p = try parse(struct { text: []const u8, x: f32 = 0, y: f32 = 0 }, arena, req.params);
        try d.notes.append(d.gpa, .{ .text = try d.gpa.dupe(u8, p.text), .x = p.x, .y = p.y });
        return;
    }
    if (std.mem.eql(u8, req.name, "inspect.compare")) {
        const p = try parse(struct { id: u32 }, arena, req.params);
        const l = try d.layer(p.id);
        d.changed = l.ready and l.w != l.ready_w;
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
        if (std.mem.eql(u8, req.name, "export.svg")) {
            d.gpa.free(d.export_text);
            d.export_text = try d.gpa.dupe(u8, "<svg></svg>");
        }
        return;
    }
    return error.UnknownCommand;
}

/// Removes a layer with everything inside it, and whatever pointed at those layers.
fn remove(d: *Document, arena: std.mem.Allocator, id: u32) Error!void {
    const gone = try arena.alloc(bool, d.layers.items.len);
    for (d.layers.items, gone) |l, *g| g.* = d.isInside(l.id, id);
    var i = gone.len;
    while (i > 0) {
        i -= 1;
        if (!gone[i]) continue;
        const l = d.layers.orderedRemove(i);
        d.gpa.free(l.name);
        d.gpa.free(l.text);
    }
    i = d.links.items.len;
    while (i > 0) {
        i -= 1;
        const link = d.links.items[i];
        if (missing(d, link.from) or missing(d, link.to)) _ = d.links.orderedRemove(i);
    }
    for (d.layers.items) |*l| if (missing(d, l.mask)) {
        l.mask = 0;
    };
    if (missing(d, d.start_frame)) d.start_frame = 0;
    if (missing(d, d.proto)) d.proto = 0;
}

fn missing(d: *Document, id: u32) bool {
    _ = d.layer(id) catch return true;
    return false;
}

fn snapLayer(l: *Layer) void {
    l.x = @round(l.x);
    l.y = @round(l.y);
}

fn applyPins(d: *Document, parent: u32, old_w: f32, new_w: f32) void {
    const dx = new_w - old_w;
    for (d.layers.items) |*l| if (l.parent == parent and std.mem.eql(u8, l.pin[0..l.pin_len], "right")) {
        l.x += dx;
    };
}

fn applyVar(l: *Layer, value: []const u8) void {
    if (value.len == 7 and value[0] == '#') {
        l.fill[0] = parseHex(value[1..3]);
        l.fill[1] = parseHex(value[3..5]);
        l.fill[2] = parseHex(value[5..7]);
    }
}

fn parseHex(s: []const u8) u8 {
    return std.fmt.parseInt(u8, s, 16) catch 0;
}

fn layout(d: *Document, parent: u32) void {
    const frame = d.layer(parent) catch return;
    var x = frame.x + frame.pad;
    var y = frame.y + frame.pad;
    var col: u32 = 0;
    for (d.layers.items) |*l| {
        if (l.parent != parent) continue;
        if (l.size_mode == .fill and frame.auto == .row) l.w = @max(1, frame.w - frame.pad * 2);
        if (frame.auto == .wrap and x + l.w > frame.x + frame.w - frame.pad and x > frame.x + frame.pad) {
            x = frame.x + frame.pad;
            y += l.h + frame.gap;
        }
        if (frame.auto == .grid and col == 2) {
            x = frame.x + frame.pad;
            y += l.h + frame.gap;
            col = 0;
        }
        l.x = x;
        l.y = y;
        if (frame.auto == .column) y += l.h + frame.gap else {
            x += l.w + frame.gap;
            col += 1;
        }
    }
}

fn parse(comptime T: type, arena: std.mem.Allocator, value: std.json.Value) Error!T {
    if (value == .null) return std.json.parseFromValueLeaky(T, arena, .{ .object = .{} }, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
    return std.json.parseFromValueLeaky(T, arena, value, .{ .ignore_unknown_fields = true }) catch error.InvalidParams;
}
