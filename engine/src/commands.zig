//! The command registry: the only way to change a document.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const Session = @import("session.zig").Session;
const Open = @import("session.zig").Open;
const Work = @import("session.zig").Work;
const Mode = @import("blend.zig").Mode;
const adj = @import("adjust.zig");
const composite = @import("composite.zig");
const filter = @import("filter.zig");
const kept = @import("kept.zig");
const lookup = @import("lookup.zig");
const Merge = @import("merge.zig").Merge;
const paint = @import("paint.zig");
const select = @import("select.zig");
const find = @import("find.zig");
const source = @import("source.zig");
const letters = @import("letters.zig");
const vector = @import("vector.zig");
const tips = @import("tips.zig");
const reshape = @import("reshape.zig");
const style = @import("style.zig");
const transform = @import("transform.zig");

const None = struct {};
const Id = struct { id: u32 };
const Place = struct { id: u32, to: u32 };

/// Adjustment settings as they appear in commands and files. Only curves are written differently there.
pub const Settings = blk: {
    const from = std.meta.fields(adj.Adjustment);
    var names: [from.len][]const u8 = undefined;
    var types: [from.len]type = undefined;
    for (from, 0..) |f, i| {
        names[i] = f.name;
        types[i] = if (f.type == adj.Curves) struct { points: []const adj.Point, channels: ?[3][]const adj.Point = null } else if (f.type == adj.GradientMap) struct { from: adj.Color = .{ 0, 0, 0 }, to: adj.Color = .{ 255, 255, 255 }, stops: []const adj.Stop = &.{} } else f.type;
    }
    break :blk @Union(.auto, adj.Kind, &names, &types, &@splat(.{}));
};

pub fn settingsOf(a: *const adj.Adjustment) Settings {
    switch (a.*) {
        .curves => |*v| {
            var channels: [3][]const adj.Point = undefined;
            for (&channels, &v.channels) |*o, *c| o.* = c.points[0..c.len];
            return .{ .curves = .{ .points = v.all.points[0..v.all.len], .channels = channels } };
        },
        .gradient_map => |*v| return .{ .gradient_map = .{ .from = v.from, .to = v.to, .stops = v.stops[0..v.len] } },
        inline else => |v, kind| return @unionInit(Settings, @tagName(kind), v),
    }
}

