//! WebAssembly interface, which the server also calls natively.
const std = @import("std");
const heap = @import("heap.zig");
const tile = @import("tile.zig");
const doc = @import("document.zig");
const Document = doc.Document;
const commands = @import("commands.zig");
const composite = @import("composite.zig");
const font = @import("font.zig");
const tips = @import("tips.zig");
const find = @import("find.zig");
const format = @import("format.zig");
const jobs = @import("jobs.zig");
const paint = @import("paint.zig");
const probe = @import("probe.zig");
const psd = @import("psd.zig");
const svg = @import("svg.zig");
const gif = @import("gif.zig");
const exif = @import("exif.zig");
const tiff = @import("tiff.zig");
const color = @import("color.zig");
const png = @import("png.zig");
const source = @import("source.zig");
const transform = @import("transform.zig");
const Style = @import("style.zig").Style;
const Kept = @import("kept.zig").Kept;
const Mode = @import("blend.zig").Mode;
const Session = @import("session.zig").Session;

const builtin = @import("builtin");
const in_browser = builtin.target.cpu.arch.isWasm();
var memory: heap.Heap(heap.Wasm) = .{};
const gpa = if (in_browser) memory.allocator() else if (builtin.is_test) std.testing.allocator else std.heap.smp_allocator;
var session: Session = .{ .gpa = gpa };
var result: []u8 = &.{};

/// Keeps a part of the memory back while something is changed, opened or exported, so that saving still works
/// after that did not fit. Ends with `spend`.
fn spare() void {
    if (!in_browser) return;
    // Results are only valid until the next call, and a large one could lie where the reserve has to be.
    setResult(&.{});
    memory.hold();
}

fn spend() void {
    if (in_browser) memory.release();
}

/// Sets the most memory that the engine takes, in pages of 64 KB. Returns how many it has now.
export fn ws_limit(pages: u32) u32 {
    if (!in_browser) return 0;
    if (pages > 0) memory.limit = @min(pages, heap.max_pages);
    return heap.Wasm.pages();
}

fn setResult(bytes: []u8) void {
    gpa.free(result);
    result = bytes;
}

var words_memory: std.heap.ArenaAllocator = .init(gpa);

fn setWords(bytes: []const u8) doc.Error!void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const v = std.json.parseFromSliceLeaky(std.json.ArrayHashMap([]const u8), arena.allocator(), bytes, .{ .allocate = .alloc_always }) catch return error.InvalidParams;
    words_memory.deinit();
    words_memory = arena;
    doc.words = v.map;
}

/// Sets how new layers are called in the language of the interface, as JSON with the English name first.
export fn ws_words(ptr: ?[*]const u8, len: usize) u32 {
    return finish(setWords(slice(ptr, len)));
}

/// Closes every document. For tests.
pub fn reset() void {
    for (0..running.len) |i| ws_job_cancel(@intCast(i));
    font.clear(gpa);
    tips.clear(gpa);
    session.deinit();
    session = .{ .gpa = gpa };
    setResult(&.{});
    doc.words = .empty;
    words_memory.deinit();
    words_memory = .init(gpa);
}

