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
const select = @import("select.zig");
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
const style = @import("style.zig");
const Style = style.Style;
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
        error.NothingToCopy => "There is nothing to copy here.",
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
    return 19;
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

const PlaceMode = enum(u32) {
    layer = 0,
    document = 1,
    into_selection = 2,
    mask = 3,
    filter_mask = 4,
    selection = 5,
};

fn placeMode(raw: u32) doc.Error!PlaceMode {
    if (raw > @intFromEnum(PlaceMode.selection)) return error.InvalidParams;
    return @enumFromInt(raw);
}

fn copyTarget(raw: u32) doc.Error!paint.Target {
    if (raw > @intFromEnum(paint.Target.selection)) return error.InvalidParams;
    return @enumFromInt(raw);
}

fn pasteToPlane(px: []const u8, fine: []const u16, w: i32, h: i32, at: ?[2]i32, target: paint.Target) doc.Error!void {
    try session.idle();
    var d = try (try session.open()).current().clone(gpa);
    {
        errdefer d.deinit(gpa);
        const p = try paint.target(&d, d.active, target);
        const ox: i32 = if (target == .selection) 0 else (try d.node(d.active)).x;
        const oy: i32 = if (target == .selection) 0 else (try d.node(d.active)).y;
        const pos: [2]i32 = if (at) |pos| blk: {
            const overlaps = pos[0] + w > 0 and pos[1] + h > 0 and pos[0] < d.w and pos[1] < d.h;
            break :blk if (overlaps) pos else .{ @divFloor(d.w - w, 2), @divFloor(d.h - h, 2) };
        } else .{ @divFloor(d.w - w, 2), @divFloor(d.h - h, 2) };
        const area: tile.Rect = .{ .x = pos[0] - ox, .y = pos[1] - oy, .w = w, .h = h };
        const count: usize = @intCast(w * h);
        const sel: ?[]u8 = if (target != .selection and d.selection != null) blk: {
            const buf = try gpa.alloc(u8, count);
            d.selection.?.read(.{ .x = pos[0], .y = pos[1], .w = w, .h = h }, buf);
            break :blk buf;
        } else null;
        defer if (sel) |s| gpa.free(s);
        if (p.deep) {
            const dst = try gpa.alloc(u16, count);
            defer gpa.free(dst);
            p.readWide(area, dst);
            for (0..count) |i| {
                const luma: u64 = if (fine.len > 0)
                    (@as(u64, fine[i * 4]) * 77 + @as(u64, fine[i * 4 + 1]) * 150 + @as(u64, fine[i * 4 + 2]) * 29 + 128) >> 8
                else
                    tile.widen(@intCast((@as(u32, px[i * 4]) * 77 + @as(u32, px[i * 4 + 1]) * 150 + @as(u32, px[i * 4 + 2]) * 29 + 128) >> 8));
                const sa: u64 = if (fine.len > 0) fine[i * 4 + 3] else tile.widen(px[i * 4 + 3]);
                const w_a: u64 = if (sel) |s| (sa * s[i] + 127) / 255 else sa;
                dst[i] = @intCast((luma * w_a + @as(u64, dst[i]) * (65535 - w_a) + 32767) / 65535);
            }
            try p.writeWide(gpa, area, dst);
        } else {
            const dst = try gpa.alloc(u8, count);
            defer gpa.free(dst);
            p.read(area, dst);
            for (0..count) |i| {
                const luma: u32 = if (fine.len > 0)
                    tile.narrow(@intCast((@as(u64, fine[i * 4]) * 77 + @as(u64, fine[i * 4 + 1]) * 150 + @as(u64, fine[i * 4 + 2]) * 29 + 128) >> 8))
                else
                    (@as(u32, px[i * 4]) * 77 + @as(u32, px[i * 4 + 1]) * 150 + @as(u32, px[i * 4 + 2]) * 29 + 128) >> 8;
                const sa: u32 = if (fine.len > 0) tile.narrow(fine[i * 4 + 3]) else px[i * 4 + 3];
                const w_a: u32 = if (sel) |s| (sa * s[i] + 127) / 255 else sa;
                dst[i] = @intCast((luma * w_a + @as(u32, dst[i]) * (255 - w_a) + 127) / 255);
            }
            try p.write(gpa, area, dst);
        }
        p.trim(gpa);
        if (target == .selection and p.tiles.count() == 0) select.clear(gpa, &d);
        try style.refresh(gpa, &d);
    }
    try session.commit(d, "Paste", 0);
}

