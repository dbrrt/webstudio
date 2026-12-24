//! The command registry: the only way to change a document.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const Session = @import("session.zig").Session;
const Work = @import("session.zig").Work;
const Mode = @import("blend.zig").Mode;
const adj = @import("adjust.zig");
const filter = @import("filter.zig");
const paint = @import("paint.zig");
const select = @import("select.zig");
const source = @import("source.zig");
const style = @import("style.zig");
const transform = @import("transform.zig");

const None = struct {};
const Id = struct { id: u32 };

/// Adjustment settings as they appear in commands and files. Only curves are written differently there.
pub const Settings = blk: {
    const from = std.meta.fields(adj.Adjustment);
    var names: [from.len][]const u8 = undefined;
    var types: [from.len]type = undefined;
    for (from, 0..) |f, i| {
        names[i] = f.name;
        types[i] = if (f.type == adj.Curves) struct { points: []const adj.Point } else f.type;
    }
    break :blk @Union(.auto, adj.Kind, &names, &types, &@splat(.{}));
};

pub fn settingsOf(a: *const adj.Adjustment) Settings {
    switch (a.*) {
        .curves => |*v| return .{ .curves = .{ .points = v.points[0..v.len] } },
        inline else => |v, kind| return @unionInit(Settings, @tagName(kind), v),
    }
}

pub fn parseSettings(s: Settings) !adj.Adjustment {
    const a: adj.Adjustment = switch (s) {
        .curves => |v| blk: {
            var c: adj.Curves = .{};
            if (v.points.len > c.points.len) return error.InvalidParams;
            @memcpy(c.points[0..v.points.len], v.points);
            c.len = @intCast(v.points.len);
            break :blk .{ .curves = c };
        },
        inline else => |v, kind| @unionInit(adj.Adjustment, @tagName(kind), v),
    };
    if (!a.valid()) return error.InvalidParams;
    return a;
}

const NewDocument = struct { width: i32, height: i32, name: []const u8 = "Untitled", background: ?[3]u8 = null };
const SetLayer = struct {
    id: u32,
    name: ?[]const u8 = null,
    visible: ?bool = null,
    locked: ?bool = null,
    opacity: ?f32 = null,
    mode: ?Mode = null,
    mask_enabled: ?bool = null,
};
const MoveBy = struct { id: u32, dx: i32, dy: i32 };
/// Places a layer inside `parent`, directly above sibling `above`, or lowest when `above` is 0.
const Arrange = struct { id: u32, parent: u32 = 0, above: u32 = 0 };
const Transform = struct { id: u32, scale_x: f64 = 1, scale_y: f64 = 1, rotate: f64 = 0 };
const Area = struct { x: i32, y: i32, width: i32, height: i32 };
const Size = struct { width: i32, height: i32 };
const AddAdjustment = struct { settings: Settings };
const SetAdjustment = struct { id: u32, settings: Settings };
const StrokeParams = struct { brush: paint.Brush, points: []const [3]f32 };
const AddShape = struct { x: f64 = 0, y: f64 = 0, shape: source.Shape };
const SetShape = struct { id: u32, shape: source.Shape };
const AddText = struct { x: f64 = 0, y: f64 = 0, text: source.Text };
const SetText = struct { id: u32, text: source.Text };
const SetStyle = struct { id: u32, style: ?style.Style };
const Bucket = struct { brush: paint.Brush, x: i32, y: i32, tolerance: u8 = 24, contiguous: bool = true };
const Box = struct { x: f32, y: f32, width: f32, height: f32, combine: select.Combine = .replace };
const Lasso = struct { points: []const select.Point, combine: select.Combine = .replace };
const Similar = struct { x: i32, y: i32, tolerance: u8 = 24, contiguous: bool = true, combine: select.Combine = .replace };
const Feather = struct { radius: f32 };

fn command(comptime name: []const u8, comptime title: []const u8, comptime func: anytype) type {
    return struct {
        const id = name;
        const label = title;
        const run = func;
        const Params = @typeInfo(@TypeOf(func)).@"fn".params[2].type.?;
        const in_steps = @typeInfo(@typeInfo(@TypeOf(func)).@"fn".return_type.?).error_union.payload == Work;
        const on_session = @typeInfo(@TypeOf(func)).@"fn".params[1].type.? == *Session;
    };
}