fn message(e: doc.Error) []const u8 {
    return switch (e) {
        error.OutOfMemory => "There is not enough memory for this. Nothing was changed. Close other documents or clear the undo history to make room.",
        error.TooLarge => "This is too large. The limit is 16384 pixels per side and 100 megapixels in total.",
        error.NoDocument => "No document is open.",
        error.NoSuchLayer => "Choose a layer first.",
        error.NotPaintable => "This kind of layer has no pixels to change. Choose a pixel layer, or its mask.",
        error.LayerHidden => "This layer is hidden. Show it before changing it.",
        error.LayerLocked => "This layer is locked. Unlock it before changing it.",
        error.InvalidParams => "That value is not allowed here.",
        error.UnknownCommand => "This command does not exist.",
        error.NoSelection => "Select an area first.",
        error.NoMask => "This layer has no mask.",
        error.NothingToUndo => "There is nothing to undo.",
        error.NothingToRedo => "There is nothing to redo.",
        error.BadFile => "This file is damaged or incomplete.",
        error.Unsupported => "This kind of file is not supported.",
        error.Generated => "This layer is drawn from a shape, text or fill. Turn it into pixels before changing them.",
        error.NoFont => "This text uses a font that is not loaded. Add the font, or turn the text into pixels.",
        error.NothingBelow => "There is no layer below that this works with.",
        error.Empty => "Nothing of this layer is inside the selected area.",
        error.Clipped => "This layer is clipped to the one below. Release it first.",
        error.TooManyFilters => "A layer can keep 16 filters. Apply them first, or delete one.",
        error.NotThen => "This layer was not there at that time, or the canvas had another size.",
        error.TooManySaved => "A document can keep 64 selections. Delete one first.",
        error.NoSuchSelection => "There is no saved selection with that name.",
        error.NoSubject => "No clear subject stands out from the background here. Try the Quick select or Similar tool.",
        error.PixelsLocked => "The pixels of this layer are locked. Unlock them before changing it.",
        error.AlphaLocked => "The transparency of this layer is locked, so nothing can be erased.",
        error.PositionLocked => "The position of this layer is locked. Unlock it before moving it.",
        error.TooManyVersions => "A document can keep 64 versions. Delete one first.",
        error.NoSuchVersion => "There is no version with that name.",
        error.NoSuchPattern => "This pattern is not available any more. Choose another one.",
        error.OpenPath => "Only shapes with a closed outline can be combined.",
        error.NoLetters => "This text has no letters to draw.",
        error.ManyColors => "A shape has one color. Give all letters the same color first.",
        error.LongText => "This text is too long to become one shape. Split it into several texts first.",
        error.NothingShown => "This shows nothing, so there is no file to make.",
        error.Busy => "Finish the current stroke first.",
        error.Working => "Another change is still being made. Wait for it, or cancel it.",
    };
}

fn finish(r: doc.Error!void) u32 {
    r catch |e| {
        setResult(std.fmt.allocPrint(gpa, "{{\"error\":\"{s}\",\"message\":\"{s}\"}}", .{ @errorName(e), message(e) }) catch &.{});
        return 1;
    };
    return 0;
}

fn slice(ptr: ?[*]const u8, len: usize) []const u8 {
    return if (len == 0) "" else ptr.?[0..len];
}

export fn ws_abi_version() u32 {
    return 17;
}
export fn ws_alloc(len: usize) ?[*]u8 {
    spare();
    defer spend();
    return (gpa.alloc(u8, len) catch return null).ptr;
}
export fn ws_free(ptr: [*]u8, len: usize) void {
    gpa.free(ptr[0..len]);
}
pub export fn ws_result_ptr() [*]const u8 {
    return result.ptr;
}
pub export fn ws_result_len() usize {
    return result.len;
}

pub export fn ws_command(ptr: ?[*]const u8, len: usize) u32 {
    spare();
    defer spend();
    return finish(commands.run(&session, slice(ptr, len)));
}

/// Starts a command that is made in steps. Returns 0 when it is finished already, 1 after an error, 2 when there is more.
export fn ws_change_start(ptr: ?[*]const u8, len: usize) u32 {
    spare();
    defer spend();
    const more = commands.start(&session, slice(ptr, len)) catch |e| return finish(e);
    return if (more) 2 else 0;
}

/// Does a few milliseconds of work, with the same results as `ws_change_start`. An error ends the change.
export fn ws_change_step() u32 {
    spare();
    defer spend();
    const done = session.stepChange() catch |e| return finish(e);
    return if (done) 0 else 2;
}

export fn ws_change_progress() f64 {
    return if (session.change) |*c| c.progress() else 1;
}

/// Ends the change in progress, if there is one. The document stays as it was.
export fn ws_change_cancel() void {
    session.cancelChange();
}

fn json(v: anytype) doc.Error!void {
    setResult(try std.json.Stringify.valueAlloc(gpa, v, .{}));
}

pub export fn ws_commands() u32 {
    return finish(json(commands.list));
}

const LayerState = struct {
    id: u32,
    parent: u32,
    kind: doc.Kind,
    name: []const u8,
    visible: bool,
    locked: bool,
    opacity: f32,
    fill: f32,
    mode: Mode,
    clip: bool,
    through: bool,
    x: i32,
    y: i32,
    mask: bool,
    mask_fill: u8,
    mask_enabled: bool,
    label: doc.Label,
    lock_alpha: bool,
    lock_pixels: bool,
    lock_position: bool,
    link: u32,
    delay: u32,
    adjustment: ?commands.Settings,
    shape: ?source.Shape,
    text: ?source.Text,
    /// From the coordinates of a shape to those of its layer.
    matrix: ?transform.Matrix,
    cover: ?source.Cover,
    style: ?Style,
    /// The modes of the planes of effects behind the pixels, and whether effects on the pixels replace them.
    behind: []const Mode,
    face: bool,
    /// Whether a group is drawn as one picture, which effects need.
    flat: bool,
    filters: []const Kept,
    /// Whether the plane of filtered pixels is there.
    filtered: bool,
    filter_mask: bool,
};