pub fn parseSettings(s: Settings) !adj.Adjustment {
    const a: adj.Adjustment = switch (s) {
        .curves => |v| blk: {
            var c: adj.Curves = .{ .all = adj.Curve.of(v.points) orelse return error.InvalidParams };
            if (v.channels) |all| for (&c.channels, all) |*o, points| {
                o.* = adj.Curve.of(points) orelse return error.InvalidParams;
            };
            break :blk .{ .curves = c };
        },
        .gradient_map => |v| blk: {
            var g: adj.GradientMap = .{ .from = v.from, .to = v.to };
            if (v.stops.len > g.stops.len) return error.InvalidParams;
            @memcpy(g.stops[0..v.stops.len], v.stops);
            g.len = @intCast(v.stops.len);
            break :blk .{ .gradient_map = g };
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
    fill: ?f32 = null,
    mode: ?Mode = null,
    clip: ?bool = null,
    through: ?bool = null,
    mask_enabled: ?bool = null,
    label: ?doc.Label = null,
    lock_alpha: ?bool = null,
    lock_pixels: ?bool = null,
    lock_position: ?bool = null,
    delay: ?u32 = null,
};
/// Moves `also` as well, and what is linked to any of them.
const MoveBy = struct { id: u32, dx: i32, dy: i32, also: []const u32 = &.{} };
const Group = struct { id: u32, also: []const u32 = &.{} };
const Ids = struct { ids: []const u32 };
const Align = struct {
    ids: []const u32,
    edge: enum { left, center, right, top, middle, bottom },
    to: enum { layers, canvas, selection } = .layers,
};
const Distribute = struct { ids: []const u32, axis: enum { horizontal, vertical } };
/// Several changes to one document that count as one.
const Batch = struct { steps: []const struct { name: []const u8, params: std.json.Value = .null } };
/// Places a layer inside `parent`, directly above sibling `above`, or lowest when `above` is 0.
const Arrange = struct { id: u32, parent: u32 = 0, above: u32 = 0 };
const Transform = struct { id: u32, scale_x: f64 = 1, scale_y: f64 = 1, rotate: f64 = 0, dx: f64 = 0, dy: f64 = 0, also: []const u32 = &.{} };
/// The corners of the box around the layers, from the top left clockwise.
const Distort = struct { id: u32, corners: [4][2]f64, also: []const u32 = &.{} };
/// The points of an even mesh over the box around the layers, row by row, and where they go.
const WarpBy = struct { id: u32, columns: u32, rows: u32, points: []const [2]f64, also: []const u32 = &.{} };
const ScaleContent = struct { id: u32, width: i32, height: i32 };
const Area = struct { x: i32, y: i32, width: i32, height: i32 };
const Size = struct { width: i32, height: i32 };
const AddAdjustment = struct { settings: Settings };
const SetAdjustment = struct { id: u32, settings: Settings };
const StrokeParams = struct { brush: paint.Brush, points: []const [3]f32 };
/// `pattern` is the number of a pattern that is loaded. A layer that has one keeps it without.
const AddFill = struct { fill: source.Cover, pattern: u32 = 0 };
const SetFill = struct { id: u32, fill: source.Cover, pattern: u32 = 0 };
const AddShape = struct { x: f64 = 0, y: f64 = 0, shape: source.Shape };
/// `also` are put onto `id` in the order of the layers.
const TextOnPath = struct { id: u32, shape: u32 };
const CombineShapes = struct { id: u32, also: []const u32, op: vector.Op };
const SetShape = struct { id: u32, shape: source.Shape };
const AddText = struct { x: f64 = 0, y: f64 = 0, text: source.Text };
const SetText = struct { id: u32, text: source.Text };
const CopyStyle = struct { from: u32, ids: []const u32 };
const SetStyle = struct { id: u32, style: ?style.Style };
const Bucket = struct { brush: paint.Brush, x: i32, y: i32, tolerance: u8 = 24, contiguous: bool = true };
const Box = struct { x: f32, y: f32, width: f32, height: f32, combine: select.Combine = .replace };
const Lasso = struct { points: []const select.Point, combine: select.Combine = .replace };
const Similar = struct { x: i32, y: i32, tolerance: u8 = 24, contiguous: bool = true, combine: select.Combine = .replace };
const Radius = struct { radius: f32 };
const Border = struct { width: f32 };
const Name = struct { name: []const u8 };
const LoadSelection = struct { name: []const u8, combine: select.Combine = .replace };
const MoveSelection = struct { dx: i32, dy: i32 };
const TransformSelection = struct { scale_x: f64 = 1, scale_y: f64 = 1, rotate: f64 = 0 };
const Subject = struct { combine: select.Combine = .replace };
const AddFilter = struct { id: u32, filter: filter.Filter };
const SetFilters = struct { id: u32, filters: []const kept.Kept };
const FromLayer = struct { id: u32, from: paint.Target = .pixels, combine: select.Combine = .replace };
const CopySelection = struct { id: u32, cut: bool = false };
/// Clockwise, in right angles.
const Rotate = struct { turns: u32 };
const Depth = struct { bits: enum(u8) { eight = 8, sixteen = 16 } };
const Flip = struct { axis: enum { horizontal, vertical } };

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
    command("document.order", "Move document", orderDocument),
    command("document.close", "Close document", closeDocument),
    command("document.crop", "Crop", crop),
    command("document.crop_to_selection", "Crop to selection", cropToSelection),
    command("document.resize_canvas", "Canvas size", resizeCanvas),
    command("document.resize_image", "Image size", resizeImage),
    command("document.rotate", "Turn image", rotateImage),
    command("document.flip", "Flip image", flipImage),
    command("guides.set", "Change guides", setGuides),
    command("slices.set", "Change slices", setSlices),
    command("slices.add_selection", "Add slice", sliceSelection),
    command("document.set_depth", "Bits per channel", setDepth),
    command("document.flatten", "Flatten image", flatten),
    command("history.undo", "Undo", undo),
    command("history.redo", "Redo", redo),
    command("history.clear", "Clear undo history", clearHistory),
    command("batch", "Change layers", batch),
    command("layer.distort", "Distort", distortLayer),
    command("layer.warp", "Bend", warpLayer),
    command("layer.scale_content", "Content-aware scale", scaleContent),
    command("layer.align", "Align layers", alignLayers),
    command("layer.distribute", "Distribute layers", distributeLayers),
    command("layer.link", "Link layers", linkLayers),
    command("layer.unlink", "Unlink layers", unlinkLayers),
    command("version.save", "Save version", saveVersion),
    command("version.apply", "Switch version", applyVersion),
    command("version.delete", "Delete version", deleteVersion),
    command("layer.add", "Add layer", addLayer),
    command("layer.add_adjustment", "Add adjustment", addAdjustment),
    command("layer.add_lookup", "Add color lookup table", addLookup),
    command("layer.match_colors", "Match colors", matchColors),
    command("layer.add_automatic", "Automatic levels", addAutomatic),
    command("layer.set_adjustment", "Change adjustment", setAdjustment),
    command("layer.activate", "Choose layer", activateLayer),
    command("layer.set", "Change layer", setLayer),
    command("layer.delete", "Delete layer", deleteLayer),
    command("layer.duplicate", "Duplicate layer", duplicateLayer),
    command("layer.group", "Group layer", groupLayer),
    command("layer.arrange", "Reorder layer", arrangeLayer),
    command("layer.move", "Move", moveLayer),
    command("layer.transform", "Transform", transformLayer),
    command("layer.merge_down", "Merge down", mergeDown),
    command("layer.merge", "Merge group and effects", mergeInside),
    command("layer.add_merged", "Add merged copy", addMerged),
    command("layer.copy_selection", "Copy selection to layer", copySelection),
    command("layer.clear", "Clear pixels", clearPixels),
    command("layer.rasterize", "Turn into pixels", rasterize),
    command("layer.add_fill", "Add fill layer", addFill),
    command("layer.set_fill", "Fill layer", setFill),
    command("layer.add_shape", "Add shape", addShape),
    command("layer.set_shape", "Change shape", setShape),
    command("shape.to_path", "Turn shape into path", toPath),
    command("shape.combine", "Combine shapes", combineShapes),
    command("layer.add_text", "Add text", addText),
    command("layer.set_text", "Change text", setText),
    command("text.to_shape", "Turn text into shape", textToShape),
    command("text.on_path", "Put text on path", textOnPath),
    command("layer.copy_style", "Copy layer style", copyStyle),
    command("layer.set_style", "Layer style", setStyle),
    command("layer.add_filter", "Add filter", addFilter),
    command("layer.set_filters", "Change filters", setFilters),
    command("layer.apply_filters", "Apply filters", applyFilters),
    command("layer.add_filter_mask", "Mask filters", addFilterMask),
    command("layer.delete_filter_mask", "Delete filter mask", deleteFilterMask),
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
    command("filter.shadows_highlights", "Shadows and highlights", apply(.shadows_highlights)),
    command("filter.box_blur", "Box blur", apply(.box_blur)),
    command("filter.surface_blur", "Surface blur", apply(.surface_blur)),
    command("filter.radial_blur", "Radial blur", apply(.radial_blur)),
    command("filter.lens_blur", "Lens blur", apply(.lens_blur)),
    command("filter.high_pass", "High pass", apply(.high_pass)),
    command("filter.reduce_noise", "Reduce noise", apply(.reduce_noise)),
    command("filter.smart_sharpen", "Smart sharpen", apply(.smart_sharpen)),
    command("filter.kernel", "Own kernel", apply(.kernel)),
    command("filter.twirl", "Twirl", apply(.twirl)),
    command("filter.pinch", "Pinch", apply(.pinch)),
    command("filter.spherize", "Spherize", apply(.spherize)),
    command("filter.wave", "Waves", apply(.wave)),
    command("filter.ripple", "Ripples", apply(.ripple)),
    command("filter.polar", "Polar coordinates", apply(.polar)),
    command("filter.lens", "Lens correction", apply(.lens)),
    command("filter.offset", "Offset", apply(.offset)),
    command("filter.texture", "Clouds and noise", apply(.texture)),
    command("filter.halftone", "Halftone", apply(.halftone)),
    command("filter.dither", "Dither", apply(.dither)),
    command("filter.oil", "Oil paint", apply(.oil)),
    command("filter.drawn_edges", "Drawn edges", apply(.drawn_edges)),
    command("select.all", "Select all", selectAll),
    command("select.none", "Clear selection", selectNone),
    command("select.invert", "Invert selection", selectInvert),
    command("select.rectangle", "Select rectangle", selectRectangle),
    command("select.ellipse", "Select ellipse", selectEllipse),
    command("select.lasso", "Select freehand", selectLasso),
    command("select.similar", "Select similar", selectSimilar),
    command("select.from_layer", "Select layer shape", selectFromLayer),
    command("select.feather", "Feather selection", featherSelection),
    command("select.grow", "Grow selection", growSelection),
    command("select.shrink", "Shrink selection", shrinkSelection),
    command("select.border", "Select edge", selectBorder),
    command("select.smooth", "Smooth selection", smoothSelection),
    command("select.refine", "Refine selection", refineSelection),
    command("select.hue", "Select a hue", selectFound(find.Hue)),
    command("select.lightness", "Select by lightness", selectFound(find.Lightness)),
    command("select.quick", "Quick selection", selectFound(find.Quick)),
    command("select.subject", "Select subject", selectSubject),
    command("select.empty", "Start a selection", selectEmpty),
    command("select.move", "Move selection", moveSelection),
    command("select.transform", "Transform selection", transformSelection),
    command("select.save", "Save selection", saveSelection),
    command("select.load", "Load selection", loadSelection),
    command("select.delete_saved", "Delete saved selection", deleteSelection),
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
                // Some commands look at earlier states.
                if (@typeInfo(@TypeOf(c.run)).@"fn".params.len == 4) try c.run(s.gpa, &d, params, o) else try c.run(s.gpa, &d, params);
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
    const n = try d.add(gpa, .pixel, doc.word("Background"));
    if (p.background) |c| try paint.fill(gpa, &d, .{ .layer = n.id, .color = c }, null);
    const name = p.name;
    const owned = d;
    d = .{ .w = 1, .h = 1 };
    try s.addDocument(owned, name);
}

fn activateDocument(_: Allocator, s: *Session, p: Id) doc.Error!void {
    try s.activate(p.id);
}

fn orderDocument(_: Allocator, s: *Session, p: Place) doc.Error!void {
    try s.order(p.id, p.to);
}

fn closeDocument(_: Allocator, s: *Session, p: Id) doc.Error!void {
    try s.close(p.id);
}

fn undo(_: Allocator, s: *Session, _: None) doc.Error!void {
    try s.undo();
}

fn clearHistory(_: Allocator, s: *Session, _: None) doc.Error!void {
    try s.clearHistory();
}

fn redo(_: Allocator, s: *Session, _: None) doc.Error!void {
    try s.redo();
}

fn smoothSelection(gpa: Allocator, d: *Document, p: Radius) doc.Error!void {
    if (d.selection == null) return error.NoSelection;
    if (!(p.radius >= 1 and p.radius <= 100)) return error.InvalidParams;
    const buf = try select.dense(gpa, d);
    defer gpa.free(buf);
    try select.soften(gpa, buf, @intCast(d.w), @intCast(d.h), p.radius);
    try select.set(gpa, d, buf);
}

fn refineSelection(gpa: Allocator, d: *Document, p: Radius) doc.Error!void {
    if (d.selection == null) return error.NoSelection;
    const buf = try select.dense(gpa, d);
    defer gpa.free(buf);
    try find.refine(gpa, d, buf, p.radius);
    try select.set(gpa, d, buf);
}

fn selectFound(comptime Params: type) fn (Allocator, *Document, Params) doc.Error!void {
    return struct {
        fn run(gpa: Allocator, d: *Document, p: Params) doc.Error!void {
            const buf = try p.find(gpa, d);
            defer gpa.free(buf);
            try select.combine(gpa, d, buf, p.combine);
        }
    }.run;
}

fn selectSubject(gpa: Allocator, d: *Document, p: Subject) doc.Error!void {
    const buf = try find.subject(gpa, d);
    defer gpa.free(buf);
    try select.combine(gpa, d, buf, p.combine);
}

/// Nothing is selected, unlike without a selection, where everything can be changed.
fn selectEmpty(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    select.clear(gpa, d);
    d.selection = .{ .bpp = 1 };
}

fn mapPlane(gpa: Allocator, p: *tile.Plane, m: transform.Matrix) !void {
    const new = try transform.resample(gpa, p, m);
    p.deinit(gpa);
    p.* = new;
}

fn moveSelection(gpa: Allocator, d: *Document, p: MoveSelection) doc.Error!void {
    const s = if (d.selection) |*v| v else return error.NoSelection;
    if (@abs(@as(i64, p.dx)) > doc.max_side or @abs(@as(i64, p.dy)) > doc.max_side) return error.InvalidParams;
    // What gets too far away for the file format is lost.
    if (transform.content(s)) |r| if (@max(@abs(r.x + p.dx), @abs(r.y + p.dy)) > 4 * doc.max_side) return error.InvalidParams;
    try mapPlane(gpa, s, .{ .e = @floatFromInt(p.dx), .f = @floatFromInt(p.dy) });
}

fn transformSelection(gpa: Allocator, d: *Document, p: TransformSelection) doc.Error!void {
    const s = if (d.selection) |*v| v else return error.NoSelection;
    for ([2]f64{ p.scale_x, p.scale_y }) |v| if (!(@abs(v) >= 0.001 and @abs(v) <= 1000)) return error.InvalidParams;
    if (!(@abs(p.rotate) <= 360)) return error.InvalidParams;
    const r = transform.content(s) orelse return error.NoSelection;
    const cx = @as(f64, @floatFromInt(r.x)) + @as(f64, @floatFromInt(r.w)) / 2;
    const cy = @as(f64, @floatFromInt(r.y)) + @as(f64, @floatFromInt(r.h)) / 2;
    if (@as(f64, @floatFromInt(r.w)) * @abs(p.scale_x) > 4 * doc.max_side or @as(f64, @floatFromInt(r.h)) * @abs(p.scale_y) > 4 * doc.max_side) return error.TooLarge;
    try mapPlane(gpa, s, .around(cx, cy, p.scale_x, p.scale_y, p.rotate));
}

fn saveSelection(gpa: Allocator, d: *Document, p: Name) doc.Error!void {
    try d.save(gpa, p.name, if (d.selection) |*s| s else return error.NoSelection);
}

fn loadSelection(gpa: Allocator, d: *Document, p: LoadSelection) doc.Error!void {
    const s = d.find(p.name) orelse return error.NoSuchSelection;
    const buf = try gpa.alloc(u8, @as(usize, @intCast(d.w)) * @as(usize, @intCast(d.h)));
    defer gpa.free(buf);
    s.plane.read(d.canvas(), buf);
    try select.combine(gpa, d, buf, p.combine);
}

fn deleteSelection(gpa: Allocator, d: *Document, p: Name) doc.Error!void {
    for (d.saved.items, 0..) |*s, i| if (std.mem.eql(u8, s.name, p.name)) {
        s.deinit(gpa);
        _ = d.saved.orderedRemove(i);
        return;
    };
    return error.NoSuchSelection;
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
    d.shiftVersions(0, .{ -p.x, -p.y });
    mapMarks(d, .{ .e = @floatFromInt(-p.x), .f = @floatFromInt(-p.y) });
    for (d.saved.items) |*s| try mapPlane(gpa, &s.plane, .{ .e = @floatFromInt(-p.x), .f = @floatFromInt(-p.y) });
    d.w = p.width;
    d.h = p.height;
}

fn cropToSelection(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    const s = if (d.selection) |*p| transform.content(p) else null;
    const r = (s orelse return error.NoSelection).intersect(d.canvas());
    try crop(gpa, d, .{ .x = r.x, .y = r.y, .width = r.w, .height = r.h });
}

fn sliceSelection(gpa: Allocator, d: *Document, p: struct { name: []const u8 }) doc.Error!void {
    const s = if (d.selection) |*m| transform.content(m) else null;
    const r = (s orelse return error.NoSelection).intersect(d.canvas());
    if (d.slices.items.len == doc.max_slices) return error.InvalidParams;
    const new: doc.Slice = .{ .name = p.name, .x = r.x, .y = r.y, .width = r.w, .height = r.h };
    if (!new.valid()) return error.InvalidParams;
    const all = try gpa.alloc(doc.Slice, d.slices.items.len + 1);
    defer gpa.free(all);
    @memcpy(all[0 .. all.len - 1], d.slices.items);
    all[all.len - 1] = new;
    try d.setSlices(gpa, all);
}

fn resizeCanvas(gpa: Allocator, d: *Document, p: Size) doc.Error!void {
    try doc.checkSize(p.width, p.height);
    try crop(gpa, d, .{ .x = @divFloor(d.w - p.width, 2), .y = @divFloor(d.h - p.height, 2), .width = p.width, .height = p.height });
}

fn resizeImage(gpa: Allocator, d: *Document, p: Size) doc.Error!void {
    try doc.checkSize(p.width, p.height);
    select.clear(gpa, d);
    const m: transform.Matrix = .{
        .a = @as(f64, @floatFromInt(p.width)) / @as(f64, @floatFromInt(d.w)),
        .d = @as(f64, @floatFromInt(p.height)) / @as(f64, @floatFromInt(d.h)),
    };
    try transform.nodes(gpa, d, 0, m);
    for (d.saved.items) |*s| try mapPlane(gpa, &s.plane, m);
    mapMarks(d, m);
    d.w = p.width;
    d.h = p.height;
}

fn setGuides(gpa: Allocator, d: *Document, p: struct { guides: []const doc.Guide }) doc.Error!void {
    if (p.guides.len > doc.max_guides) return error.InvalidParams;
    for (p.guides) |g| if (!g.valid()) return error.InvalidParams;
    try d.guides.ensureTotalCapacity(gpa, p.guides.len);
    d.guides.clearRetainingCapacity();
    d.guides.appendSliceAssumeCapacity(p.guides);
}

fn near(v: f64) i32 {
    return @intFromFloat(@round(std.math.clamp(v, -(1 << 20), 1 << 20)));
}

fn setSlices(gpa: Allocator, d: *Document, p: struct { slices: []const doc.Slice }) doc.Error!void {
    if (p.slices.len > doc.max_slices) return error.InvalidParams;
    for (p.slices) |s| if (!s.valid()) return error.InvalidParams;
    try d.setSlices(gpa, p.slices);
}

/// Takes the guides and slices along when the whole image is scaled, moved or turned by quarters.
fn mapMarks(d: *Document, m: transform.Matrix) void {
    for (d.guides.items) |*g| {
        const at: f64 = @floatFromInt(g.at);
        const stays = m.a != 0;
        const to = if ((g.axis == .x) == stays) (if (g.axis == .x) m.a * at else m.c * at) + m.e else (if (g.axis == .x) m.b * at else m.d * at) + m.f;
        g.* = .{ .axis = if (stays) g.axis else if (g.axis == .x) .y else .x, .at = near(to) };
    }
    for (d.slices.items) |*s| {
        const a = m.map(@floatFromInt(s.x), @floatFromInt(s.y));
        const b = m.map(@floatFromInt(@as(i64, s.x) + s.width), @floatFromInt(@as(i64, s.y) + s.height));
        const lo = [2]i32{ near(@min(a[0], b[0])), near(@min(a[1], b[1])) };
        s.* = .{
            .name = s.name,
            .x = lo[0],
            .y = lo[1],
            .width = std.math.clamp(near(@max(a[0], b[0])) - lo[0], 1, doc.max_side),
            .height = std.math.clamp(near(@max(a[1], b[1])) - lo[1], 1, doc.max_side),
        };
    }
}

fn turn(gpa: Allocator, d: *Document, m: transform.Matrix) doc.Error!void {
    mapMarks(d, m);
    try transform.nodes(gpa, d, 0, m);
    if (d.selection) |*s| try mapPlane(gpa, s, m);
    for (d.saved.items) |*s| try mapPlane(gpa, &s.plane, m);
}

fn rotateImage(gpa: Allocator, d: *Document, p: Rotate) doc.Error!void {
    const w: f64 = @floatFromInt(d.w);
    const h: f64 = @floatFromInt(d.h);
    try turn(gpa, d, switch (p.turns) {
        1 => .{ .a = 0, .b = 1, .c = -1, .d = 0, .e = h },
        2 => .{ .a = -1, .d = -1, .e = w, .f = h },
        3 => .{ .a = 0, .b = -1, .c = 1, .d = 0, .f = w },
        else => return error.InvalidParams,
    });
    if (p.turns != 2) std.mem.swap(i32, &d.w, &d.h);
}

fn flipImage(gpa: Allocator, d: *Document, p: Flip) doc.Error!void {
    try turn(gpa, d, switch (p.axis) {
        .horizontal => .{ .a = -1, .e = @floatFromInt(d.w) },
        .vertical => .{ .d = -1, .f = @floatFromInt(d.h) },
    });
}

/// With 16 bits, later changes keep finer steps. With 8, what is there is rounded.
fn setDepth(gpa: Allocator, d: *Document, p: Depth) doc.Error!void {
    if (d.deep == (p.bits == .sixteen)) return;
    d.deep = p.bits == .sixteen;
    for (d.nodes.items) |*n| {
        // Everything that is drawn from something else is drawn again.
        if (n.source) |s| if (s.what != .cover) {
            const px = try source.renderAs(gpa, s, d.deep);
            n.pixels.deinit(gpa);
            n.pixels = px;
        };
        n.forget(gpa);
    }
}

fn flatten(gpa: Allocator, d: *Document, _: None) doc.Error!Work {
    return .{ .merge = try .all(gpa, d, false) };
}

fn addMerged(gpa: Allocator, d: *Document, _: None) doc.Error!Work {
    return .{ .merge = try .all(gpa, d, true) };
}

fn mergeDown(gpa: Allocator, d: *Document, p: Id) doc.Error!Work {
    try editable(d, p.id);
    return .{ .merge = try .down(gpa, d, p.id) };
}

fn mergeInside(gpa: Allocator, d: *Document, p: Id) doc.Error!Work {
    try editable(d, p.id);
    return .{ .merge = try .inside(gpa, d, p.id) };
}

fn batch(gpa: Allocator, d: *Document, p: Batch) doc.Error!void {
    if (p.steps.len == 0 or p.steps.len > 4096) return error.InvalidParams;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    next: for (p.steps) |s| {
        inline for (registry) |c| {
            // What works in steps, or looks at more than the document, has to stand alone.
            if (c.in_steps or c.on_session or comptime std.mem.eql(u8, c.id, "batch") or @typeInfo(@TypeOf(c.run)).@"fn".params.len != 3) continue;
            if (std.mem.eql(u8, c.id, s.name)) {
                const func: fn (Allocator, *Document, c.Params) doc.Error!void = c.run;
                try func(gpa, d, if (c.Params == None) None{} else try parse(c.Params, arena, s.params));
                continue :next;
            }
        }
        return error.InvalidParams;
    }
}

/// The layers in `ids` and those linked to them, without what is inside another one of them.
fn family(gpa: Allocator, d: *const Document, ids: []const u32) doc.Error![]u32 {
    var out: std.ArrayList(u32) = .empty;
    errdefer out.deinit(gpa);
    for (ids) |id| _ = try d.index(id);
    for (d.nodes.items) |*n| {
        const in = for (ids) |id| {
            if (n.id == id or (n.link != 0 and n.link == (try d.node(id)).link)) break true;
        } else false;
        if (in) try out.append(gpa, n.id);
    }
    var i: usize = 0;
    while (i < out.items.len) {
        const inner = for (out.items) |id| {
            if (id != out.items[i] and d.inside(out.items[i], id)) break true;
        } else false;
        if (inner) _ = out.orderedRemove(i) else i += 1;
    }
    return out.toOwnedSlice(gpa);
}

/// The same for one layer and others, when all of them can move.
fn movable(gpa: Allocator, d: *const Document, id: u32, also: []const u32) doc.Error![]u32 {
    var all: std.ArrayList(u32) = .empty;
    defer all.deinit(gpa);
    try all.append(gpa, id);
    try all.appendSlice(gpa, also);
    const out = try family(gpa, d, all.items);
    errdefer gpa.free(out);
    for (out) |v| try canMove(d, v);
    return out;
}

fn canMove(d: *const Document, id: u32) doc.Error!void {
    try editable(d, id);
    for (d.nodes.items) |*n| if (n.lock_position and (d.inside(n.id, id) or d.inside(id, n.id))) return error.PositionLocked;
}

fn alignLayers(gpa: Allocator, d: *Document, p: Align) doc.Error!void {
    const ids = try family(gpa, d, p.ids);
    defer gpa.free(ids);
    const frame: tile.Rect = switch (p.to) {
        .canvas => d.canvas(),
        .selection => if (d.selection) |*s| transform.content(s) orelse return error.NoSelection else return error.NoSelection,
        .layers => blk: {
            var r: ?tile.Rect = null;
            for (ids) |id| if (transform.extent(d, id)) |e| {
                r = if (r) |a| filter.unite(a, e) else e;
            };
            break :blk r orelse return error.Empty;
        },
    };
    for (ids) |id| {
        const e = transform.extent(d, id) orelse continue;
        try canMove(d, id);
        try shift(d, id, switch (p.edge) {
            .left => frame.x - e.x,
            .center => @divFloor(2 * frame.x + frame.w - e.w, 2) - e.x,
            .right => frame.x + frame.w - e.w - e.x,
            else => 0,
        }, switch (p.edge) {
            .top => frame.y - e.y,
            .middle => @divFloor(2 * frame.y + frame.h - e.h, 2) - e.y,
            .bottom => frame.y + frame.h - e.h - e.y,
            else => 0,
        });
    }
}

/// Makes the gaps between layers equal. The outermost two stay.
fn distributeLayers(gpa: Allocator, d: *Document, p: Distribute) doc.Error!void {
    const ids = try family(gpa, d, p.ids);
    defer gpa.free(ids);
    const Part = struct { id: u32, at: i32, size: i32 };
    var parts: std.ArrayList(Part) = .empty;
    defer parts.deinit(gpa);
    var room: i64 = 0;
    for (ids) |id| {
        const e = transform.extent(d, id) orelse continue;
        try canMove(d, id);
        const part: Part = if (p.axis == .horizontal) .{ .id = id, .at = e.x, .size = e.w } else .{ .id = id, .at = e.y, .size = e.h };
        try parts.append(gpa, part);
        room -= part.size;
    }
    if (parts.items.len < 3) return error.InvalidParams;
    std.mem.sort(Part, parts.items, {}, struct {
        fn less(_: void, a: Part, b: Part) bool {
            return 2 * a.at + a.size < 2 * b.at + b.size;
        }
    }.less);
    const last = parts.items[parts.items.len - 1];
    room += last.at + last.size - parts.items[0].at;
    var used: i64 = 0;
    for (parts.items, 0..) |q, i| {
        const to: i32 = @intCast(parts.items[0].at + used + @divFloor(room * @as(i64, @intCast(i)), @as(i64, @intCast(parts.items.len - 1))));
        used += q.size;
        try shift(d, q.id, if (p.axis == .horizontal) to - q.at else 0, if (p.axis == .vertical) to - q.at else 0);
    }
}

fn linkLayers(_: Allocator, d: *Document, p: Ids) doc.Error!void {
    if (p.ids.len < 2) return error.InvalidParams;
    var next: u32 = 1;
    for (d.nodes.items) |*n| next = @max(next, n.link +| 1);
    for (p.ids) |id| (try d.node(id)).link = next;
}

fn unlinkLayers(_: Allocator, d: *Document, p: Ids) doc.Error!void {
    for (p.ids) |id| (try d.node(id)).link = 0;
}

fn saveVersion(gpa: Allocator, d: *Document, p: Name) doc.Error!void {
    const looks = try gpa.alloc(doc.Version.Look, d.nodes.items.len);
    defer gpa.free(looks);
    for (looks, d.nodes.items) |*o, *n| o.* = .{
        .id = n.id,
        .visible = n.visible,
        .opacity = n.opacity,
        .fill = n.fill,
        .mode = n.mode,
        .through = n.through,
        .mask_enabled = n.mask_enabled,
        .style = n.style,
        .at = .{ n.x, n.y },
    };
    try d.keepVersion(gpa, .{ .name = p.name, .layers = looks });
}

/// Layers that are gone are skipped, and those that are newer stay as they are.
fn applyVersion(gpa: Allocator, d: *Document, p: Name) doc.Error!void {
    const v = &d.versions.items[d.version(p.name) orelse return error.NoSuchVersion];
    for (v.layers) |l| {
        const n = d.node(l.id) catch continue;
        n.visible = l.visible;
        n.opacity = l.opacity;
        n.fill = if (n.kind == .pixel or n.kind == .group and l.style != null) l.fill else 1;
        n.mode = l.mode;
        n.through = l.through and n.kind == .group;
        n.mask_enabled = l.mask_enabled;
        if (n.kind != .adjustment) dress(gpa, d, l.id, l.style) catch |e| {
            if (e != error.NoSuchPattern) return e;
            // Without its pattern, the rest of the look is still right.
            var rest = l.style.?;
            rest.pattern = null;
            try dress(gpa, d, l.id, rest);
        };
        if (l.at) |at| {
            n.x = at[0];
            n.y = at[1];
        }
    }
}

fn deleteVersion(gpa: Allocator, d: *Document, p: Name) doc.Error!void {
    var v = d.versions.orderedRemove(d.version(p.name) orelse return error.NoSuchVersion);
    v.deinit(gpa);
}

fn addLayer(gpa: Allocator, d: *Document, _: None) doc.Error!void {
    var buf: [32]u8 = undefined;
    _ = try d.add(gpa, .pixel, std.fmt.bufPrint(&buf, "{s} {d}", .{ doc.word("Layer"), d.next_id }) catch unreachable);
}

fn addAdjustment(gpa: Allocator, d: *Document, p: AddAdjustment) doc.Error!void {
    const a = try parseSettings(p.settings);
    if (a == .lookup) return error.InvalidParams; // needs a table
    const n = try d.add(gpa, .adjustment, switch (a) {
        .levels => doc.word("Levels"),
        .curves => doc.word("Curves"),
        .hue_saturation => doc.word("Hue and saturation"),
        .brightness_contrast => doc.word("Brightness and contrast"),
        .invert => doc.word("Invert"),
        .threshold => doc.word("Threshold"),
        .posterize => doc.word("Posterize"),
        .exposure => doc.word("Exposure"),
        .vibrance => doc.word("Vibrance"),
        .temperature => doc.word("Warmth and tint"),
        .photo_filter => doc.word("Photo filter"),
        .color_balance => doc.word("Color balance"),
        .black_white => doc.word("Black and white"),
        .channel_mixer => doc.word("Channel mixer"),
        .gradient_map => doc.word("Gradient map"),
        .lookup => unreachable,
    });
    n.adjustment = a;
    if (d.selection != null) try maskFromSelection(gpa, d, n);
}

const AddLookup = struct { name: []const u8 = "Color lookup", text: []const u8 };

/// Adds an adjustment from the text of a .cube file.
fn addLookup(gpa: Allocator, d: *Document, p: AddLookup) doc.Error!void {
    const l, var table = try lookup.parse(gpa, p.text);
    errdefer table.deinit(gpa);
    if (p.name.len == 0 or p.name.len > 255 or !std.unicode.utf8ValidateSlice(p.name)) return error.InvalidParams;
    const n = try d.add(gpa, .adjustment, p.name);
    n.adjustment = .{ .lookup = l };
    if (d.selection != null) try maskFromSelection(gpa, d, n);
    n.table = table;
}

const Automatic = struct { kind: enum { levels, contrast, color } };

/// Adds levels that stretch the visible, selected colors over the whole range: each channel by itself, or all
/// by the same amount. For `color`, the channels also get the same average.
fn addAutomatic(gpa: Allocator, d: *Document, p: Automatic) doc.Error!void {
    var counts: composite.Counts = @splat(@splat(0));
    const row = try gpa.alloc(u8, @intCast(d.w * 5));
    defer gpa.free(row);
    const px = row[0..@intCast(d.w * 4)];
    const chosen = row[px.len..];
    // About a million pixels are plenty.
    const step = @divFloor(d.w * d.h, 1 << 20) + 1;
    var y: i32 = 0;
    while (y < d.h) : (y += step) {
        const line: tile.Rect = .{ .x = 0, .y = y, .w = d.w, .h = 1 };
        if (d.selection) |*s| s.read(line, chosen) else @memset(chosen, 255);
        if (std.mem.allEqual(u8, chosen, 0)) continue;
        try composite.render(gpa, d, line, px);
        for (std.mem.bytesAsSlice([4]u8, px), chosen) |c, k| if (k >= 128) composite.tally(&counts, c);
    }
    var total: f64 = 0;
    for (counts[0]) |n| total += @floatFromInt(n);
    if (total == 0) return error.Empty;
    var tones: [3]adj.Tones = @splat(.{});
    var means: [3]f64 = @splat(0);
    for (&tones, &means, counts[0..3]) |*o, *mean, *channel| {
        // A thousandth on both sides may be cut off, so that single pixels do not decide.
        var lo: usize = 0;
        var hi: usize = 255;
        var sum: f64 = @floatFromInt(channel[0]);
        while (sum <= total / 1000) {
            lo += 1;
            sum += @floatFromInt(channel[lo]);
        }
        sum = @floatFromInt(channel[255]);
        while (sum <= total / 1000) {
            hi -= 1;
            sum += @floatFromInt(channel[hi]);
        }
        if (hi <= lo) continue;
        o.in_black = @floatFromInt(lo);
        o.in_white = @floatFromInt(hi);
        for (channel, 0..) |n, v| {
            const at = (@as(f64, @floatFromInt(v)) - o.in_black) / (o.in_white - o.in_black);
            mean.* += std.math.clamp(at, 0, 1) * @as(f64, @floatFromInt(n)) / total;
        }
    }
    var l: adj.Levels = .{};
    switch (p.kind) {
        .contrast => {
            l.in_black = @min(tones[0].in_black, tones[1].in_black, tones[2].in_black);
            l.in_white = @max(tones[0].in_white, tones[1].in_white, tones[2].in_white);
        },
        .levels => l.channels = tones,
        .color => {
            const middle = (means[0] + means[1] + means[2]) / 3;
            for (&tones, means, counts[0..3]) |*o, mean, *channel| {
                if (mean <= 0 or mean >= 1 or middle <= 0 or middle >= 1) continue;
                o.gamma = balance(channel, o.*, total, middle);
            }
            l.channels = tones;
        },
    }
    const n = try d.add(gpa, .adjustment, switch (p.kind) {
        .levels => doc.word("Automatic levels"),
        .contrast => doc.word("Automatic contrast"),
        .color => doc.word("Automatic color"),
    });
    n.adjustment = .{ .levels = l };
    if (d.selection != null) try maskFromSelection(gpa, d, n);
}

const MatchColors = struct { id: u32, from: u32 };

/// Adds curves to a layer that give its colors the average and the spread of another layer's.
fn matchColors(gpa: Allocator, d: *Document, p: MatchColors) doc.Error!void {
    if (p.id == p.from) return error.InvalidParams;
    try editable(d, p.id);
    if ((try d.node(p.id)).clip) return error.Clipped;
    const have = try colorsOf(try d.node(p.id));
    const want = try colorsOf(try d.node(p.from));
    var c: adj.Curves = .{};
    for (&c.channels, have, want) |*o, a, b| {
        // A steep line stands for a jump where there is no spread to stretch.
        const slope = std.math.clamp(if (a.spread > 0) b.spread / a.spread else 0, 0, 100);
        const at = struct {
            fn f(x: f64, m: @TypeOf(a, b), n: @TypeOf(a, b), k: f64) f32 {
                return @floatCast(std.math.clamp(n.mean + (x - m.mean) * k, 0, 255));
            }
        }.f;
        // The line ends where it reaches black or white.
        var lo: f64 = 0;
        var hi: f64 = 255;
        if (slope > 0) {
            lo = std.math.clamp(a.mean - b.mean / slope, 0, 254);
            hi = std.math.clamp(a.mean + (255 - b.mean) / slope, lo + 1, 255);
        }
        o.* = adj.Curve.of(&.{ .{ .x = @floatCast(lo), .y = at(lo, a, b, slope) }, .{ .x = @floatCast(hi), .y = at(hi, a, b, slope) } }).?;
    }
    d.active = p.id;
    const n = try d.add(gpa, .adjustment, doc.word("Matched colors"));
    n.adjustment = .{ .curves = c };
    n.clip = true;
    if (d.selection != null) try maskFromSelection(gpa, d, n);
}

const Spread = struct { mean: f64, spread: f64 };

/// The average and the standard deviation of each channel, where transparent pixels count less.
fn colorsOf(n: *const doc.Node) doc.Error![3]Spread {
    if (n.kind != .pixel) return error.NotPaintable;
    var total: u64 = 0;
    var sum: [3]u64 = @splat(0);
    var square: [3]u64 = @splat(0);
    var it = n.shown().tiles.valueIterator();
    while (it.next()) |t| for (std.mem.bytesAsSlice([4]u8, t.*.data)) |q| {
        total += q[3];
        for (0..3) |i| {
            sum[i] += @as(u64, q[i]) * q[3];
            square[i] += @as(u64, q[i]) * q[i] * q[3];
        }
    };
    if (total == 0) return error.Empty;
    const w: f64 = @floatFromInt(total);
    var out: [3]Spread = undefined;
    for (&out, sum, square) |*o, a, b| {
        const mean = @as(f64, @floatFromInt(a)) / w;
        o.* = .{ .mean = mean, .spread = @sqrt(@max(0, @as(f64, @floatFromInt(b)) / w - mean * mean)) };
    }
    return out;
}

/// The midtones setting that gives a channel this average, in 0..1.
fn balance(channel: *const [256]u32, tones: adj.Tones, total: f64, want: f64) f32 {
    var lo: f64 = 0.1;
    var hi: f64 = 10;
    for (0..30) |_| {
        const g = @sqrt(lo * hi);
        var mean: f64 = 0;
        for (channel, 0..) |n, v| {
            const at = std.math.clamp((@as(f64, @floatFromInt(v)) - tones.in_black) / (tones.in_white - tones.in_black), 0, 1);
            mean += std.math.pow(f64, at, 1 / g) * @as(f64, @floatFromInt(n)) / total;
        }
        if (mean < want) lo = g else hi = g;
    }
    return @floatCast(std.math.clamp(@sqrt(lo * hi), 0.1, 10));
}

fn setAdjustment(_: Allocator, d: *Document, p: SetAdjustment) doc.Error!void {
    const n = try d.node(p.id);
    if (n.kind != .adjustment) return error.InvalidParams;
    if (n.locked) return error.LayerLocked;
    const a = try parseSettings(p.settings);
    // A table comes from a file, and belongs to its layer.
    if (a == .lookup or n.table != null) return error.InvalidParams;
    n.adjustment = a;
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
    if (p.label) |v| n.label = v;
    if (p.lock_alpha) |v| n.lock_alpha = v;
    if (p.lock_pixels) |v| n.lock_pixels = v;
    if (p.lock_position) |v| n.lock_position = v;
    if (p.delay) |v| {
        if (v > doc.max_delay) return error.InvalidParams;
        n.delay = v;
    }
    if (p.opacity) |v| {
        if (!(v >= 0 and v <= 1)) return error.InvalidParams;
        n.opacity = v;
    }
    if (p.fill) |v| {
        // A group has it only with effects.
        if (!(v >= 0 and v <= 1) or v != 1 and n.kind != .pixel and n.style == null) return error.InvalidParams;
        n.fill = v;
    }
    if (p.mode) |v| {
        n.mode = v;
        n.through = false;
    }
    if (p.through) |v| {
        if (n.kind != .group or (v and p.mode != null and p.mode != .normal) or v and n.style != null) return error.InvalidParams;
        n.through = v;
        if (v) n.mode = .normal;
    }
    if (p.clip) |v| {
        n.clip = v;
        if (v and d.base(try d.index(p.id)) == null) return error.NothingBelow;
    }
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
    d.remove(gpa, p.id);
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
    const joins = if (d.above(at)) |i| d.base(i) != null else false;
    for (ids.items) |pair| {
        var c = try (try d.node(pair[0])).clone(gpa);
        c.id = pair[1];
        c.link = 0;
        for (ids.items) |q| if (q[0] == c.parent) {
            c.parent = q[1];
        };
        if (pair[0] == p.id) {
            d.active = c.id;
            c.clip = c.clip or joins;
        }
        d.nodes.insertAssumeCapacity(pos, c);
        pos += 1;
    }
}

/// The group takes the place of `id`, and the others in `also` move into it.
fn groupLayer(gpa: Allocator, d: *Document, p: Group) doc.Error!void {
    try editable(d, p.id);
    for (p.also) |id| {
        try editable(d, id);
        if (d.inside(id, p.id) or d.inside(p.id, id)) return error.InvalidParams;
    }
    d.active = p.id;
    const g = try d.add(gpa, .group, doc.word("Group"));
    // The group takes the layer's place among those clipped to each other.
    const n = try d.node(p.id);
    g.clip = n.clip;
    // So grouping does not change the image.
    g.through = true;
    n.clip = false;
    n.parent = g.id;
    const id = g.id;
    for (p.also) |other| {
        const m = try d.node(other);
        m.parent = id;
        m.clip = false;
    }
    for (d.nodes.items) |m| if (d.depth(m.id) > doc.max_depth) return error.TooLarge;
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

fn moveLayer(gpa: Allocator, d: *Document, p: MoveBy) doc.Error!void {
    const ids = try movable(gpa, d, p.id, p.also);
    defer gpa.free(ids);
    for (ids) |id| try shift(d, id, p.dx, p.dy);
}

fn shift(d: *Document, id: u32, dx: i32, dy: i32) doc.Error!void {
    const limit = 1 << 20;
    if (@abs(@as(i64, dx)) > limit or @abs(@as(i64, dy)) > limit) return error.InvalidParams;
    for (d.nodes.items) |*n| if (d.inside(n.id, id)) {
        const x = n.x + dx;
        const y = n.y + dy;
        if (@abs(x) > limit or @abs(y) > limit) return error.InvalidParams;
        n.x = x;
        n.y = y;
    };
}

fn transformLayer(gpa: Allocator, d: *Document, p: Transform) doc.Error!Work {
    const ids = try movable(gpa, d, p.id, p.also);
    defer gpa.free(ids);
    for ([2]f64{ p.scale_x, p.scale_y }) |v| if (!(@abs(v) >= 0.001 and @abs(v) <= 1000)) return error.InvalidParams;
    if (!(@abs(p.rotate) <= 360 and @abs(p.dx) <= 1 << 20 and @abs(p.dy) <= 1 << 20)) return error.InvalidParams;
    const r = around(d, ids) orelse return .none;
    const cx = @as(f64, @floatFromInt(r.x)) + @as(f64, @floatFromInt(r.w)) / 2;
    const cy = @as(f64, @floatFromInt(r.y)) + @as(f64, @floatFromInt(r.h)) / 2;
    const m: transform.Matrix = .around(cx, cy, p.scale_x, p.scale_y, p.rotate);
    return .{ .warp = try .init(gpa, d, ids, .{ .matrix = m.then(.{ .e = p.dx, .f = p.dy }) }) };
}

/// The box around several layers.
fn around(d: *const Document, ids: []const u32) ?tile.Rect {
    var all: ?tile.Rect = null;
    for (ids) |id| if (transform.extent(d, id)) |e| {
        all = if (all) |a| filter.unite(a, e) else e;
    };
    return all;
}

fn distortLayer(gpa: Allocator, d: *Document, p: Distort) doc.Error!Work {
    const ids = try movable(gpa, d, p.id, p.also);
    defer gpa.free(ids);
    const r = around(d, ids) orelse return error.Empty;
    return .{ .warp = try .init(gpa, d, ids, try reshape.distortion(r, p.corners)) };
}

fn warpLayer(gpa: Allocator, d: *Document, p: WarpBy) doc.Error!Work {
    const ids = try movable(gpa, d, p.id, p.also);
    defer gpa.free(ids);
    const r = around(d, ids) orelse return error.Empty;
    return .{ .warp = try .init(gpa, d, ids, try reshape.mesh(gpa, r, p.columns, p.rows, p.points)) };
}

/// What is selected keeps its shape.
fn scaleContent(gpa: Allocator, d: *Document, p: ScaleContent) doc.Error!Work {
    try canMove(d, p.id);
    _ = try paint.target(d, p.id, .pixels);
    return .{ .carve = try .init(gpa, d, p.id, p.width, p.height) };
}

/// Puts the selected part of a layer into a new one above it, as it shows through the layer's mask.
fn copySelection(gpa: Allocator, d: *Document, p: CopySelection) doc.Error!void {
    const s = if (d.selection) |*v| v else return error.NoSelection;
    if (p.cut) _ = try paint.target(d, p.id, .pixels);
    const n = try d.node(p.id);
    if (p.cut and n.lock_alpha) return error.AlphaLocked;
    if (n.kind != .pixel) return error.NotPaintable;
    var out: tile.Plane = .{ .bpp = 4, .deep = d.deep };
    errdefer out.deinit(gpa);
    const area = tile.size * tile.size;
    const buf = try gpa.create(struct { px: [area * 4]u16, sel: [area]u8, mask: [area]u16 });
    defer gpa.destroy(buf);
    const mask = if (n.mask_enabled) (if (n.mask) |*m| m else null) else null;
    // Cutting replaces tiles, so their places are listed first.
    var keys: std.ArrayList(tile.Key) = .empty;
    defer keys.deinit(gpa);
    try keys.ensureTotalCapacity(gpa, n.pixels.tiles.count() + n.shown().tiles.count());
    var it = n.shown().tiles.keyIterator();
    while (it.next()) |key| keys.appendAssumeCapacity(key.*);
    it = n.pixels.tiles.keyIterator();
    while (it.next()) |key| if (!n.shown().tiles.contains(key.*)) keys.appendAssumeCapacity(key.*);
    for (keys.items) |key| {
        const r: tile.Rect = .{ .x = key.x * tile.size, .y = key.y * tile.size, .w = tile.size, .h = tile.size };
        s.read(.{ .x = r.x + n.x, .y = r.y + n.y, .w = r.w, .h = r.h }, &buf.sel);
        if (std.mem.allEqual(u8, &buf.sel, 0)) continue;
        n.shown().readWide(r, &buf.px);
        if (mask) |m| m.readWide(r, &buf.mask) else @memset(&buf.mask, 65535);
        var any = false;
        for (buf.sel, buf.mask, 0..) |v, m, i| {
            const a = &buf.px[i * 4 + 3];
            a.* = @intCast((@as(u64, a.*) * v * m + 255 * 65535 / 2) / (255 * 65535));
            // Without 16 bits, the lowest values become nothing.
            if (!d.deep) a.* = tile.widen(tile.narrow(a.*));
            if (a.* == 0) buf.px[i * 4 ..][0..4].* = @splat(0) else any = true;
        }
        if (any) try out.writeWide(gpa, r, &buf.px);
        if (!p.cut or !n.pixels.tiles.contains(key)) continue;
        const t = try n.pixels.writable(gpa, key);
        if (d.deep) try t.deepen(gpa);
        for (buf.sel, 0..) |v, i| {
            if (v == 0) continue;
            t.set(i * 4 + 3, @intCast((@as(u32, t.wide(i * 4 + 3)) * (255 - v) + 127) / 255));
        }
    }
    if (out.tiles.count() == 0) return error.Empty;
    if (p.cut) n.pixels.trim(gpa);
    const from = n.*;
    d.active = p.id;
    const c = try d.add(gpa, .pixel, from.name);
    c.pixels = out;
    c.x = from.x;
    c.y = from.y;
    c.opacity = from.opacity;
    c.fill = from.fill;
    c.mode = from.mode;
    c.clip = c.clip or from.clip;
}

fn clearPixels(gpa: Allocator, d: *Document, p: Id) doc.Error!Work {
    return .{ .fill = try .init(gpa, d, .{ .layer = p.id, .erase = true }, null, null) };
}

/// Adds a layer drawn from a description. `x` and `y` are where its origin goes.
fn addSource(gpa: Allocator, d: *Document, name: []const u8, x: f64, y: f64, what: @FieldType(source.Source, "what")) doc.Error!void {
    const s: source.Source = .{ .matrix = .{ .e = x, .f = y }, .what = what };
    var px = try source.renderAs(gpa, s, d.deep);
    errdefer px.deinit(gpa);
    var owned = try s.clone(gpa);
    errdefer owned.deinit(gpa);
    const n = try d.add(gpa, .pixel, name);
    n.pixels = px;
    n.source = owned;
}

fn setSource(gpa: Allocator, d: *Document, id: u32, what: @FieldType(source.Source, "what")) doc.Error!void {
    try editable(d, id);
    const old = (try d.node(id)).source orelse return error.InvalidParams;
    if (std.meta.activeTag(old.what) != std.meta.activeTag(what)) return error.InvalidParams;
    try replaceSource(gpa, d, id, what);
}

fn replaceSource(gpa: Allocator, d: *Document, id: u32, what: @FieldType(source.Source, "what")) doc.Error!void {
    const n = try d.node(id);
    const old = &n.source.?;
    const s: source.Source = .{ .matrix = old.matrix, .what = what };
    var px = try source.renderAs(gpa, s, d.deep);
    errdefer px.deinit(gpa);
    const owned = try s.clone(gpa);
    old.deinit(gpa);
    old.* = owned;
    n.pixels.deinit(gpa);
    n.pixels = px;
}

/// Covers the canvas, or shows in the selection only.
fn addFill(gpa: Allocator, d: *Document, p: AddFill) doc.Error!void {
    const n = try d.add(gpa, .pixel, switch (p.fill.kind) {
        .solid => doc.word("Color fill"),
        .gradient => doc.word("Gradient fill"),
        .pattern => doc.word("Pattern fill"),
    });
    try putFill(gpa, n, .{}, p.fill, p.pattern);
    if (d.selection != null) try maskFromSelection(gpa, d, n);
}

fn setFill(gpa: Allocator, d: *Document, p: SetFill) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    const old = n.source orelse return error.InvalidParams;
    if (old.what != .cover) return error.InvalidParams;
    try putFill(gpa, n, old.matrix, p.fill, p.pattern);
}

fn putFill(gpa: Allocator, n: *doc.Node, matrix: transform.Matrix, fill_: source.Cover, pattern: u32) doc.Error!void {
    var c = fill_;
    c.size = .{ 0, 0 };
    if (c.kind == .pattern) {
        if (pattern != 0) {
            const t = tips.pattern(pattern) orelse return error.InvalidParams;
            var table: tile.Plane = .{ .bpp = 4 };
            errdefer table.deinit(gpa);
            try table.write(gpa, .{ .x = 0, .y = 0, .w = t.w, .h = t.h }, t.data);
            if (n.table) |*old| old.deinit(gpa);
            n.table = table;
            c.size = .{ @intCast(t.w), @intCast(t.h) };
            // The same size can hold other pixels.
            n.covered = null;
        } else if (n.table != null) c.size = n.source.?.what.cover.size else return error.InvalidParams;
    } else if (n.table) |*old| {
        old.deinit(gpa);
        n.table = null;
    }
    const s: source.Source = .{ .matrix = matrix, .what = .{ .cover = c } };
    if (!s.valid()) return error.InvalidParams;
    n.source = s;
}

fn addShape(gpa: Allocator, d: *Document, p: AddShape) doc.Error!void {
    try addSource(gpa, d, switch (p.shape.kind) {
        .rectangle => doc.word("Box"),
        .ellipse => doc.word("Oval"),
        .line => doc.word("Line"),
        .polygon => doc.word("Polygon"),
        .star => doc.word("Star"),
        .arrow => doc.word("Arrow"),
        .path => doc.word("Path"),
    }, p.x, p.y, .{ .shape = p.shape });
}

fn setShape(gpa: Allocator, d: *Document, p: SetShape) doc.Error!void {
    try setSource(gpa, d, p.id, .{ .shape = p.shape });
}

/// The same shape with points that can be moved.
fn toPath(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    var shape = try shapeOf(d, p.id);
    if (shape.kind == .path) return error.InvalidParams;
    const outlines = try shape.points(gpa);
    defer vector.free(gpa, outlines);
    if (shape.kind == .arrow) {
        shape.fill = shape.stroke;
        shape.stroke = null;
    }
    shape.kind = .path;
    shape.outlines = outlines;
    try setSource(gpa, d, p.id, .{ .shape = shape });
}

fn shapeOf(d: *const Document, id: u32) doc.Error!source.Shape {
    const s = (try d.node(id)).source orelse return error.InvalidParams;
    return if (s.what == .shape) s.what.shape else error.InvalidParams;
}

/// The outlines of a layer's shape on the canvas.
fn placed(gpa: Allocator, d: *const Document, id: u32) doc.Error![]const vector.Outline {
    const n = try d.node(id);
    const own = try (try shapeOf(d, id)).points(gpa);
    defer vector.free(gpa, own);
    return vector.mapped(gpa, own, n.source.?.matrix.then(.{ .e = @floatFromInt(n.x), .f = @floatFromInt(n.y) }));
}

/// The first shape keeps its colors. The others become outlines of it, and can still be changed there.
fn combineShapes(gpa: Allocator, d: *Document, p: CombineShapes) doc.Error!void {
    if (p.also.len == 0 or p.op == .same) return error.InvalidParams;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var shape = try shapeOf(d, p.id);
    const n = try d.node(p.id);
    const back = n.source.?.matrix.then(.{ .e = @floatFromInt(n.x), .f = @floatFromInt(n.y) }).inverse() orelse return error.InvalidParams;
    var all: std.ArrayList(vector.Outline) = .empty;
    try all.appendSlice(arena, try shape.points(arena));
    for (p.also, 0..) |id, i| {
        try editable(d, id);
        for (p.also[0..i]) |o| if (o == id) return error.InvalidParams;
        if (id == p.id) return error.InvalidParams;
        var more = try vector.mapped(arena, try placed(arena, d, id), back);
        // What was combined before is kept only as its result, unless everything is joined anyway.
        const joined = for (more[1..]) |o| {
            if (o.op != .same and !(o.op == .add and p.op == .add)) break false;
        } else true;
        if (!joined) {
            var lines: vector.Lines = try .init(arena, more, 1);
            const result = try lines.result();
            const plain = try arena.alloc(vector.Outline, result.len);
            for (plain, result) |*o, l| {
                const nodes = try arena.alloc(vector.Node, l.points.len);
                for (nodes, l.points) |*q, v| q.* = vector.corner(v[0], v[1]);
                o.* = .{ .op = .same, .nodes = nodes };
            }
            more = plain;
        }
        for (more, 0..) |o, j| {
            var c = o;
            if (j == 0) c.op = p.op;
            try all.append(arena, c);
        }
    }
    for (all.items) |*o| {
        if (!o.closed) return error.OpenPath;
    }
    if (shape.kind == .arrow) {
        shape.fill = shape.stroke;
        shape.stroke = null;
    }
    shape.kind = .path;
    shape.outlines = all.items;
    try setSource(gpa, d, p.id, .{ .shape = shape });
    for (p.also) |id| d.remove(gpa, id);
    d.active = p.id;
}

fn addText(gpa: Allocator, d: *Document, p: AddText) doc.Error!void {
    try addSource(gpa, d, doc.word("Text"), p.x, p.y, .{ .text = p.text });
}

fn setText(gpa: Allocator, d: *Document, p: SetText) doc.Error!void {
    try setSource(gpa, d, p.id, .{ .text = p.text });
}

fn textOf(d: *const Document, id: u32) doc.Error!source.Text {
    const s = (try d.node(id)).source orelse return error.InvalidParams;
    return if (s.what == .text) s.what.text else error.InvalidParams;
}

fn textToShape(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const text = try textOf(d, p.id);
    const all = try letters.layout(gpa, text);
    defer gpa.free(all);
    // A shape has one fill.
    const color = for (all) |l| {
        if (!l.space) break l.color;
    } else return error.NoLetters;
    for (all) |l| if (!l.space and !std.meta.eql(l.color, color)) return error.ManyColors;
    const outlines = try letters.outlines(gpa, all);
    defer vector.free(gpa, outlines);
    if (outlines.len == 0) return error.NoLetters;
    var count: usize = 0;
    for (outlines) |o| count += o.nodes.len;
    if (count > vector.max_nodes) return error.LongText;
    try replaceSource(gpa, d, p.id, .{ .shape = .{ .kind = .path, .fill = color, .outlines = outlines } });
}

/// The letters stand on a copy of the shape's first outline, where that is on the canvas.
fn textOnPath(gpa: Allocator, d: *Document, p: TextOnPath) doc.Error!void {
    try editable(d, p.id);
    var text = try textOf(d, p.id);
    const n = try d.node(p.id);
    const back = n.source.?.matrix.then(.{ .e = @floatFromInt(n.x), .f = @floatFromInt(n.y) }).inverse() orelse return error.InvalidParams;
    const all = try placed(gpa, d, p.shape);
    defer vector.free(gpa, all);
    if (all.len == 0) return error.InvalidParams;
    const path = try vector.mapped(gpa, all[0..1], back);
    defer vector.free(gpa, path);
    @constCast(&path[0]).op = .add;
    text.path = path;
    try setSource(gpa, d, p.id, .{ .text = text });
}

fn rasterize(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.source) |*s| s.deinit(gpa) else return error.InvalidParams;
    n.source = null;
    n.covered = null;
    if (n.table) |*p_| p_.deinit(gpa);
    n.table = null;
}