/// `file` is where the pixels come from, for the photo information in it. It can be empty.
/// `fine` holds the pixels instead of `px` when they have 16 bits.
fn placeImage(px: []const u8, fine: []const u16, w: i32, h: i32, name: []const u8, at: ?[2]i32, paste: bool, mode: PlaceMode, file: []const u8) doc.Error!void {
    switch (mode) {
        .mask => return pasteToPlane(px, fine, w, h, at, .mask),
        .filter_mask => return pasteToPlane(px, fine, w, h, at, .filter_mask),
        .selection => return pasteToPlane(px, fine, w, h, at, .selection),
        else => {},
    }
    const as_document = mode == .document;
    const into_selection = mode == .into_selection;
    try session.idle();
    var d: Document = if (as_document) .{ .w = w, .h = h, .deep = fine.len > 0 } else try (try session.open()).current().clone(gpa);
    {
        errdefer d.deinit(gpa);
        const sel_box: ?tile.Rect = if (into_selection) blk: {
            const s = if (d.selection) |*s| s else return error.NoSelection;
            break :blk transform.content(s) orelse return error.NoSelection;
        } else null;
        const base = if (as_document) doc.word("Background") else if (paste) doc.word("Pasted") else doc.word("Image");
        const n = try d.add(gpa, .pixel, base);
        if (name.len > 0) n.setName(gpa, name) catch |e| if (e == error.OutOfMemory) return e;
        if (sel_box) |sb| {
            n.x = sb.x + @divFloor(sb.w - w, 2);
            n.y = sb.y + @divFloor(sb.h - h, 2);
        } else if (!as_document) {
            if (at) |pos| {
                // Keep the copied position when it overlaps the canvas; otherwise center so it is visible.
                const overlaps = pos[0] + w > 0 and pos[1] + h > 0 and pos[0] < d.w and pos[1] < d.h;
                n.x = if (overlaps) pos[0] else @divFloor(d.w - w, 2);
                n.y = if (overlaps) pos[1] else @divFloor(d.h - h, 2);
            } else {
                n.x = @divFloor(d.w - w, 2);
                n.y = @divFloor(d.h - h, 2);
            }
        }
        const area: tile.Rect = .{ .x = 0, .y = 0, .w = w, .h = h };
        if (fine.len > 0) try n.pixels.writeWide(gpa, area, fine) else try n.pixels.write(gpa, area, px);
        n.pixels.trim(gpa);
        if (into_selection) {
            var m: tile.Plane = .{ .bpp = 1, .fill = 0, .deep = d.deep };
            errdefer m.deinit(gpa);
            const buf = try select.dense(gpa, &d);
            defer gpa.free(buf);
            try m.write(gpa, .{ .x = -n.x, .y = -n.y, .w = d.w, .h = d.h }, buf);
            m.trim(gpa);
            n.mask = m;
            n.mask_enabled = true;
        }
        if (!as_document) try style.refresh(gpa, &d);
    }
    if (as_document) if (exif.find(file)) |i| {
        errdefer d.deinit(gpa);
        d.info = try gpa.dupe(u8, i);
    };
    if (as_document) {
        try session.addDocument(d, if (name.len > 0) name else if (paste) doc.word("Pasted") else "Untitled");
    } else if (into_selection) {
        try session.commit(d, "Paste into selection", 0);
    } else if (paste) {
        try session.commit(d, "Paste", 0);
    } else {
        try session.commit(d, "Add image", 0);
    }
}

fn addImage(px: []const u8, fine: []const u16, w: i32, h: i32, name: []const u8, as_document: bool, file: []const u8) doc.Error!void {
    return placeImage(px, fine, w, h, name, null, false, if (as_document) .document else .layer, file);
}

pub export fn ws_add_image(ptr: ?[*]const u8, w: i32, h: i32, name: ?[*]const u8, name_len: usize, file: ?[*]const u8, file_len: usize, as_document: u32) u32 {
    spare();
    defer spend();
    doc.checkSize(w, h) catch |e| return finish(e);
    return finish(addImage(slice(ptr, @intCast(w * h * 4)), &.{}, w, h, slice(name, name_len), as_document != 0, slice(file, file_len)));
}