fn state() doc.Error!void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Tab = struct { id: u32, name: []const u8, revision: u32 };
    const tabs = try arena.alloc(Tab, session.docs.items.len);
    for (tabs, session.docs.items) |*t, o| t.* = .{ .id = o.id, .name = o.name, .revision = o.revision };
    if (session.docs.items.len == 0) return json(.{ .documents = tabs, .active = null });
    const o = try session.open();
    const d = try session.visible();
    const layers = try arena.alloc(LayerState, d.nodes.items.len);
    for (layers, d.nodes.items) |*l, *n| l.* = .{
        .id = n.id,
        .parent = n.parent,
        .kind = n.kind,
        .name = n.name,
        .visible = n.visible,
        .locked = n.locked,
        .opacity = n.opacity,
        .fill = n.fill,
        .mode = n.mode,
        .clip = n.clip,
        .through = n.through,
        .x = n.x,
        .y = n.y,
        .mask = n.mask != null,
        .mask_fill = if (n.mask) |m| m.fill else 255,
        .mask_enabled = n.mask_enabled,
        .label = n.label,
        .lock_alpha = n.lock_alpha,
        .lock_pixels = n.lock_pixels,
        .lock_position = n.lock_position,
        .link = n.link,
        .delay = n.delay,
        .adjustment = if (n.adjustment) |*a| commands.settingsOf(a) else null,
        .shape = if (n.source) |s| (if (s.what == .shape) s.what.shape else null) else null,
        .matrix = if (n.source) |s| s.matrix else null,
        .cover = if (n.source) |s| (if (s.what == .cover) s.what.cover else null) else null,
        .text = if (n.source) |s| (if (s.what == .text) s.what.text else null) else null,
        .style = n.style,
        .behind = try behindModes(arena, n),
        .flat = n.flat != null,
        .face = if (n.drawn) |*s| s.face != null else false,
        .filters = n.filters,
        .filtered = n.result != null,
        .filter_mask = n.filter_mask != null,
    };
    const items = o.entries.items;
    const Seen = struct { id: u32, label: []const u8 };
    const states = try arena.alloc(Seen, items.len);
    for (states, items) |*v, *e| v.* = .{ .id = e.serial, .label = e.label };
    const saved = try gpa.alloc([]const u8, d.saved.items.len);
    defer gpa.free(saved);
    for (saved, d.saved.items) |*v, *s| v.* = s.name;
    const versions = try arena.alloc([]const u8, d.versions.items.len);
    for (versions, d.versions.items) |*v, *s| v.* = s.name;
    try json(.{ .documents = tabs, .active = .{
        .id = o.id,
        .width = d.w,
        .height = d.h,
        .bits = @as(u8, if (d.deep) 16 else 8),
        .layer = d.active,
        .layers = layers,
        .selection = d.selection != null,
        .states = states[0 .. o.pos + 1],
        .later = states[o.pos + 1 ..],
        .saved = saved,
        .versions = versions,
        .guides = d.guides.items,
        .slices = d.slices.items,
        .info = if (d.info.len == 0) null else exif.located(d.info),
        .undo = if (o.pos > 0) items[o.pos].label else null,
        .redo = if (o.pos + 1 < items.len) items[o.pos + 1].label else null,
    } });
}

pub export fn ws_state() u32 {
    return finish(state());
}

export fn ws_probe(ptr: ?[*]const u8, len: usize) u32 {
    return finish(if (probe.probe(slice(ptr, len))) |i| json(i) else |e| e);
}