fn setStyle(gpa: Allocator, d: *Document, p: SetStyle) doc.Error!void {
    try editable(d, p.id);
    try dress(gpa, d, p.id, p.style);
}

/// Gives a layer a style, with the pixels of its pattern, which another layer or the loaded patterns can have.
fn dress(gpa: Allocator, d: *Document, id: u32, style_: ?style.Style) doc.Error!void {
    const n = try d.node(id);
    if (n.kind == .adjustment) return error.InvalidParams;
    var s = style_;
    var texture: ?tile.Plane = null;
    errdefer if (texture) |*p| p.deinit(gpa);
    if (s) |*v| if (v.pattern) |*want| {
        for (d.nodes.items) |*o| {
            const has = if (o.style) |q| q.pattern orelse continue else continue;
            if (has.id != want.id) continue;
            want.size = has.size;
            texture = try o.texture.?.clone(gpa);
            break;
        }
        if (texture == null) {
            const t = tips.pattern(want.id) orelse return error.NoSuchPattern;
            texture = .{ .bpp = 4 };
            try texture.?.write(gpa, .{ .x = 0, .y = 0, .w = t.w, .h = t.h }, t.data);
            want.size = .{ @intCast(t.w), @intCast(t.h) };
        }
    };
    if (s) |v| if (!v.valid()) return error.InvalidParams;
    n.style = s;
    if (n.kind == .group) {
        // Effects are drawn from what is in the group as one picture.
        if (s != null) n.through = false else n.fill = 1;
    }
    if (n.texture) |*old| old.deinit(gpa);
    n.texture = texture;
}