const registry = .{
    command("document.create", "New document", createDocument),
    command("document.activate", "Switch document", activateDocument),
    command("document.close", "Close document", closeDocument),
    command("document.crop", "Crop", crop),
    command("document.crop_to_selection", "Crop to selection", cropToSelection),
    command("document.resize_canvas", "Canvas size", resizeCanvas),
    command("document.resize_image", "Image size", resizeImage),
    command("history.undo", "Undo", undo),
    command("history.redo", "Redo", redo),
    command("layer.add", "Add layer", addLayer),
    command("layer.add_adjustment", "Add adjustment", addAdjustment),
    command("layer.set_adjustment", "Change adjustment", setAdjustment),
    command("layer.activate", "Choose layer", activateLayer),
    command("layer.set", "Change layer", setLayer),
    command("layer.delete", "Delete layer", deleteLayer),
    command("layer.duplicate", "Duplicate layer", duplicateLayer),
    command("layer.group", "Group layer", groupLayer),
    command("layer.arrange", "Reorder layer", arrangeLayer),
    command("layer.move", "Move", moveLayer),
    command("layer.transform", "Transform", transformLayer),
    command("layer.clear", "Clear pixels", clearPixels),
    command("layer.rasterize", "Turn into pixels", rasterize),
    command("layer.add_shape", "Add shape", addShape),
    command("layer.set_shape", "Change shape", setShape),
    command("layer.add_text", "Add text", addText),
    command("layer.set_text", "Change text", setText),
    command("layer.set_style", "Layer style", setStyle),
    command("mask.add", "Add mask", addMask),
    command("mask.delete", "Delete mask", deleteMask),
    command("paint.stroke", "Paint", stroke),
    command("paint.fill", "Fill", fill),
    command("paint.gradient", "Gradient", gradient),
    command("paint.bucket", "Fill area", bucket),
    command("filter.gaussian_blur", "Gaussian blur", apply(.gaussian_blur)),
    command("filter.motion_blur", "Motion blur", apply(.motion_blur)),
    command("filter.sharpen", "Sharpen", apply(.sharpen)),
    command("filter.noise", "Add noise", apply(.noise)),
    command("filter.median", "Median", apply(.median)),
    command("filter.pixelate", "Pixelate", apply(.pixelate)),
    command("filter.find_edges", "Find edges", apply(.find_edges)),
    command("filter.emboss", "Emboss", apply(.emboss)),
    command("select.all", "Select all", selectAll),
    command("select.none", "Clear selection", selectNone),
    command("select.invert", "Invert selection", selectInvert),
    command("select.rectangle", "Select rectangle", selectRectangle),
    command("select.ellipse", "Select ellipse", selectEllipse),
    command("select.lasso", "Select freehand", selectLasso),
    command("select.similar", "Select similar", selectSimilar),
    command("select.feather", "Feather selection", featherSelection),
};

pub const Info = struct { name: []const u8, title: []const u8 };
pub const list = blk: {
    var out: [registry.len]Info = undefined;
    for (&out, registry) |*o, c| o.* = .{ .name = c.id, .title = c.label };
    break :blk out;
};

/// With `replace`, the command starts from the state before the newest one and takes its place.
const Request = struct { name: []const u8, params: std.json.Value = .null, coalesce: []const u8 = "", replace: bool = false };

pub fn run(s: *Session, json: []const u8) doc.Error!void {
    if (try start(s, json)) while (!try s.stepChange()) {};
}