/// Copies the active layer or the merged visible image into a 16-byte `[x, y, w, h]` header followed by PNG bytes.
fn encodeCopied(comptime T: type, d: *const Document, id: u32, merged: bool) doc.Error![]u8 {
    const n: ?*const doc.Node = if (merged) null else try d.node(id);
    if (n) |node| if (node.kind == .adjustment) return error.NotPaintable;
    const box: tile.Rect = if (merged)
        if (d.selection) |*s| (transform.content(s) orelse return error.NothingToCopy).intersect(d.canvas()) else d.canvas()
    else if (n.?.kind == .group and n.?.flat == null) blk: {
        const ext = transform.extent(d, n.?.id) orelse return error.NothingToCopy;
        break :blk if (d.selection) |*s| ext.intersect(transform.content(s) orelse return error.NothingToCopy) else ext;
    } else blk: {
        const c = transform.content(n.?.shown()) orelse return error.NothingToCopy;
        const layer_box: tile.Rect = .{ .x = c.x + n.?.x, .y = c.y + n.?.y, .w = c.w, .h = c.h };
        break :blk if (d.selection) |*s| layer_box.intersect(transform.content(s) orelse return error.NothingToCopy) else layer_box;
    };
    if (box.w <= 0 or box.h <= 0) return error.NothingToCopy;
    try doc.checkSize(box.w, box.h);
    const bw: usize = @intCast(box.w);
    const bh: usize = @intCast(box.h);
    const px = try gpa.alloc(T, bw * bh * 4);
    defer gpa.free(px);
    if (merged) {
        try composite.renderAs(gpa, d, box, T, px);
    } else if (n.?.kind == .group and n.?.flat == null) {
        const chunk_buf = try gpa.alloc(T, tile.size * tile.size * 4);
        defer gpa.free(chunk_buf);
        var cy = box.y;
        while (cy < box.y + box.h) : (cy += tile.size) {
            var cx = box.x;
            while (cx < box.x + box.w) : (cx += tile.size) {
                const c = box.intersect(.{ .x = cx, .y = cy, .w = tile.size, .h = tile.size });
                const cw: usize = @intCast(c.w);
                const ch: usize = @intCast(c.h);
                try composite.inside(gpa, d, n.?.id, c, T, chunk_buf[0 .. cw * ch * 4]);
                for (0..ch) |yi| {
                    const dst_y: usize = @intCast(c.y - box.y);
                    const dst_x: usize = @intCast(c.x - box.x);
                    @memcpy(px[((dst_y + yi) * bw + dst_x) * 4 ..][0 .. cw * 4], chunk_buf[yi * cw * 4 ..][0 .. cw * 4]);
                }
            }
        }
    } else {
        const local: tile.Rect = .{ .x = box.x - n.?.x, .y = box.y - n.?.y, .w = box.w, .h = box.h };
        if (T == u16) n.?.shown().readWide(local, px) else n.?.shown().read(local, px);
    }
    const mask: ?*const tile.Plane = if (n) |node| (if (node.mask_enabled) (if (node.mask) |*m| m else null) else null) else null;
    const sel: ?*const tile.Plane = if (d.selection) |*s| s else null;
    const sel_row: []u8 = if (sel != null) try gpa.alloc(u8, bw) else &.{};
    defer gpa.free(sel_row);
    const mask_row: []T = if (mask != null) try gpa.alloc(T, bw) else &.{};
    defer gpa.free(mask_row);
    var lo_x: usize = bw;
    var lo_y: usize = bh;
    var hi_x: usize = 0;
    var hi_y: usize = 0;
    var any = false;
    const max_v: u64 = std.math.maxInt(T);
    const denom: u64 = 255 * max_v;
    for (0..bh) |y| {
        const doc_y = box.y + @as(i32, @intCast(y));
        if (sel) |s| s.read(.{ .x = box.x, .y = doc_y, .w = box.w, .h = 1 }, sel_row);
        if (mask) |m| {
            const mr: tile.Rect = .{ .x = box.x - n.?.x, .y = doc_y - n.?.y, .w = box.w, .h = 1 };
            if (T == u16) m.readWide(mr, mask_row) else m.read(mr, mask_row);
        }
        for (0..bw) |x| {
            const p = px[(y * bw + x) * 4 ..][0..4];
            if (sel != null or mask != null) {
                const sv: u64 = if (sel != null) sel_row[x] else 255;
                const mv: u64 = if (mask != null) mask_row[x] else max_v;
                p[3] = @intCast((@as(u64, p[3]) * sv * mv + denom / 2) / denom);
            }
            if (p[3] == 0) {
                p.* = @splat(0);
            } else {
                any = true;
                lo_x = @min(lo_x, x);
                lo_y = @min(lo_y, y);
                hi_x = @max(hi_x, x);
                hi_y = @max(hi_y, y);
            }
        }
    }
    if (!any) return error.NothingToCopy;
    const ow: usize = hi_x - lo_x + 1;
    const oh: usize = hi_y - lo_y + 1;
    const enc = try png.Encoder.create(gpa, ow, oh, false, @bitSizeOf(T));
    defer enc.destroy();
    for (lo_y..hi_y + 1) |y| try enc.write(T, px[(y * bw + lo_x) * 4 ..][0 .. ow * 4]);
    const encoded = try enc.finish();
    defer gpa.free(encoded);
    const out = try gpa.alloc(u8, 16 + encoded.len);
    const meta = [4]i32{ box.x + @as(i32, @intCast(lo_x)), box.y + @as(i32, @intCast(lo_y)), @intCast(ow), @intCast(oh) };
    for (meta, 0..) |v, i| std.mem.writeInt(i32, out[i * 4 ..][0..4], v, .little);
    @memcpy(out[16..], encoded);
    return out;
}