/// The fill opacity belongs to the look as well.
fn copyStyle(gpa: Allocator, d: *Document, p: CopyStyle) doc.Error!void {
    const from = (try d.node(p.from)).*;
    if (from.kind == .adjustment) return error.InvalidParams;
    for (p.ids) |id| {
        try editable(d, id);
        try dress(gpa, d, id, from.style);
        const n = try d.node(id);
        if (n.kind == .pixel or n.style != null) n.fill = from.fill;
    }
}

fn setFilters(gpa: Allocator, d: *Document, p: SetFilters) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.kind != .pixel) return error.NotPaintable;
    if (p.filters.len > kept.max) return error.TooManyFilters;
    for (p.filters) |k| if (!k.filter.valid()) return error.InvalidParams;
    const first = n.filters.len == 0;
    const now = try gpa.dupe(kept.Kept, p.filters);
    gpa.free(n.filters);
    n.filters = now;
    if (now.len == 0) return n.clearFilters(gpa);
    // Like a filter that is applied at once, the first one stays inside the selection.
    if (first and d.selection != null) n.filter_mask = try selectionMask(gpa, d, n);
}

fn addFilter(gpa: Allocator, d: *Document, p: AddFilter) doc.Error!void {
    var all: [kept.max]kept.Kept = undefined;
    const have = (try d.node(p.id)).filters;
    if (have.len == all.len) return error.TooManyFilters;
    @memcpy(all[0..have.len], have);
    all[have.len] = .{ .filter = p.filter };
    try setFilters(gpa, d, .{ .id = p.id, .filters = all[0 .. have.len + 1] });
}