/// Starts a command that the session then finishes in steps. Returns false when it is finished already.
pub fn start(s: *Session, json: []const u8) doc.Error!bool {
    var arena_state = std.heap.ArenaAllocator.init(s.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const req = parse(Request, arena, std.json.parseFromSliceLeaky(std.json.Value, arena, json, .{}) catch |e| return paramError(e)) catch |e| return e;
    try s.idle();
    inline for (registry) |c| {
        if (std.mem.eql(u8, c.id, req.name)) {
            const params = if (c.Params == None) None{} else try parse(c.Params, arena, req.params);
            if (c.on_session) {
                try c.run(s.gpa, s, params);
                return false;
            }
            const o = try s.open();
            if (req.replace and o.pos == 0) return error.NothingToUndo;
            var d = try o.entries.items[o.pos - @intFromBool(req.replace)].doc.clone(s.gpa);
            const work: Work = work: {
                errdefer d.deinit(s.gpa);
                if (c.in_steps) break :work try c.run(s.gpa, &d, params);
                try c.run(s.gpa, &d, params);
                break :work .none;
            };
            s.change = .{
                .doc = d,
                .label = c.label,
                .coalesce = if (req.coalesce.len > 0) std.hash.Wyhash.hash(1, req.coalesce) | 1 else 0,
                .replace = req.replace,
                .work = work,
            };
            return true;
        }
    }
    return error.UnknownCommand;
}

pub fn parse(comptime T: type, arena: Allocator, v: std.json.Value) doc.Error!T {
    return std.json.parseFromValueLeaky(T, arena, v, .{}) catch |e| paramError(e);
}

fn paramError(e: anyerror) doc.Error {
    return if (e == error.OutOfMemory) error.OutOfMemory else error.InvalidParams;
}

// Session commands

fn createDocument(gpa: Allocator, s: *Session, p: NewDocument) doc.Error!void {
    try doc.checkSize(p.width, p.height);
    var d: Document = .{ .w = p.width, .h = p.height };
    errdefer d.deinit(gpa);
    const n = try d.add(gpa, .pixel, "Background");
    if (p.background) |c| try paint.fill(gpa, &d, .{ .layer = n.id, .color = c }, null);
    const name = p.name;
    const owned = d;
    d = .{ .w = 1, .h = 1 };
    try s.addDocument(owned, name);
}

fn activateDocument(_: Allocator, s: *Session, p: Id) doc.Error!void {
    try s.activate(p.id);
}

fn closeDocument(_: Allocator, s: *Session, p: Id) doc.Error!void {
    try s.close(p.id);
}

fn undo(_: Allocator, s: *Session, _: None) doc.Error!void {
    try s.undo();
}

fn redo(_: Allocator, s: *Session, _: None) doc.Error!void {
    try s.redo();
}

// Document commands

fn crop(gpa: Allocator, d: *Document, p: Area) doc.Error!void {
    try doc.checkSize(p.width, p.height);
    if (@abs(@as(i64, p.x)) > doc.max_side or @abs(@as(i64, p.y)) > doc.max_side) return error.InvalidParams;
    select.clear(gpa, d);
    for (d.nodes.items) |*n| {
        n.x -= p.x;
        n.y -= p.y;
    }
    d.w = p.width;
    d.h = p.height;
}

fn cropToSelection(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    const s = if (d.selection) |*p| transform.content(p) else null;
    const r = (s orelse return error.NoSelection).intersect(d.canvas());
    try crop(gpa, d, .{ .x = r.x, .y = r.y, .width = r.w, .height = r.h });
}

fn resizeCanvas(gpa: Allocator, d: *Document, p: Size) doc.Error!void {
    try doc.checkSize(p.width, p.height);
    try crop(gpa, d, .{ .x = @divFloor(d.w - p.width, 2), .y = @divFloor(d.h - p.height, 2), .width = p.width, .height = p.height });
}

fn resizeImage(gpa: Allocator, d: *Document, p: Size) doc.Error!void {
    try doc.checkSize(p.width, p.height);
    select.clear(gpa, d);
    try transform.nodes(gpa, d, 0, .{
        .a = @as(f64, @floatFromInt(p.width)) / @as(f64, @floatFromInt(d.w)),
        .d = @as(f64, @floatFromInt(p.height)) / @as(f64, @floatFromInt(d.h)),
    });
    d.w = p.width;
    d.h = p.height;
}

fn addLayer(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    var buf: [32]u8 = undefined;
    _ = try d.add(gpa, .pixel, std.fmt.bufPrint(&buf, "Layer {d}", .{d.next_id}) catch unreachable);
}

fn addAdjustment(gpa: Allocator, d: *Document, p: AddAdjustment) doc.Error!void {
    const a = try parseSettings(p.settings);
    const n = try d.add(gpa, .adjustment, switch (a) {
        .levels => "Levels",
        .curves => "Curves",
        .hue_saturation => "Hue and saturation",
        .brightness_contrast => "Brightness and contrast",
        .invert => "Invert",
        .threshold => "Threshold",
        .posterize => "Posterize",
        .exposure => "Exposure",
        .vibrance => "Vibrance",
        .color_balance => "Color balance",
        .black_white => "Black and white",
        .gradient_map => "Gradient map",
    });
    n.adjustment = a;
    if (d.selection != null) try maskFromSelection(gpa, d, n);
}

fn setAdjustment(_: Allocator, d: *Document, p: SetAdjustment) doc.Error!void {
    const n = try d.node(p.id);
    if (n.kind != .adjustment) return error.InvalidParams;
    if (n.locked) return error.LayerLocked;
    n.adjustment = try parseSettings(p.settings);
}

fn activateLayer(_: Allocator, d: *Document, p: Id) doc.Error!void {
    _ = try d.index(p.id);
    d.active = p.id;
}

fn setLayer(gpa: Allocator, d: *Document, p: SetLayer) doc.Error!void {
    const n = try d.node(p.id);
    if (p.name) |v| try n.setName(gpa, v);
    if (p.visible) |v| n.visible = v;
    if (p.locked) |v| n.locked = v;
    if (p.opacity) |v| {
        if (!(v >= 0 and v <= 1)) return error.InvalidParams;
        n.opacity = v;
    }
    if (p.mode) |v| n.mode = v;
    if (p.mask_enabled) |v| {
        if (n.mask == null) return error.NoMask;
        n.mask_enabled = v;
    }
}

fn editable(d: *const Document, id: u32) doc.Error!void {
    var at = id;
    while (at != 0) {
        const n = try d.node(at);
        if (n.locked) return error.LayerLocked;
        at = n.parent;
    }
}

fn deleteLayer(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const at = try d.index(p.id);
    const parent = d.nodes.items[at].parent;
    // Descendants are found before anything is removed, while parent links still resolve.
    var doomed: std.ArrayList(u32) = .empty;
    defer doomed.deinit(gpa);
    for (d.nodes.items) |n| if (d.inside(n.id, p.id)) try doomed.append(gpa, n.id);
    for (doomed.items) |id| {
        var n = d.nodes.orderedRemove(try d.index(id));
        n.deinit(gpa);
    }
    if (d.node(d.active)) |_| {} else |_| {
        // Prefer the sibling that was just below, then the parent, then the topmost layer.
        d.active = parent;
        for (d.nodes.items, 0..) |n, i| {
            if (n.parent == parent and (i < at or d.active == parent)) d.active = n.id;
        }
        if (d.active == 0 and d.nodes.items.len > 0) d.active = d.nodes.items[d.nodes.items.len - 1].id;
    }
}

fn duplicateLayer(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    const at = try d.index(p.id);
    var ids: std.ArrayList([2]u32) = .empty;
    defer ids.deinit(gpa);
    for (d.nodes.items) |n| if (d.inside(n.id, p.id)) {
        try ids.append(gpa, .{ n.id, d.next_id });
        d.next_id += 1;
    };
    if (d.nodes.items.len + ids.items.len > doc.max_nodes) return error.TooLarge;
    try d.nodes.ensureUnusedCapacity(gpa, ids.items.len);
    var pos = at + 1;
    for (ids.items) |pair| {
        var c = try (try d.node(pair[0])).clone(gpa);
        c.id = pair[1];
        for (ids.items) |q| if (q[0] == c.parent) {
            c.parent = q[1];
        };
        if (pair[0] == p.id) d.active = c.id;
        d.nodes.insertAssumeCapacity(pos, c);
        pos += 1;
    }
}

fn groupLayer(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    if (d.depth(p.id) + 1 > doc.max_depth) return error.TooLarge;
    d.active = p.id;
    const g = (try d.add(gpa, .group, "Group")).id;
    (try d.node(p.id)).parent = g;
}

fn arrangeLayer(_: Allocator, d: *Document, p: Arrange) doc.Error!void {
    try editable(d, p.id);
    if (p.above == p.id) return error.InvalidParams;
    if (p.parent != 0) {
        const g = try d.node(p.parent);
        if (g.kind != .group or d.inside(p.parent, p.id)) return error.InvalidParams;
        try editable(d, p.parent);
    }
    if (p.above != 0 and (try d.node(p.above)).parent != p.parent) return error.InvalidParams;
    var n = d.nodes.orderedRemove(try d.index(p.id));
    n.parent = p.parent;
    const pos = if (p.above == 0) 0 else (d.index(p.above) catch unreachable) + 1;
    d.nodes.insertAssumeCapacity(pos, n);
    for (d.nodes.items) |m| if (d.depth(m.id) > doc.max_depth) return error.TooLarge;
}

fn moveLayer(_: Allocator, d: *Document, p: MoveBy) doc.Error!void {
    try editable(d, p.id);
    const limit = 1 << 20;
    if (@abs(@as(i64, p.dx)) > limit or @abs(@as(i64, p.dy)) > limit) return error.InvalidParams;
    for (d.nodes.items) |*n| if (d.inside(n.id, p.id)) {
        const x = n.x + p.dx;
        const y = n.y + p.dy;
        if (@abs(x) > limit or @abs(y) > limit) return error.InvalidParams;
        n.x = x;
        n.y = y;
    };
}

fn transformLayer(gpa: Allocator, d: *Document, p: Transform) doc.Error!void {
    try editable(d, p.id);
    for ([2]f64{ p.scale_x, p.scale_y }) |v| if (!(@abs(v) >= 0.001 and @abs(v) <= 1000)) return error.InvalidParams;
    if (!(@abs(p.rotate) <= 360)) return error.InvalidParams;
    const r = transform.extent(d, p.id) orelse return;
    const cx = @as(f64, @floatFromInt(r.x)) + @as(f64, @floatFromInt(r.w)) / 2;
    const cy = @as(f64, @floatFromInt(r.y)) + @as(f64, @floatFromInt(r.h)) / 2;
    try transform.nodes(gpa, d, p.id, .around(cx, cy, p.scale_x, p.scale_y, p.rotate));
}

fn clearPixels(gpa: Allocator, d: *Document, p: Id) doc.Error!Work {
    return .{ .fill = try .init(gpa, d, .{ .layer = p.id, .erase = true }, null, null) };
}

/// Adds a layer drawn from a description. `x` and `y` are where its origin goes.
fn addSource(gpa: Allocator, d: *Document, name: []const u8, x: f64, y: f64, what: @FieldType(source.Source, "what")) doc.Error!void {
    const s: source.Source = .{ .matrix = .{ .e = x, .f = y }, .what = what };
    var px = try source.render(gpa, s);
    errdefer px.deinit(gpa);
    var owned = try s.clone(gpa);
    errdefer owned.deinit(gpa);
    const n = try d.add(gpa, .pixel, name);
    n.pixels = px;
    n.source = owned;
}

fn setSource(gpa: Allocator, d: *Document, id: u32, what: @FieldType(source.Source, "what")) doc.Error!void {
    try editable(d, id);
    const n = try d.node(id);
    const old = if (n.source) |*s| s else return error.InvalidParams;
    if (std.meta.activeTag(old.what) != std.meta.activeTag(what)) return error.InvalidParams;
    const s: source.Source = .{ .matrix = old.matrix, .what = what };
    var px = try source.render(gpa, s);
    errdefer px.deinit(gpa);
    const owned = try s.clone(gpa);
    old.deinit(gpa);
    old.* = owned;
    n.pixels.deinit(gpa);
    n.pixels = px;
}

fn addShape(gpa: Allocator, d: *Document, p: AddShape) doc.Error!void {
    try addSource(gpa, d, switch (p.shape.kind) {
        .rectangle => "Box",
        .ellipse => "Oval",
        .line => "Line",
    }, p.x, p.y, .{ .shape = p.shape });
}

fn setShape(gpa: Allocator, d: *Document, p: SetShape) doc.Error!void {
    try setSource(gpa, d, p.id, .{ .shape = p.shape });
}

fn addText(gpa: Allocator, d: *Document, p: AddText) doc.Error!void {
    try addSource(gpa, d, "Text", p.x, p.y, .{ .text = p.text });
}

fn setText(gpa: Allocator, d: *Document, p: SetText) doc.Error!void {
    try setSource(gpa, d, p.id, .{ .text = p.text });
}

fn rasterize(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.source) |*s| s.deinit(gpa) else return error.InvalidParams;
    n.source = null;
}