fn encodeCopiedPlane(comptime T: type, d: *const Document, id: u32, target: paint.Target) doc.Error![]u8 {
    const p: *const tile.Plane = switch (target) {
        .selection => if (d.selection) |*s| s else return error.NoSelection,
        .mask => if ((try d.node(id)).mask) |*m| m else return error.NoMask,
        .filter_mask => if ((try d.node(id)).filter_mask) |*m| m else return error.NoMask,
        .pixels => unreachable,
    };
    const ox: i32 = if (target == .selection) 0 else (try d.node(id)).x;
    const oy: i32 = if (target == .selection) 0 else (try d.node(id)).y;
    const box: tile.Rect = if (target == .selection)
        (transform.content(p) orelse return error.NothingToCopy).intersect(d.canvas())
    else if (d.selection) |*s|
        (transform.content(s) orelse return error.NothingToCopy).intersect(d.canvas())
    else
        d.canvas();
    if (box.w <= 0 or box.h <= 0) return error.NothingToCopy;
    try doc.checkSize(box.w, box.h);
    const bw: usize = @intCast(box.w);
    const bh: usize = @intCast(box.h);
    const gray = try gpa.alloc(T, bw * bh);
    defer gpa.free(gray);
    const local: tile.Rect = .{ .x = box.x - ox, .y = box.y - oy, .w = box.w, .h = box.h };
    if (T == u16) p.readWide(local, gray) else p.read(local, gray);
    const px = try gpa.alloc(T, bw * bh * 4);
    defer gpa.free(px);
    const sel: ?*const tile.Plane = if (target != .selection) (if (d.selection) |*s| s else null) else null;
    const sel_row: []u8 = if (sel != null) try gpa.alloc(u8, bw) else &.{};
    defer gpa.free(sel_row);
    const max_v: T = std.math.maxInt(T);
    var lo_x: usize = bw;
    var lo_y: usize = bh;
    var hi_x: usize = 0;
    var hi_y: usize = 0;
    var any = false;
    for (0..bh) |y| {
        if (sel) |s| s.read(.{ .x = box.x, .y = box.y + @as(i32, @intCast(y)), .w = box.w, .h = 1 }, sel_row);
        for (0..bw) |x| {
            const v = gray[y * bw + x];
            const a: T = if (sel != null) (if (T == u16) tile.widen(sel_row[x]) else sel_row[x]) else max_v;
            const out_px = px[(y * bw + x) * 4 ..][0..4];
            if (a == 0) {
                out_px.* = @splat(0);
            } else {
                out_px.* = .{ v, v, v, a };
                any = true;
                lo_x = @min(lo_x, x);
                lo_y = @min(lo_y, y);
                hi_x = @max(hi_x, x);
                hi_y = @max(hi_y, y);
            }
        }
    }
    if (!any) return error.NothingToCopy;
    const ow: usize = hi_x - lo_x + 1;
    const oh: usize = hi_y - lo_y + 1;
    const enc = try png.Encoder.create(gpa, ow, oh, false, @bitSizeOf(T));
    defer enc.destroy();
    for (lo_y..hi_y + 1) |y| try enc.write(T, px[(y * bw + lo_x) * 4 ..][0 .. ow * 4]);
    const encoded = try enc.finish();
    defer gpa.free(encoded);
    const out = try gpa.alloc(u8, 16 + encoded.len);
    const meta = [4]i32{ box.x + @as(i32, @intCast(lo_x)), box.y + @as(i32, @intCast(lo_y)), @intCast(ow), @intCast(oh) };
    for (meta, 0..) |v, i| std.mem.writeInt(i32, out[i * 4 ..][0..4], v, .little);
    @memcpy(out[16..], encoded);
    return out;
}

fn copyPixels(id_arg: u32, merged: bool, cut: bool, target: paint.Target) doc.Error!void {
    if (merged and (cut or target != .pixels)) return error.InvalidParams;
    if (target != .pixels) {
        if (!cut) {
            const cur = try session.visible();
            const id = if (id_arg != 0) id_arg else cur.active;
            const out = if (cur.deep and target != .selection) try encodeCopiedPlane(u16, cur, id, target) else try encodeCopiedPlane(u8, cur, id, target);
            return setResult(out);
        }
        try session.idle();
        var d = try (try session.open()).current().clone(gpa);
        const out = blk: {
            errdefer d.deinit(gpa);
            const id = if (id_arg != 0) id_arg else d.active;
            if (target == .selection and d.selection == null) return error.NoSelection;
            const p = try paint.target(&d, id, target);
            const out = if (d.deep and target != .selection) try encodeCopiedPlane(u16, &d, id, target) else try encodeCopiedPlane(u8, &d, id, target);
            errdefer gpa.free(out);
            if (target == .selection) {
                select.clear(gpa, &d);
            } else if (d.selection) |*s| {
                const n = try d.node(id);
                if (transform.content(s)) |sb| {
                    const box = sb.intersect(d.canvas());
                    if (box.w > 0 and box.h > 0) {
                        const count: usize = @intCast(box.w * box.h);
                        const sel_buf = try gpa.alloc(u8, count);
                        defer gpa.free(sel_buf);
                        s.read(box, sel_buf);
                        const local: tile.Rect = .{ .x = box.x - n.x, .y = box.y - n.y, .w = box.w, .h = box.h };
                        if (d.deep) {
                            const vals = try gpa.alloc(u16, count);
                            defer gpa.free(vals);
                            p.readWide(local, vals);
                            for (sel_buf, 0..) |v, i| if (v != 0) {
                                vals[i] = @intCast((@as(u32, vals[i]) * (255 - v) + 127) / 255);
                            };
                            try p.writeWide(gpa, local, vals);
                        } else {
                            const vals = try gpa.alloc(u8, count);
                            defer gpa.free(vals);
                            p.read(local, vals);
                            for (sel_buf, 0..) |v, i| if (v != 0) {
                                vals[i] = @intCast((@as(u32, vals[i]) * (255 - v) + 127) / 255);
                            };
                            try p.write(gpa, local, vals);
                        }
                        p.trim(gpa);
                    }
                }
            } else {
                p.deinit(gpa);
                p.* = .{ .bpp = 1, .fill = 0, .deep = d.deep };
            }
            try style.refresh(gpa, &d);
            break :blk out;
        };
        errdefer gpa.free(out);
        try session.commit(d, "Cut", 0);
        return setResult(out);
    }
    if (!cut) {
        const cur = try session.visible();
        const id = if (id_arg != 0) id_arg else cur.active;
        const out = if (cur.deep) try encodeCopied(u16, cur, id, merged) else try encodeCopied(u8, cur, id, merged);
        return setResult(out);
    }
    try session.idle();
    var d = try (try session.open()).current().clone(gpa);
    const out = blk: {
        errdefer d.deinit(gpa);
        const id = if (id_arg != 0) id_arg else d.active;
        _ = try paint.target(&d, id, .pixels);
        const n = try d.node(id);
        if (n.lock_alpha) return error.AlphaLocked;
        const out = if (d.deep) try encodeCopied(u16, &d, id, false) else try encodeCopied(u8, &d, id, false);
        errdefer gpa.free(out);
        if (d.selection) |*s| {
            var keys: std.ArrayList(tile.Key) = .empty;
            defer keys.deinit(gpa);
            try keys.ensureTotalCapacity(gpa, n.pixels.tiles.count());
            var it = n.pixels.tiles.keyIterator();
            while (it.next()) |key| keys.appendAssumeCapacity(key.*);
            const sel_buf = try gpa.alloc(u8, tile.size * tile.size);
            defer gpa.free(sel_buf);
            for (keys.items) |key| {
                const r: tile.Rect = .{ .x = key.x * tile.size, .y = key.y * tile.size, .w = tile.size, .h = tile.size };
                s.read(.{ .x = r.x + n.x, .y = r.y + n.y, .w = r.w, .h = r.h }, sel_buf);
                if (std.mem.allEqual(u8, sel_buf, 0)) continue;
                const t = try n.pixels.writable(gpa, key);
                if (d.deep) try t.deepen(gpa);
                for (sel_buf, 0..) |v, i| {
                    if (v == 0) continue;
                    const a: u16 = @intCast((@as(u32, t.wide(i * 4 + 3)) * (255 - v) + 127) / 255);
                    if (a == 0 or (!d.deep and tile.narrow(a) == 0)) {
                        for (0..4) |c| t.set(i * 4 + c, 0);
                    } else {
                        t.set(i * 4 + 3, a);
                    }
                }
            }
            n.pixels.trim(gpa);
        } else {
            n.pixels.deinit(gpa);
            n.pixels = .{ .bpp = 4, .deep = d.deep };
        }
        try style.refresh(gpa, &d);
        break :blk out;
    };
    errdefer gpa.free(out);
    try session.commit(d, "Cut", 0);
    setResult(out);
}