/// `file` is where the pixels come from, for the photo information in it. It can be empty.
/// `fine` holds the pixels instead of `px` when they have 16 bits.
fn addImage(px: []const u8, fine: []const u16, w: i32, h: i32, name: []const u8, as_document: bool, file: []const u8) doc.Error!void {
    try session.idle();
    var d: Document = if (as_document) .{ .w = w, .h = h, .deep = fine.len > 0 } else try (try session.open()).current().clone(gpa);
    {
        errdefer d.deinit(gpa);
        const n = try d.add(gpa, .pixel, doc.word(if (as_document) "Background" else "Image"));
        if (name.len > 0) n.setName(gpa, name) catch |e| if (e == error.OutOfMemory) return e;
        if (!as_document) {
            n.x = @divFloor(d.w - w, 2);
            n.y = @divFloor(d.h - h, 2);
        }
        const area: tile.Rect = .{ .x = 0, .y = 0, .w = w, .h = h };
        if (fine.len > 0) try n.pixels.writeWide(gpa, area, fine) else try n.pixels.write(gpa, area, px);
        n.pixels.trim(gpa);
    }
    if (as_document) if (exif.find(file)) |i| {
        errdefer d.deinit(gpa);
        d.info = try gpa.dupe(u8, i);
    };
    if (as_document) try session.addDocument(d, if (name.len > 0) name else "Untitled") else try session.commit(d, "Add image", 0);
}

pub export fn ws_add_image(ptr: ?[*]const u8, w: i32, h: i32, name: ?[*]const u8, name_len: usize, file: ?[*]const u8, file_len: usize, as_document: u32) u32 {
    spare();
    defer spend();
    doc.checkSize(w, h) catch |e| return finish(e);
    return finish(addImage(slice(ptr, @intCast(w * h * 4)), &.{}, w, h, slice(name, name_len), as_document != 0, slice(file, file_len)));
}

/// Puts the photo information of the document into a finished file.
fn addInfo(file: []const u8, location: bool) doc.Error!void {
    const d = (try session.open()).current();
    if (d.info.len == 0) return setResult(try gpa.dupe(u8, file));
    const size = try probe.probe(file);
    const info = try exif.clean(gpa, d.info, location, size.width, size.height);
    defer gpa.free(info);
    setResult(try exif.insert(gpa, file, info));
}

export fn ws_add_info(ptr: ?[*]const u8, len: usize, location: u32) u32 {
    spare();
    defer spend();
    return finish(addInfo(slice(ptr, len), location != 0));
}

fn open(bytes: []const u8, name: []const u8, as_document: bool) doc.Error!void {
    var warnings: psd.Warnings = .{};
    const d = switch ((try probe.probe(bytes)).format) {
        .native => try format.load(gpa, bytes),
        .psd => try psd.load(gpa, bytes, &warnings),
        .svg => try svg.load(gpa, bytes, &warnings),
        .tiff, .png => |kind| {
            var p = if (kind == .tiff) try tiff.read(gpa, bytes) else try png.read(gpa, bytes);
            defer p.deinit(gpa);
            if (kind == .tiff and tiff.more(bytes)) warnings.add("Only the first picture of the file was opened.");
            if (p.ignored) warnings.add(color.ignored);
            // Photo information in a PNG file can say how to turn it.
            if (kind == .png) if (exif.find(bytes)) |i| {
                p = if (p.wide.len > 0) try tiff.upright(gpa, u16, p, tiff.orientation(i)) else try tiff.upright(gpa, u8, p, tiff.orientation(i));
            };
            if (!as_document and p.wide.len > 0 and !(try session.open()).current().deep) warnings.add("This picture has 16 bits for each channel. The document has 8, so it was rounded.");
            try addImage(p.px, p.wide, p.w, p.h, name, as_document, if (kind == .png) bytes else "");
            return json(.{ .warnings = warnings.items[0..warnings.len] });
        },
        .gif => if (as_document) try gif.load(gpa, bytes) else {
            var r = try gif.Reader.init(gpa, bytes);
            defer r.deinit();
            _ = try r.next();
            try addImage(r.px, &.{}, @intCast(r.w), @intCast(r.h), name, false, "");
            if (try r.next()) warnings.add("Only the first frame was placed. Open the file to get them all.");
            return json(.{ .warnings = warnings.items[0..warnings.len] });
        },
        else => return error.Unsupported,
    };
    try session.addDocument(d, name);
    try json(.{ .warnings = warnings.items[0..warnings.len] });
}

pub export fn ws_open(ptr: ?[*]const u8, len: usize, name: ?[*]const u8, name_len: usize, as_document: u32) u32 {
    spare();
    defer spend();
    return finish(open(slice(ptr, len), slice(name, name_len), as_document != 0));
}

fn save(encoding: u32) doc.Error!void {
    if (encoding > 2) return error.InvalidParams;
    setResult(try format.save(gpa, (try session.open()).current(), @enumFromInt(encoding)));
}