fn setStyle(_: Allocator, d: *Document, p: SetStyle) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.kind != .pixel) return error.InvalidParams;
    if (p.style) |s| if (!s.valid()) return error.InvalidParams;
    n.style = p.style;
}

fn maskFromSelection(gpa: Allocator, d: *Document, n: *doc.Node) !void {
    // Masks share their layer's offset, so the selection is shifted into layer coordinates.
    var m: tile.Plane = .{ .bpp = 1, .fill = if (d.selection == null) 255 else 0 };
    errdefer m.deinit(gpa);
    if (d.selection != null) {
        const buf = try select.dense(gpa, d);
        defer gpa.free(buf);
        try m.write(gpa, .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h }, buf);
        m.trim(gpa);
    }
    if (n.mask) |*old| old.deinit(gpa);
    n.mask = m;
    n.mask_enabled = true;
}

fn addMask(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.mask != null) return error.InvalidParams;
    try maskFromSelection(gpa, d, n);
}

fn deleteMask(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.mask) |*m| m.deinit(gpa) else return error.NoMask;
    n.mask = null;
    n.mask_enabled = true;
}

fn stroke(gpa: Allocator, d: *Document, p: StrokeParams) doc.Error!void {
    var s = try paint.Stroke.begin(gpa, d, p.brush);
    defer s.deinit(gpa);
    for (p.points) |q| try s.point(gpa, d, q[0], q[1], q[2]);
    try s.finish(gpa, d);
}