/// Puts what the filters show in place of the pixels.
fn applyFilters(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    const px = try paint.target(d, p.id, .pixels);
    const n = try d.node(p.id);
    if (n.filters.len == 0) return error.InvalidParams;
    const now = try n.shown().clone(gpa);
    px.deinit(gpa);
    px.* = now;
    n.clearFilters(gpa);
}

fn addFilterMask(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.filters.len == 0 or n.filter_mask != null) return error.InvalidParams;
    n.filter_mask = try selectionMask(gpa, d, n);
}

fn deleteFilterMask(gpa: Allocator, d: *Document, p: Id) doc.Error!void {
    try editable(d, p.id);
    const n = try d.node(p.id);
    if (n.filter_mask) |*m| m.deinit(gpa) else return error.NoMask;
    n.filter_mask = null;
}

fn maskFromSelection(gpa: Allocator, d: *Document, n: *doc.Node) !void {
    const m = try selectionMask(gpa, d, n);
    if (n.mask) |*old| old.deinit(gpa);
    n.mask = m;
    n.mask_enabled = true;
}

/// White where the document is selected, or everywhere without a selection.
fn selectionMask(gpa: Allocator, d: *const Document, n: *const doc.Node) !tile.Plane {
    // Masks share their layer's offset, so the selection is shifted into layer coordinates.
    var m: tile.Plane = .{ .bpp = 1, .fill = if (d.selection == null) 255 else 0, .deep = d.deep };
    errdefer m.deinit(gpa);
    if (d.selection != null) {
        const buf = try select.dense(gpa, d);
        defer gpa.free(buf);
        try m.write(gpa, .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h }, buf);
        m.trim(gpa);
    }
    return m;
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