pub export fn ws_save(encoding: u32) u32 {
    return finish(save(encoding));
}

/// Every tile that a manifest names, as number, address and size of a pixel in bytes.
fn manifestTiles() doc.Error!void {
    var w: format.Writer = try .init(gpa, (try session.open()).current(), .manifest);
    defer w.deinit();
    const out = try gpa.alloc(u8, w.tiles.count() * 12);
    for (w.tiles.values(), 0..) |t, i| {
        for ([3]u32{ t.gen, @truncate(@intFromPtr(t.data.ptr)), @intCast(t.whole().len / (tile.size * tile.size)) }, 0..) |v, j|
            std.mem.writeInt(u32, out[i * 12 + j * 4 ..][0..4], v, .little);
    }
    setResult(out);
}

export fn ws_manifest_tiles() u32 {
    return finish(manifestTiles());
}

/// One place for an export and one for a save, so that neither replaces the other.
var running: [2]?*jobs.Job = .{ null, null };

fn slot(kind: jobs.Kind) u32 {
    return if (kind == .save) 1 else 0;
}

/// The size of the newest result in pixels.
var job_size: [2]i32 = .{ 0, 0 };

fn jobStart(kind: u32, options: []const u8) doc.Error!void {
    if (kind >= std.meta.fields(jobs.Kind).len) return error.InvalidParams;
    const k: jobs.Kind = @enumFromInt(kind);
    if (k != .save) spare();
    defer spend();
    ws_job_cancel(slot(k));
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const o = std.json.parseFromSliceLeaky(jobs.Options, arena.allocator(), options, .{}) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.InvalidParams;
    running[slot(k)] = try .start(gpa, (try session.open()).current(), k, o);
}

/// Starts work on a copy of the document. The options are JSON; see `jobs.Options`.
export fn ws_job_start(ptr: ?[*]const u8, len: usize, kind: u32) u32 {
    return finish(jobStart(kind, slice(ptr, len)));
}

fn jobPixels(kind: u32, px: []const u8, w: i32, h: i32) doc.Error!void {
    if (kind >= std.meta.fields(jobs.Kind).len) return error.InvalidParams;
    ws_job_cancel(0);
    running[0] = try .of(gpa, px, w, h, @enumFromInt(kind));
}

/// Starts to turn pixels into a file, which takes the place of an export that is running.
export fn ws_job_pixels(ptr: ?[*]const u8, len: usize, w: i32, h: i32, kind: u32) u32 {
    spare();
    defer spend();
    return finish(jobPixels(kind, slice(ptr, len), w, h));
}

export fn ws_job_width() i32 {
    return job_size[0];
}

export fn ws_job_height() i32 {
    return job_size[1];
}

/// Does a few milliseconds of work. Returns 0 when the result is ready, 1 after an error, 2 when there is more,
/// and 3 when there is more, but the result already has the next piece of the file.
export fn ws_job_step(which: u32) u32 {
    const j = (if (which < running.len) running[which] else null) orelse return finish(error.InvalidParams);
    if (which == 0) spare();
    defer spend();
    const out = j.step() catch |e| {
        ws_job_cancel(which);
        return finish(e);
    } orelse return 2;
    if (j.piece_only) {
        setResult(out);
        return 3;
    }
    job_size = .{ j.w, j.h };
    ws_job_cancel(which);
    setResult(out);
    return 0;
}

export fn ws_job_progress(which: u32) f64 {
    return if (which < running.len) (if (running[which]) |j| j.progress() else 1) else 1;
}

export fn ws_job_cancel(which: u32) void {
    if (which >= running.len) return;
    if (running[which]) |j| j.destroy();
    running[which] = null;
}

fn exportPng(scale: f64) doc.Error!void {
    const j: *jobs.Job = try .create(gpa, (try session.open()).current(), .png, scale, null);
    defer j.destroy();
    while (true) if (try j.step()) |out| return setResult(out);
}

pub export fn ws_export_png(scale: f64) u32 {
    spare();
    defer spend();
    return finish(exportPng(scale));
}

fn compositeArea(r: tile.Rect) doc.Error!void {
    try doc.checkSize(r.w, r.h);
    const d = try session.visible();
    const out = try gpa.alloc(u8, @intCast(r.w * r.h * 4));
    errdefer gpa.free(out);
    try composite.render(gpa, d, r, out);
    setResult(out);
}