/// Copies the active layer (or the merged visible image when `merged` is 1, or a mask/selection plane via `target`)
/// into a 16-byte `[x, y, w, h]` header followed by PNG bytes. When `cut` is 1, erases what was copied in an undoable step.
pub export fn ws_copy(id: u32, merged: u32, cut: u32, target: u32) u32 {
    spare();
    defer spend();
    const which = copyTarget(target) catch |e| return finish(e);
    return finish(copyPixels(id, merged != 0, cut != 0, which));
}

fn pastePng(bytes: []const u8, name: []const u8, at: ?[2]i32, mode: PlaceMode) doc.Error!void {
    var p = try png.read(gpa, bytes);
    defer p.deinit(gpa);
    if (exif.find(bytes)) |i| {
        p = if (p.wide.len > 0) try tiff.upright(gpa, u16, p, tiff.orientation(i)) else try tiff.upright(gpa, u8, p, tiff.orientation(i));
    }
    try placeImage(p.px, p.wide, p.w, p.h, name, at, true, mode, bytes);
}

pub export fn ws_paste_png(ptr: ?[*]const u8, len: usize, name: ?[*]const u8, name_len: usize, x: i32, y: i32, place: u32, mode_raw: u32) u32 {
    spare();
    defer spend();
    const mode = placeMode(mode_raw) catch |e| return finish(e);
    if (place != 0 and (@abs(@as(i64, x)) > 1 << 20 or @abs(@as(i64, y)) > 1 << 20)) return finish(error.InvalidParams);
    const at: ?[2]i32 = if (place != 0) .{ x, y } else null;
    return finish(pastePng(slice(ptr, len), slice(name, name_len), at, mode));
}

pub export fn ws_paste_image(ptr: ?[*]const u8, w: i32, h: i32, name: ?[*]const u8, name_len: usize, x: i32, y: i32, place: u32, mode_raw: u32) u32 {
    spare();
    defer spend();
    doc.checkSize(w, h) catch |e| return finish(e);
    const mode = placeMode(mode_raw) catch |e| return finish(e);
    if (place != 0 and (@abs(@as(i64, x)) > 1 << 20 or @abs(@as(i64, y)) > 1 << 20)) return finish(error.InvalidParams);
    const at: ?[2]i32 = if (place != 0) .{ x, y } else null;
    return finish(placeImage(slice(ptr, @intCast(w * h * 4)), &.{}, w, h, slice(name, name_len), at, true, mode, ""));
}

const CopyLayersParams = struct { id: u32 = 0, also: []const u32 = &.{} };