fn fill(gpa: Allocator, d: *Document, p: paint.Brush) doc.Error!Work {
    return .{ .fill = try .init(gpa, d, p, null, null) };
}

fn gradient(gpa: Allocator, d: *Document, p: paint.Gradient) doc.Error!Work {
    return .{ .fill = try .init(gpa, d, p.brush, null, p) };
}

fn bucket(gpa: Allocator, d: *Document, p: Bucket) doc.Error!Work {
    if (!p.brush.valid()) return error.InvalidParams;
    _ = try paint.target(d, p.brush.layer, p.brush.target);
    return .{ .bucket = .{ .search = try .init(gpa, d, p.x, p.y, p.tolerance, p.contiguous), .brush = p.brush } };
}

fn ApplyFilter(comptime kind: filter.Kind) type {
    return struct { layer: u32, target: paint.Target = .pixels, settings: @FieldType(filter.Filter, @tagName(kind)) = .{} };
}

fn apply(comptime kind: filter.Kind) fn (Allocator, *Document, ApplyFilter(kind)) doc.Error!Work {
    return struct {
        fn run(gpa: Allocator, d: *Document, p: ApplyFilter(kind)) doc.Error!Work {
            const r = try filter.Run.init(gpa, d, p.layer, p.target, @unionInit(filter.Filter, @tagName(kind), p.settings));
            return if (r) |v| .{ .filter = v } else .none;
        }
    }.run;
}