export fn ws_composite(x: i32, y: i32, w: i32, h: i32) u32 {
    if (@abs(@as(i64, x)) > 1 << 20 or @abs(@as(i64, y)) > 1 << 20) return finish(error.InvalidParams);
    return finish(compositeArea(.{ .x = x, .y = y, .w = w, .h = h }));
}

fn histogram(r: tile.Rect) doc.Error!void {
    try doc.checkSize(r.w, r.h);
    const out = try gpa.alloc(u8, @sizeOf(composite.Counts));
    errdefer gpa.free(out);
    var c: composite.Counts = @splat(@splat(0));
    try composite.countIn(gpa, try session.visible(), r, &c);
    @memcpy(out, std.mem.asBytes(&c));
    setResult(out);
}

/// Counts the values in an area: 256 numbers each for red, green, blue and lightness.
export fn ws_histogram(x: i32, y: i32, w: i32, h: i32) u32 {
    if (@abs(@as(i64, x)) > 1 << 20 or @abs(@as(i64, y)) > 1 << 20) return finish(error.InvalidParams);
    return finish(histogram(.{ .x = x, .y = y, .w = w, .h = h }));
}

fn plane(id: u32, which: u32) doc.Error!?*const tile.Plane {
    const d = try session.visible();
    return switch (which) {
        0 => &(try d.node(id)).pixels,
        1 => if ((try d.node(id)).mask) |*m| m else null,
        2 => if (d.selection) |*s| s else null,
        3, 8, 9 => if ((try d.node(id)).drawn) |*s| &s.behind[if (which == 3) 0 else which - 7] else null,
        4 => if ((try d.node(id)).drawn) |*s| (if (s.face) |*f| f else null) else null,
        6 => blk: {
            const n = try d.node(id);
            break :blk if (n.result != null or n.flat != null) n.shown() else null;
        },
        7 => if ((try d.node(id)).filter_mask) |*m| m else null,
        5 => if ((try d.node(id)).table) |*p| p else null,
        else => error.InvalidParams,
    };
}

fn coarse(id: u32, which: u32, level: u32, x: i32, y: i32) doc.Error!void {
    const p = try plane(id, which) orelse return error.InvalidParams;
    if (level < 1 or level > 4 or @abs(@as(i64, x)) > 1 << 20 or @abs(@as(i64, y)) > 1 << 20) return error.InvalidParams;
    const out = try gpa.alloc(u8, tile.size * tile.size * @as(usize, p.bpp));
    p.coarse(u8, .{ .x = x, .y = y }, @intCast(level), out);
    setResult(out);
}

/// One tile as 32-bit numbers in 0..1, from all 16 bits. Level 0 has premultiplied colors, as the averages of
/// higher levels do, and level -1 has the colors as they are stored.
fn wide(id: u32, which: u32, level: i32, x: i32, y: i32) doc.Error!void {
    const p = try plane(id, which) orelse return error.InvalidParams;
    if (level < -1 or level > 4 or @abs(@as(i64, x)) > 1 << 20 or @abs(@as(i64, y)) > 1 << 20) return error.InvalidParams;
    const out = try gpa.alloc(u8, tile.size * tile.size * @as(usize, p.bpp) * 4);
    errdefer gpa.free(out);
    const numbers = try gpa.alloc(f32, out.len / 4);
    defer gpa.free(numbers);
    if (level > 0) p.coarse(f32, .{ .x = x, .y = y }, @intCast(level), numbers) else {
        const t = p.tiles.get(.{ .x = x, .y = y }) orelse return error.InvalidParams;
        for (numbers, 0..) |*o, i| {
            o.* = @as(f32, @floatFromInt(t.wide(i))) / 65535;
            if (level == 0 and p.bpp == 4 and i % 4 != 3) o.* *= @as(f32, @floatFromInt(t.wide(i | 3))) / 65535;
        }
    }
    @memcpy(out, std.mem.sliceAsBytes(numbers));
    setResult(out);
}

export fn ws_wide(id: u32, which: u32, level: i32, x: i32, y: i32) u32 {
    return finish(wide(id, which, level, x, y));
}

export fn ws_coarse(id: u32, which: u32, level: u32, x: i32, y: i32) u32 {
    return finish(coarse(id, which, level, x, y));
}