fn copyLayers(bytes: []const u8, cut: bool) doc.Error!void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const p = std.json.parseFromSliceLeaky(CopyLayersParams, arena.allocator(), bytes, .{}) catch return error.InvalidParams;
    const src = try session.visible();
    var chosen: std.ArrayList(u32) = .empty;
    defer chosen.deinit(gpa);
    const primary = if (p.id != 0) p.id else src.active;
    if (primary != 0) {
        _ = try src.node(primary);
        try chosen.append(gpa, primary);
    }
    for (p.also) |other| {
        _ = try src.node(other);
        if (std.mem.indexOfScalar(u32, chosen.items, other) == null) try chosen.append(gpa, other);
    }
    // Keep only top-level chosen nodes (excluding descendants of another chosen node), in stacking order.
    var roots: std.ArrayList(u32) = .empty;
    defer roots.deinit(gpa);
    for (src.nodes.items) |n| {
        if (std.mem.indexOfScalar(u32, chosen.items, n.id) == null) continue;
        var nested = false;
        for (chosen.items) |other| if (other != n.id and src.inside(n.id, other)) {
            nested = true;
            break;
        };
        if (!nested) try roots.append(gpa, n.id);
    }
    if (roots.items.len == 0) return error.NothingToCopy;
    if (cut) {
        for (roots.items) |rid| {
            var at = rid;
            while (at != 0) {
                const a = try src.node(at);
                if (a.locked) return error.LayerLocked;
                at = a.parent;
            }
        }
    }
    var clip: Document = .{ .w = src.w, .h = src.h, .deep = src.deep, .next_id = src.next_id };
    defer clip.deinit(gpa);
    for (src.nodes.items) |*n| {
        var keep = false;
        var is_root = false;
        for (roots.items) |rid| {
            if (n.id == rid) {
                keep = true;
                is_root = true;
                break;
            }
            if (src.inside(n.id, rid)) {
                keep = true;
                break;
            }
        }
        if (!keep) continue;
        var c = try n.clone(gpa);
        errdefer c.deinit(gpa);
        if (is_root) {
            c.parent = 0;
            c.clip = false;
        }
        c.link = 0;
        try clip.nodes.append(gpa, c);
    }
    const out = try format.save(gpa, &clip, .raw);
    errdefer gpa.free(out);
    if (cut) {
        try session.idle();
        var d = try (try session.open()).current().clone(gpa);
        {
            errdefer d.deinit(gpa);
            var fallback_parent: u32 = 0;
            var fallback_at: usize = 0;
            if (d.index(roots.items[0])) |at| {
                fallback_parent = d.nodes.items[at].parent;
                fallback_at = at;
            } else |_| {}
            for (roots.items) |rid| d.remove(gpa, rid);
            if (d.node(d.active)) |_| {} else |_| {
                d.active = fallback_parent;
                for (d.nodes.items, 0..) |n, i| {
                    if (n.parent == fallback_parent and (i < fallback_at or d.active == fallback_parent)) d.active = n.id;
                }
                if (d.active == 0 and d.nodes.items.len > 0) d.active = d.nodes.items[d.nodes.items.len - 1].id;
            }
            try style.refresh(gpa, &d);
        }
        try session.commit(d, "Cut", 0);
    }
    setResult(out);
}

/// Copies one or more editable layers (shapes, paths, text, groups, styles, masks) in native format.
/// When `cut` is 1, removes the copied layers in an undoable step.
pub export fn ws_copy_layers(ptr: ?[*]const u8, len: usize, cut: u32) u32 {
    spare();
    defer spend();
    return finish(copyLayers(slice(ptr, len), cut != 0));
}

fn pasteLayers(bytes: []const u8) doc.Error!void {
    try session.idle();
    var clip = try format.load(gpa, bytes);
    defer clip.deinit(gpa);
    if (clip.nodes.items.len == 0) return error.NothingToCopy;
    var d = try (try session.open()).current().clone(gpa);
    var pasted_roots: std.ArrayList(u32) = .empty;
    defer pasted_roots.deinit(gpa);
    {
        errdefer d.deinit(gpa);
        if (d.nodes.items.len + clip.nodes.items.len > doc.max_nodes) return error.TooLarge;
        var parent: u32 = 0;
        var pos = d.nodes.items.len;
        if (d.active != 0) {
            const at = try d.index(d.active);
            parent = d.nodes.items[at].parent;
            pos = at + 1;
        }
        const joins = if (pos > 0 and d.active != 0) (if (d.above(pos - 1)) |i| d.base(i) != null else false) else false;
        var map: std.ArrayList([2]u32) = .empty;
        defer map.deinit(gpa);
        try map.ensureTotalCapacity(gpa, clip.nodes.items.len);
        for (clip.nodes.items) |n| {
            map.appendAssumeCapacity(.{ n.id, d.next_id });
            d.next_id += 1;
        }
        try d.nodes.ensureUnusedCapacity(gpa, clip.nodes.items.len);
        for (clip.nodes.items, 0..) |*n, idx| {
            var c = try n.clone(gpa);
            errdefer c.deinit(gpa);
            c.id = map.items[idx][1];
            c.link = 0;
            if (c.parent == 0) {
                c.parent = parent;
                c.clip = c.clip or joins;
                try pasted_roots.append(gpa, c.id);
                d.active = c.id;
            } else {
                for (map.items) |pair| if (pair[0] == c.parent) {
                    c.parent = pair[1];
                    break;
                };
            }
            d.nodes.insertAssumeCapacity(pos, c);
            pos += 1;
        }
        for (d.nodes.items) |m| if (d.depth(m.id) > doc.max_depth) return error.TooLarge;
        if (clip.deep != d.deep) try d.settle(gpa);
        try style.refresh(gpa, &d);
    }
    try session.commit(d, "Paste", 0);
    try json(pasted_roots.items);
}