fn stroke(gpa: Allocator, d: *Document, p: StrokeParams, o: *Open) doc.Error!void {
    var s = try paint.Stroke.begin(gpa, d, p.brush, try o.past(p.brush));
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

fn selectFromLayer(gpa: Allocator, d: *Document, p: FromLayer) doc.Error!void {
    const n = try d.node(p.id);
    const from = switch (p.from) {
        .pixels => n.shown(),
        .mask => if (n.mask) |*m| m else return error.NoMask,
        .filter_mask => if (n.filter_mask) |*m| m else return error.NoMask,
        .selection => return error.InvalidParams,
    };
    if (p.from == .pixels and n.kind != .pixel) return error.NotPaintable;
    const w: usize = @intCast(d.w);
    const buf = try gpa.alloc(u8, w * @as(usize, @intCast(d.h)));
    defer gpa.free(buf);
    const row = try gpa.alloc(u8, w * from.bpp);
    defer gpa.free(row);
    for (0..@intCast(d.h)) |y| {
        from.read(.{ .x = -n.x, .y = @as(i32, @intCast(y)) - n.y, .w = d.w, .h = 1 }, row);
        for (buf[y * w ..][0..w], 0..) |*o, x| o.* = if (from.bpp == 1) row[x] else row[x * 4 + 3];
    }
    try select.combine(gpa, d, buf, p.combine);
}

fn growSelection(gpa: Allocator, d: *Document, p: Radius) doc.Error!void {
    try resizeSelection(gpa, d, p.radius, 0);
}

fn shrinkSelection(gpa: Allocator, d: *Document, p: Radius) doc.Error!void {
    try resizeSelection(gpa, d, 0, p.radius);
}

fn resizeSelection(gpa: Allocator, d: *Document, outward: f32, inward: f32) doc.Error!void {
    if (d.selection == null) return error.NoSelection;
    if (!(@max(outward, inward) >= 0.5 and @max(outward, inward) <= 500)) return error.InvalidParams;
    const buf = try select.dense(gpa, d);
    defer gpa.free(buf);
    try select.offset(gpa, d, buf, if (outward > 0) outward else -inward);
    try select.set(gpa, d, buf);
}

/// Half of the band lies on each side of the edge.
fn selectBorder(gpa: Allocator, d: *Document, p: Border) doc.Error!void {
    if (d.selection == null) return error.NoSelection;
    if (!(p.width >= 1 and p.width <= 500)) return error.InvalidParams;
    const inner = try select.dense(gpa, d);
    defer gpa.free(inner);
    const outer = try gpa.dupe(u8, inner);
    defer gpa.free(outer);
    try select.offset(gpa, d, inner, -p.width / 2);
    try select.offset(gpa, d, outer, p.width / 2);
    for (outer, inner) |*o, i| o.* = @min(o.*, 255 - i);
    try select.set(gpa, d, outer);
}

fn featherSelection(gpa: Allocator, d: *Document, p: Radius) doc.Error!void {
    if (!(p.radius >= 0.5 and p.radius <= 500)) return error.InvalidParams;
    try select.feather(gpa, d, p.radius);
}