fn tiles(id: u32, which: u32) doc.Error!void {
    const p = try plane(id, which);
    const out = try gpa.alloc(u8, if (p) |q| q.tiles.count() * 20 else 0);
    if (p) |q| {
        var it = q.tiles.iterator();
        var i: usize = 0;
        while (it.next()) |e| : (i += 20) {
            const t = e.value_ptr.*;
            for ([5]u32{ @bitCast(e.key_ptr.x), @bitCast(e.key_ptr.y), t.gen, @truncate(@intFromPtr(t.data.ptr)), @intFromBool(t.low.len > 0) }, 0..) |v, j|
                std.mem.writeInt(u32, out[i + j * 4 ..][0..4], v, .little);
        }
    }
    setResult(out);
}

export fn ws_tiles(id: u32, which: u32) u32 {
    return finish(tiles(id, which));
}

/// A picture of a layer on the canvas, in `w` by `h` pixels, from a few samples of each.
fn thumb(id: u32, w: u32, h: u32) doc.Error!void {
    const d = try session.visible();
    const n = try d.node(id);
    if (w < 1 or h < 1 or w > 256 or h > 256 or n.kind != .pixel) return error.InvalidParams;
    const out = try gpa.alloc(u8, w * h * 4);
    const p = n.shown();
    const grid = 3;
    for (0..h) |y| for (0..w) |x| {
        var sum: [4]u32 = @splat(0);
        for (0..grid) |j| for (0..grid) |i| {
            const c = p.rgba(
                @as(i32, @intCast((@as(u64, x) * grid + i) * @as(u64, @intCast(d.w)) / (w * grid))) - n.x,
                @as(i32, @intCast((@as(u64, y) * grid + j) * @as(u64, @intCast(d.h)) / (h * grid))) - n.y,
            );
            for (0..3) |k| sum[k] += @as(u32, c[k]) * c[3];
            sum[3] += c[3];
        };
        const o = out[(y * w + x) * 4 ..][0..4];
        for (0..3) |k| o[k] = if (sum[3] == 0) 0 else @intCast(sum[k] / sum[3]);
        o[3] = @intCast(sum[3] / (grid * grid));
    };
    setResult(out);
}

export fn ws_thumb(id: u32, w: u32, h: u32) u32 {
    return finish(thumb(id, w, h));
}

fn lut(id: u32) doc.Error!void {
    const a = (try (try session.visible()).node(id)).adjustment orelse return error.InvalidParams;
    const out = try gpa.alloc(u8, @sizeOf(@import("adjust.zig").Fine));
    const t = a.fine();
    @memcpy(out, std.mem.asBytes(&t));
    setResult(out);
}

export fn ws_lut(id: u32) u32 {
    return finish(lut(id));
}

fn addFont(bytes: []const u8) doc.Error!void {
    try json(.{ .name = try font.add(gpa, bytes) });
}

/// Makes a TrueType font available to text, until the engine is unloaded.
export fn ws_add_font(ptr: ?[*]const u8, len: usize) u32 {
    spare();
    defer spend();
    return finish(addFont(slice(ptr, len)));
}

fn tracePath(from: [2]f32, to: [2]f32, snap: f32) doc.Error!void {
    const path = try find.trace(gpa, try session.visible(), from, to, snap);
    defer gpa.free(path);
    try json(path);
}

/// Finds the way between two points of the document that keeps to edges, as a list of points.
export fn ws_trace(x0: f32, y0: f32, x1: f32, y1: f32, snap: f32) u32 {
    return finish(tracePath(.{ x0, y0 }, .{ x1, y1 }, snap));
}

/// The box around a layer and what is inside it, or null when it is empty.
export fn ws_extent(id: u32) u32 {
    return finish(extent(id));
}

fn extent(id: u32) doc.Error!void {
    const d = try session.visible();
    _ = try d.index(id);
    try json(transform.extent(d, id));
}

/// How much one pixel is selected, or 256 without a selection.
export fn ws_selected(x: i32, y: i32) u32 {
    const d = session.visible() catch return 256;
    var out: [1]u8 = undefined;
    if (d.selection) |*s| s.read(.{ .x = x, .y = y, .w = 1, .h = 1 }, &out) else return 256;
    return out[0];
}

fn behindModes(arena: std.mem.Allocator, n: *const doc.Node) ![]const Mode {
    const s = n.style orelse return &.{};
    const all = s.modes();
    const out = try arena.alloc(Mode, all.len);
    var i: usize = 0;
    for (all) |m| if (m) |v| {
        out[i] = v;
        i += 1;
    };
    return out[0..i];
}