/// Pastes editable layers previously copied with `ws_copy_layers` into the active document, returning the new root layer ids as JSON.
pub export fn ws_paste_layers(ptr: ?[*]const u8, len: usize) u32 {
    spare();
    defer spend();
    return finish(pasteLayers(slice(ptr, len)));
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

fn copyMeta(bytes: []const u8) [4]i32 {
    var out: [4]i32 = undefined;
    for (&out, 0..) |*v, i| v.* = std.mem.readInt(i32, bytes[i * 4 ..][0..4], .little);
    return out;
}

test "copy, cut, copy merged and paste" {
    defer reset();
    const run = struct {
        fn call(s: []const u8) !void {
            try std.testing.expectEqual(0, ws_command(s.ptr, s.len));
        }
        fn px(x: i32, y: i32) ![4]u8 {
            try std.testing.expectEqual(0, ws_composite(x, y, 1, 1));
            return result[0..4].*;
        }
    };
    try run.call("{\"name\":\"document.create\",\"params\":{\"width\":40,\"height\":30,\"background\":[10,20,30]}}");
    // Copy a selected rectangle from the background.
    try run.call("{\"name\":\"select.rectangle\",\"params\":{\"x\":5,\"y\":6,\"width\":10,\"height\":8}}");
    try std.testing.expectEqual(0, ws_copy(1, 0, 0, 0));
    try std.testing.expectEqual([4]i32{ 5, 6, 10, 8 }, copyMeta(result));
    const copied = try gpa.dupe(u8, result[16..]);
    defer gpa.free(copied);
    // Cut the same selection; pixels inside vanish, pixels outside stay.
    try std.testing.expectEqual(0, ws_copy(1, 0, 1, 0));
    try std.testing.expectEqual([4]i32{ 5, 6, 10, 8 }, copyMeta(result));
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, try run.px(7, 8));
    try std.testing.expectEqual([4]u8{ 10, 20, 30, 255 }, try run.px(0, 0));
    // Paste restores the cut pixels on a new layer at (5, 6).
    try std.testing.expectEqual(0, ws_paste_png(copied.ptr, copied.len, null, 0, 5, 6, 1, 0));
    try std.testing.expectEqual([4]u8{ 10, 20, 30, 255 }, try run.px(7, 8));
    try std.testing.expectEqual([4]u8{ 10, 20, 30, 255 }, try run.px(14, 13));
    // Undo removes the pasted layer, second undo brings back the cut pixels.
    try run.call("{\"name\":\"history.undo\"}");
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, try run.px(7, 8));
    try run.call("{\"name\":\"history.undo\"}");
    try std.testing.expectEqual([4]u8{ 10, 20, 30, 255 }, try run.px(7, 8));
    // Copy merged combines visible layers.
    try run.call("{\"name\":\"layer.add\"}");
    try run.call("{\"name\":\"paint.fill\",\"params\":{\"layer\":2,\"color\":[200,100,50],\"opacity\":0.5}}");
    try std.testing.expectEqual(0, ws_copy(0, 1, 0, 0));
    try std.testing.expectEqual([4]i32{ 5, 6, 10, 8 }, copyMeta(result));
    const merged_png = try gpa.dupe(u8, result[16..]);
    defer gpa.free(merged_png);
    const merged_px = try run.px(7, 8);
    // Paste as a new document when requested, and verify the merged pixel survived.
    try std.testing.expectEqual(0, ws_paste_png(merged_png.ptr, merged_png.len, null, 0, 0, 0, 0, 1));
    try std.testing.expectEqual(merged_px, try run.px(2, 2));
    // Cut without selection clears the whole active layer and errors when empty.
    try std.testing.expectEqual(0, ws_copy(1, 0, 1, 0));
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, try run.px(2, 2));
    try std.testing.expectEqual(1, ws_copy(1, 0, 0, 0));
    try std.testing.expect(std.mem.indexOf(u8, result, "NothingToCopy") != null);
}

test "copy and cut checks, masks, groups and 16-bit precision" {
    defer reset();
    const run = struct {
        fn call(s: []const u8) !void {
            try std.testing.expectEqual(0, ws_command(s.ptr, s.len));
        }
    };
    try run.call("{\"name\":\"document.create\",\"params\":{\"width\":20,\"height\":20,\"background\":[40,80,120]}}");
    // Adjustment layer cannot be copied.
    try run.call("{\"name\":\"layer.add_adjustment\",\"params\":{\"settings\":{\"invert\":{}}}}");
    try std.testing.expectEqual(1, ws_copy(2, 0, 0, 0));
    try std.testing.expect(std.mem.indexOf(u8, result, "NotPaintable") != null);
    // Locked layer can be copied, but not cut.
    try run.call("{\"name\":\"layer.set\",\"params\":{\"id\":1,\"locked\":true}}");
    try std.testing.expectEqual(0, ws_copy(1, 0, 0, 0));
    try std.testing.expectEqual(1, ws_copy(1, 0, 1, 0));
    try std.testing.expect(std.mem.indexOf(u8, result, "LayerLocked") != null);
    try run.call("{\"name\":\"layer.set\",\"params\":{\"id\":1,\"locked\":false,\"lock_alpha\":true}}");
    try std.testing.expectEqual(1, ws_copy(1, 0, 1, 0));
    try std.testing.expect(std.mem.indexOf(u8, result, "AlphaLocked") != null);
    // Mask limits what is copied and tightens bounds.
    try run.call("{\"name\":\"layer.set\",\"params\":{\"id\":1,\"lock_alpha\":false}}");
    try run.call("{\"name\":\"select.rectangle\",\"params\":{\"x\":3,\"y\":4,\"width\":6,\"height\":5}}");
    try run.call("{\"name\":\"mask.add\",\"params\":{\"id\":1}}");
    try run.call("{\"name\":\"select.none\"}");
    try std.testing.expectEqual(0, ws_copy(1, 0, 0, 0));
    try std.testing.expectEqual([4]i32{ 3, 4, 6, 5 }, copyMeta(result));
    // Group layer can be copied.
    try run.call("{\"name\":\"layer.group\",\"params\":{\"id\":1}}");
    const group_id = (try session.open()).current().active;
    try std.testing.expectEqual(0, ws_copy(group_id, 0, 0, 0));
    try std.testing.expectEqual([4]i32{ 3, 4, 6, 5 }, copyMeta(result));
    // Paste outside canvas centers in the target document.
    const png_copy = try gpa.dupe(u8, result[16..]);
    defer gpa.free(png_copy);
    try std.testing.expectEqual(0, ws_paste_png(png_copy.ptr, png_copy.len, null, 0, 500, 500, 1, 0));
    const pasted = try (try session.open()).current().node((try session.open()).current().active);
    try std.testing.expectEqual(7, pasted.x);
    try std.testing.expectEqual(7, pasted.y);
    // 16-bit copy and paste keeps 16-bit depth.
    try run.call("{\"name\":\"document.set_depth\",\"params\":{\"bits\":16}}");
    try std.testing.expectEqual(0, ws_copy(pasted.id, 0, 0, 0));
    const info = try probe.probe(result[16..]);
    try std.testing.expectEqual(16, info.bits);
}