fn selectAll(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    select.clear(gpa, d);
    const buf = try select.dense(gpa, d);
    defer gpa.free(buf);
    try select.set(gpa, d, buf);
}

fn selectNone(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    select.clear(gpa, d);
}

fn selectInvert(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    if (d.selection == null) return error.NoSelection;
    const buf = try select.dense(gpa, d);
    defer gpa.free(buf);
    for (buf) |*v| v.* = 255 - v.*;
    try select.set(gpa, d, buf);
}

fn finite(values: []const f32) doc.Error!void {
    for (values) |v| if (!(@abs(v) < 1e6)) return error.InvalidParams;
}

fn selectRectangle(gpa: Allocator, d: *Document, p: Box) doc.Error!void {
    try finite(&.{ p.x, p.y, p.width, p.height });
    const r = p.x + p.width;
    const b = p.y + p.height;
    const buf = try select.polygon(gpa, d, &.{ .{ .x = p.x, .y = p.y }, .{ .x = r, .y = p.y }, .{ .x = r, .y = b }, .{ .x = p.x, .y = b } });
    defer gpa.free(buf);
    try select.combine(gpa, d, buf, p.combine);
}

fn selectEllipse(gpa: Allocator, d: *Document, p: Box) doc.Error!void {
    try finite(&.{ p.x, p.y, p.width, p.height });
    const buf = try select.ellipse(gpa, d, p.x, p.y, p.width, p.height);
    defer gpa.free(buf);
    try select.combine(gpa, d, buf, p.combine);
}

fn selectLasso(gpa: Allocator, d: *Document, p: Lasso) doc.Error!void {
    if (p.points.len < 3 or p.points.len > 100_000) return error.InvalidParams;
    for (p.points) |q| try finite(&.{ q.x, q.y });
    const buf = try select.polygon(gpa, d, p.points);
    defer gpa.free(buf);
    try select.combine(gpa, d, buf, p.combine);
}

fn selectSimilar(gpa: Allocator, d: *Document, p: Similar) doc.Error!void {
    const buf = try select.similar(gpa, d, p.x, p.y, p.tolerance, p.contiguous);
    defer gpa.free(buf);
    try select.combine(gpa, d, buf, p.combine);
}

fn featherSelection(gpa: Allocator, d: *Document, p: Feather) doc.Error!void {
    if (!(p.radius >= 0.5 and p.radius <= 500)) return error.InvalidParams;
    try select.feather(gpa, d, p.radius);
}