/// Makes a pattern from the one that a layer's style has, for use in other documents.
export fn ws_tip_from_style(id: u32) u32 {
    spare();
    defer spend();
    return finish(styleTip(id));
}

fn styleTip(id: u32) doc.Error!void {
    const d = try session.visible();
    const n = try d.node(id);
    const v = (n.style orelse return error.InvalidParams).pattern orelse return error.InvalidParams;
    const px = try gpa.alloc(u8, @as(usize, v.size[0]) * v.size[1] * 4);
    defer gpa.free(px);
    n.texture.?.read(.{ .x = 0, .y = 0, .w = v.size[0], .h = v.size[1] }, px);
    try tipState(try tips.add(gpa, v.size[0], v.size[1], px));
}

fn tipState(id: u32) doc.Error!void {
    const t = tips.any(id) orelse return error.InvalidParams;
    try json(.{ .id = t.id, .width = t.w, .height = t.h });
}

/// Makes a brush tip, or a pattern when `kind` is 1, from the visible part of the selection, until the engine is unloaded.
export fn ws_tip_from_document(kind: u32) u32 {
    spare();
    defer spend();
    if (kind > 1) return finish(error.InvalidParams);
    const d = session.visible() catch |e| return finish(e);
    return finish(tipState(tips.fromDocument(gpa, @enumFromInt(kind), d) catch |e| return finish(e)));
}

/// Adds a tip that was read with `ws_tip` before. Holds one byte for each pixel, or four for a pattern.
export fn ws_tip_add(ptr: ?[*]const u8, len: usize, w: i32, h: i32) u32 {
    spare();
    defer spend();
    return finish(tipState(tips.add(gpa, w, h, slice(ptr, len)) catch |e| return finish(e)));
}

export fn ws_tip(id: u32) u32 {
    const t = tips.any(id) orelse return finish(error.InvalidParams);
    setResult(gpa.dupe(u8, t.data) catch |e| return finish(e));
    return 0;
}

fn strokeBegin(bytes: []const u8) doc.Error!void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const v = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), bytes, .{}) catch return error.InvalidParams;
    try session.beginStroke(try commands.parse(paint.Brush, arena.allocator(), v));
}

export fn ws_stroke_begin(ptr: ?[*]const u8, len: usize) u32 {
    spare();
    defer spend();
    return finish(strokeBegin(slice(ptr, len)));
}
export fn ws_stroke_point(x: f32, y: f32, pressure: f32) u32 {
    spare();
    defer spend();
    return finish(session.strokePoint(x, y, pressure));
}
/// With `keep`, this can leave a change to finish; the results are those of `ws_change_start`.
export fn ws_stroke_end(keep: u32) u32 {
    spare();
    defer spend();
    if (keep != 0) {
        session.leaveStroke() catch |e| return finish(e);
        return 2;
    }
    session.cancelStroke();
    return 0;
}

test "interface" {
    defer reset();
    const make = "{\"name\":\"document.create\",\"params\":{\"width\":300,\"height\":200,\"background\":[10,20,30]}}";
    try std.testing.expectEqual(0, ws_command(make, make.len));
    try std.testing.expectEqual(0, ws_state());
    try std.testing.expect(std.mem.indexOf(u8, result, "\"width\":300") != null);
    try std.testing.expectEqual(0, ws_export_png(0.5));
    const info = try probe.probe(result);
    try std.testing.expectEqual(150, info.width);
    try std.testing.expectEqual(1, ws_command("{}", 2));
    try std.testing.expect(std.mem.indexOf(u8, result, "InvalidParams") != null);
}

test "new layers are called as in the language of the interface" {
    defer reset();
    const words = "{\"Layer\":\"Ebene\",\"Background\":\"Hintergrund\"}";
    try std.testing.expectEqual(0, ws_words(words, words.len));
    for ([_][]const u8{ "{\"name\":\"document.create\",\"params\":{\"width\":30,\"height\":20,\"background\":[10,20,30]}}", "{\"name\":\"layer.add\"}", "{\"name\":\"layer.group\",\"params\":{\"id\":2}}" }) |c| try std.testing.expectEqual(0, ws_command(c.ptr, c.len));
    try std.testing.expectEqual(0, ws_state());
    for ([_][]const u8{ "\"Hintergrund\"", "\"Ebene 2\"", "\"Group\"" }) |name| try std.testing.expect(std.mem.indexOf(u8, result, name) != null);
    try std.testing.expectEqual(1, ws_words("[]", 2));
}