test "paste into selection, mask clipboard and editable layer clipboard" {
    defer reset();
    const run = struct {
        fn call(s: []const u8) !void {
            try std.testing.expectEqual(0, ws_command(s.ptr, s.len));
        }
        fn px(x: i32, y: i32) ![4]u8 {
            try std.testing.expectEqual(0, ws_composite(x, y, 1, 1));
            return result[0..4].*;
        }
    };
    try run.call("{\"name\":\"document.create\",\"params\":{\"width\":40,\"height\":30,\"background\":[20,40,60]}}");
    // Copy the whole 40x30 red fill, then paste into a 10x10 selection.
    try run.call("{\"name\":\"layer.add\"}");
    try run.call("{\"name\":\"paint.fill\",\"params\":{\"layer\":2,\"color\":[220,30,40]}}");
    try std.testing.expectEqual(0, ws_copy(2, 0, 0, 0));
    const red_png = try gpa.dupe(u8, result[16..]);
    defer gpa.free(red_png);
    try run.call("{\"name\":\"layer.delete\",\"params\":{\"id\":2}}");
    try run.call("{\"name\":\"select.rectangle\",\"params\":{\"x\":10,\"y\":8,\"width\":10,\"height\":10}}");
    try std.testing.expectEqual(0, ws_paste_png(red_png.ptr, red_png.len, null, 0, 0, 0, 0, @intFromEnum(PlaceMode.into_selection)));
    // Inside selection shows red; outside shows background because of the mask.
    try std.testing.expectEqual([4]u8{ 220, 30, 40, 255 }, try run.px(14, 12));
    try std.testing.expectEqual([4]u8{ 20, 40, 60, 255 }, try run.px(2, 2));
    // Copy the layer mask from the pasted layer, cut it, and paste it onto a fresh masked layer.
    try run.call("{\"name\":\"select.none\"}");
    const masked_id = (try session.open()).current().active;
    try std.testing.expectEqual(0, ws_copy(masked_id, 0, 1, @intFromEnum(paint.Target.mask)));
    const mask_png = try gpa.dupe(u8, result[16..]);
    defer gpa.free(mask_png);
    // Cutting the mask hid the red layer completely.
    try std.testing.expectEqual([4]u8{ 20, 40, 60, 255 }, try run.px(14, 12));
    // Pasting the mask back restores visibility inside (10..20, 8..18).
    try std.testing.expectEqual(0, ws_paste_png(mask_png.ptr, mask_png.len, null, 0, 0, 0, 1, @intFromEnum(PlaceMode.mask)));
    try std.testing.expectEqual([4]u8{ 220, 30, 40, 255 }, try run.px(14, 12));
    try std.testing.expectEqual([4]u8{ 20, 40, 60, 255 }, try run.px(2, 2));
    // Copy and paste editable vector shapes across documents.
    try run.call("{\"name\":\"layer.add_shape\",\"params\":{\"x\":4,\"y\":4,\"shape\":{\"kind\":\"rectangle\",\"width\":12,\"height\":8,\"fill\":[0,200,0]}}}");
    const shape_id = (try session.open()).current().active;
    var req_buf: [64]u8 = undefined;
    const req = try std.fmt.bufPrint(&req_buf, "{{\"id\":{d}}}", .{shape_id});
    try std.testing.expectEqual(0, ws_copy_layers(req.ptr, req.len, 1));
    const layer_clip = try gpa.dupe(u8, result);
    defer gpa.free(layer_clip);
    // Cut removed the shape from the first document.
    try std.testing.expectError(error.NoSuchLayer, (try session.open()).current().node(shape_id));
    // Create a second document and paste the editable shape there.
    try run.call("{\"name\":\"document.create\",\"params\":{\"width\":40,\"height\":30,\"background\":[0,0,0]}}");
    try std.testing.expectEqual(0, ws_paste_layers(layer_clip.ptr, layer_clip.len));
    const pasted_shape = try (try session.open()).current().node((try session.open()).current().active);
    try std.testing.expect(pasted_shape.source != null and pasted_shape.source.?.what == .shape);
    try std.testing.expectEqual([4]u8{ 0, 200, 0, 255 }, try run.px(8, 8));
}
