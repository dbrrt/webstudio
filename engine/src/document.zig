//! A document: an ordered list of nodes that form a tree through parent ids.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tile = @import("tile.zig");
const Flat = @import("flat.zig").Flat;
const Plane = tile.Plane;
const Mode = @import("blend.zig").Mode;
const Adjustment = @import("adjust.zig").Adjustment;
const Source = @import("source.zig").Source;
const Covered = @import("source.zig").Covered;
const style = @import("style.zig");
const lookup = @import("lookup.zig");
const kept = @import("kept.zig");

pub const max_side = 16384;
pub const max_pixels = 100_000_000;
pub const max_nodes = 4096;
pub const max_depth = 32;

pub const Error = error{
    OutOfMemory,
    TooLarge,
    NoDocument,
    NoSuchLayer,
    NotPaintable,
    LayerHidden,
    LayerLocked,
    InvalidParams,
    UnknownCommand,
    NoSelection,
    NoMask,
    NothingToUndo,
    NothingToRedo,
    BadFile,
    Unsupported,
    Busy,
    Working,
    Generated,
    NoFont,
    NothingBelow,
    Empty,
    Clipped,
    TooManyFilters,
    NotThen,
    TooManySaved,
    NoSuchSelection,
    NoSubject,
    PixelsLocked,
    AlphaLocked,
    PositionLocked,
    TooManyVersions,
    NoSuchVersion,
    NoSuchPattern,
    OpenPath,
    NoLetters,
    ManyColors,
    LongText,
    NothingShown,
    NothingToCopy,
};

pub fn checkSize(w: i64, h: i64) Error!void {
    if (w < 1 or h < 1) return error.InvalidParams;
    if (w > max_side or h > max_side or w * h > max_pixels) return error.TooLarge;
}

pub const Kind = enum { pixel, group, adjustment };

/// Only for finding layers again.
pub const Label = enum { none, red, orange, yellow, green, blue, violet, gray };

/// How the layers looked at one time.
pub const Version = struct {
    name: []const u8,
    layers: []const Look,

    pub const Look = struct {
        id: u32,
        visible: bool,
        opacity: f32,
        fill: f32,
        mode: Mode,
        through: bool,
        mask_enabled: bool,
        style: ?style.Style,
        /// Missing once the pixels were turned or scaled, because they have no earlier position then.
        at: ?[2]i32,
    };

    fn valid(v: *const Version) bool {
        if (v.name.len == 0 or v.name.len > 255 or !std.unicode.utf8ValidateSlice(v.name) or v.layers.len > max_nodes) return false;
        for (v.layers) |l| {
            if (!(l.opacity >= 0 and l.opacity <= 1 and l.fill >= 0 and l.fill <= 1)) return false;
            if (l.style) |s| if (!s.valid()) return false;
            if (l.at) |p| if (@abs(@as(i64, p[0])) > 1 << 20 or @abs(@as(i64, p[1])) > 1 << 20) return false;
        }
        return true;
    }

    fn clone(v: *const Version, gpa: Allocator) !Version {
        const name = try gpa.dupe(u8, v.name);
        errdefer gpa.free(name);
        return .{ .name = name, .layers = try gpa.dupe(Look, v.layers) };
    }

    pub fn deinit(v: *Version, gpa: Allocator) void {
        gpa.free(v.name);
        gpa.free(v.layers);
    }
};
pub const max_versions = 64;

pub const Node = struct {
    id: u32,
    parent: u32 = 0,
    kind: Kind,
    /// Owned.
    name: []u8,
    visible: bool = true,
    locked: bool = false,
    /// Partial locks: painting keeps the transparency, pixels stay, or the position stays.
    lock_alpha: bool = false,
    lock_pixels: bool = false,
    lock_position: bool = false,
    label: Label = .none,
    /// Layers with the same number other than 0 move together.
    link: u32 = 0,
    /// For layers that are frames of an animation, how long they are shown, in milliseconds.
    delay: u32 = 0,
    opacity: f32 = 1,
    /// Opacity of a pixel layer without its effects.
    fill: f32 = 1,
    mode: Mode = .normal,
    /// Shows only where the layer below does; see `Document.base`.
    clip: bool = false,
    /// For groups: what is inside works directly on what lies below the group. Where the group is clipped or
    /// others are clipped to it, it is an image of its own regardless.
    through: bool = false,
    x: i32 = 0,
    y: i32 = 0,
    pixels: Plane = .{ .bpp = 4 },
    mask: ?Plane = null,
    mask_enabled: bool = true,
    adjustment: ?Adjustment = null,
    /// The colors of a lookup table, see `lookup.Cube`, or the pattern of a fill layer.
    table: ?Plane = null,
    /// For shapes and text, what the pixels are drawn from.
    source: ?Source = null,
    /// For fill layers, what `pixels` was drawn for.
    covered: ?Covered = null,
    /// Filters that apply in this order and stay editable. Owned.
    filters: []kept.Kept = &.{},
    /// Where they apply; everywhere without one.
    filter_mask: ?Plane = null,
    /// What they make of the pixels, as up to date as `drawn`. Null when none is on.
    result: ?kept.Result = null,
    style: ?style.Style = null,
    /// For groups with a style: what is in them, as up to date as `drawn`.
    flat: ?Flat = null,
    /// The pattern of `style`.
    texture: ?Plane = null,
    /// Up to date with `style` and `pixels` after every command, and whenever a stroke is looked at.
    drawn: ?style.Drawn = null,

    pub fn deinit(n: *Node, gpa: Allocator) void {
        gpa.free(n.name);
        n.pixels.deinit(gpa);
        if (n.mask) |*m| m.deinit(gpa);
        if (n.table) |*p| p.deinit(gpa);
        if (n.source) |*s| s.deinit(gpa);
        if (n.texture) |*p| p.deinit(gpa);
        n.clearFilters(gpa);
        if (n.drawn) |*s| s.deinit(gpa);
        if (n.flat) |*f| f.deinit(gpa);
    }

    pub fn clone(n: *const Node, gpa: Allocator) !Node {
        var c = n.*;
        c.name = try gpa.dupe(u8, n.name);
        errdefer gpa.free(c.name);
        c.pixels = try n.pixels.clone(gpa);
        errdefer c.pixels.deinit(gpa);
        c.mask = if (n.mask) |*m| try m.clone(gpa) else null;
        errdefer if (c.mask) |*m| m.deinit(gpa);
        c.table = if (n.table) |*p| try p.clone(gpa) else null;
        errdefer if (c.table) |*p| p.deinit(gpa);
        c.source = if (n.source) |s| try s.clone(gpa) else null;
        errdefer if (c.source) |*s| s.deinit(gpa);
        c.texture = if (n.texture) |*p| try p.clone(gpa) else null;
        errdefer if (c.texture) |*p| p.deinit(gpa);
        c.filters = try gpa.dupe(kept.Kept, n.filters);
        errdefer gpa.free(c.filters);
        c.filter_mask = if (n.filter_mask) |*m| try m.clone(gpa) else null;
        errdefer if (c.filter_mask) |*m| m.deinit(gpa);
        c.result = if (n.result) |*r| try r.clone(gpa) else null;
        errdefer if (c.result) |*r| r.deinit(gpa);
        c.drawn = if (n.drawn) |*s| try s.clone(gpa) else null;
        errdefer if (c.drawn) |*s| s.deinit(gpa);
        if (n.flat) |*f| c.flat = try f.clone(gpa);
        return c;
    }

    /// Drops what is drawn from the pixels, so that all of it is drawn again.
    pub fn forget(n: *Node, gpa: Allocator) void {
        if (n.result) |*r| r.deinit(gpa);
        if (n.drawn) |*s| s.deinit(gpa);
        if (n.flat) |*f| f.deinit(gpa);
        n.result = null;
        n.drawn = null;
        n.flat = null;
    }

    pub fn clearFilters(n: *Node, gpa: Allocator) void {
        gpa.free(n.filters);
        n.filters = &.{};
        if (n.filter_mask) |*m| m.deinit(gpa);
        n.filter_mask = null;
        if (n.result) |*r| r.deinit(gpa);
        n.result = null;
    }

    /// The pixels with the kept filters, but without the style.
    pub fn shown(n: *const Node) *const Plane {
        if (n.flat) |*f| return &f.plane;
        return if (n.result) |*r| r.plane() else &n.pixels;
    }

    /// What is drawn on top of the effects.
    pub fn face(n: *const Node) *const Plane {
        if (n.drawn) |*s| if (s.face) |*f| return f;
        return n.shown();
    }

    /// How much of what `drawn` or `pixels` holds shows, before opacity. A face has it applied already.
    pub fn faceFill(n: *const Node) f32 {
        return if (n.drawn) |*s| (if (s.face != null) 1 else n.fill) else n.fill;
    }

    pub fn cube(n: *const Node) ?lookup.Cube {
        const a = n.adjustment orelse return null;
        return if (a == .lookup) lookup.Cube.of(a.lookup, if (n.table) |*p| p else return null) else null;
    }

    pub fn setName(n: *Node, gpa: Allocator, name: []const u8) !void {
        if (name.len == 0 or name.len > 255 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidParams;
        const copy = try gpa.dupe(u8, name);
        gpa.free(n.name);
        n.name = copy;
    }
};

/// A selection that is kept under a name.
pub const Saved = struct {
    name: []u8,
    plane: Plane,

    pub fn deinit(s: *Saved, gpa: Allocator) void {
        gpa.free(s.name);
        s.plane.deinit(gpa);
    }
};
pub const max_saved = 64;

/// A line across the whole image that layers can be placed at. It is never part of the picture.
pub const Guide = struct {
    /// With x, it runs down at a distance from the left.
    axis: enum { x, y },
    at: i32,

    pub fn valid(g: Guide) bool {
        return @abs(@as(i64, g.at)) <= 1 << 20;
    }
};
pub const max_guides = 200;
/// The longest time of a frame, which is what GIF can hold.
pub const max_delay = 655_350;

/// An area of the image that is exported as a file of its own.
pub const Slice = struct {
    name: []const u8,
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn valid(s: Slice) bool {
        if (s.name.len == 0 or s.name.len > 255 or !std.unicode.utf8ValidateSlice(s.name)) return false;
        return @abs(@as(i64, s.x)) <= 1 << 20 and @abs(@as(i64, s.y)) <= 1 << 20 and s.width > 0 and s.height > 0 and s.width <= max_side and s.height <= max_side;
    }
};
pub const max_slices = 1000;

/// The names of new layers in the language of the interface; see `ws_words`.
pub var words: std.StringArrayHashMapUnmanaged([]const u8) = .empty;

pub fn word(english: []const u8) []const u8 {
    return words.get(english) orelse english;
}

pub const Document = struct {
    w: i32,
    h: i32,
    nodes: std.ArrayList(Node) = .empty,
    active: u32 = 0,
    next_id: u32 = 1,
    selection: ?Plane = null,
    saved: std.ArrayList(Saved) = .empty,
    versions: std.ArrayList(Version) = .empty,
    guides: std.ArrayList(Guide) = .empty,
    /// The names belong to the document.
    slices: std.ArrayList(Slice) = .empty,
    /// Photo information, see `exif.zig`. Owned.
    info: []u8 = &.{},
    /// Whether layers and masks keep 16 bits. Selections always have 8.
    deep: bool = false,

    /// Gives every layer and mask the document's number of bits.
    pub fn settle(d: *Document, gpa: Allocator) !void {
        for (d.nodes.items) |*n| {
            // `source.refresh` draws fill layers again when this differs.
            if (n.source == null or n.source.?.what != .cover) try n.pixels.setDeep(gpa, d.deep);
            for ([2]*?Plane{ &n.mask, &n.filter_mask }) |m| if (m.*) |*p| try p.setDeep(gpa, d.deep);
        }
    }

    pub fn deinit(d: *Document, gpa: Allocator) void {
        for (d.nodes.items) |*n| n.deinit(gpa);
        d.nodes.deinit(gpa);
        if (d.selection) |*s| s.deinit(gpa);
        for (d.saved.items) |*s| s.deinit(gpa);
        d.saved.deinit(gpa);
        for (d.versions.items) |*v| v.deinit(gpa);
        d.versions.deinit(gpa);
        d.guides.deinit(gpa);
        for (d.slices.items) |s| gpa.free(s.name);
        d.slices.deinit(gpa);
        gpa.free(d.info);
        d.* = undefined;
    }

    pub fn clone(d: *const Document, gpa: Allocator) !Document {
        var c = d.*;
        c.nodes = .empty;
        c.selection = null;
        c.saved = .empty;
        c.versions = .empty;
        c.guides = .empty;
        c.slices = .empty;
        c.info = &.{};
        errdefer c.deinit(gpa);
        try c.guides.appendSlice(gpa, d.guides.items);
        try c.setSlices(gpa, d.slices.items);
        c.info = try gpa.dupe(u8, d.info);
        try c.nodes.ensureTotalCapacity(gpa, d.nodes.items.len);
        for (d.nodes.items) |*n| c.nodes.appendAssumeCapacity(try n.clone(gpa));
        if (d.selection) |*s| c.selection = try s.clone(gpa);
        try c.saved.ensureTotalCapacity(gpa, d.saved.items.len);
        for (d.saved.items) |*s| try c.save(gpa, s.name, &s.plane);
        try c.versions.ensureTotalCapacity(gpa, d.versions.items.len);
        for (d.versions.items) |*v| c.versions.appendAssumeCapacity(try v.clone(gpa));
        return c;
    }

    /// Replaces all slices with copies of these. Without enough memory, nothing changes.
    pub fn setSlices(d: *Document, gpa: Allocator, slices: []const Slice) !void {
        var new: std.ArrayList(Slice) = .empty;
        errdefer {
            for (new.items) |s| gpa.free(s.name);
            new.deinit(gpa);
        }
        try new.ensureTotalCapacity(gpa, slices.len);
        for (slices) |s| {
            var own = s;
            own.name = try gpa.dupe(u8, s.name);
            new.appendAssumeCapacity(own);
        }
        for (d.slices.items) |old| gpa.free(old.name);
        d.slices.deinit(gpa);
        d.slices = new;
    }

    pub fn version(d: *const Document, name: []const u8) ?usize {
        for (d.versions.items, 0..) |*v, i| if (std.mem.eql(u8, v.name, name)) return i;
        return null;
    }

    /// Keeps a copy of a version, in place of an earlier one with the same name.
    pub fn keepVersion(d: *Document, gpa: Allocator, v: Version) Error!void {
        if (!v.valid()) return error.InvalidParams;
        const old = d.version(v.name);
        if (old == null and d.versions.items.len >= max_versions) return error.TooManyVersions;
        try d.versions.ensureUnusedCapacity(gpa, 1);
        const own = try v.clone(gpa);
        if (old) |i| {
            d.versions.items[i].deinit(gpa);
            d.versions.items[i] = own;
        } else d.versions.appendAssumeCapacity(own);
    }

    /// Changes the positions that versions remember, for one layer or for all when `id` is 0.
    pub fn shiftVersions(d: *Document, id: u32, by: ?[2]i32) void {
        for (d.versions.items) |*v| for (@constCast(v.layers)) |*l| {
            if (id != 0 and l.id != id) continue;
            l.at = if (by) |b| (if (l.at) |p| .{ p[0] + b[0], p[1] + b[1] } else null) else null;
        };
    }

    pub fn find(d: *const Document, name: []const u8) ?*Saved {
        for (d.saved.items) |*s| if (std.mem.eql(u8, s.name, name)) return s;
        return null;
    }

    /// Keeps a copy of a selection, in place of an earlier one with the same name.
    pub fn save(d: *Document, gpa: Allocator, name: []const u8, plane: *const Plane) Error!void {
        if (name.len == 0 or name.len > 255 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidParams;
        if (d.find(name)) |s| {
            const p = try plane.clone(gpa);
            s.plane.deinit(gpa);
            s.plane = p;
            return;
        }
        if (d.saved.items.len >= max_saved) return error.TooManySaved;
        try d.saved.ensureUnusedCapacity(gpa, 1);
        const own = try gpa.dupe(u8, name);
        errdefer gpa.free(own);
        d.saved.appendAssumeCapacity(.{ .name = own, .plane = try plane.clone(gpa) });
    }

    pub fn canvas(d: *const Document) tile.Rect {
        return .{ .x = 0, .y = 0, .w = d.w, .h = d.h };
    }

    pub fn index(d: *const Document, id: u32) Error!usize {
        for (d.nodes.items, 0..) |n, i| if (n.id == id) return i;
        return error.NoSuchLayer;
    }

    pub fn node(d: *const Document, id: u32) Error!*Node {
        return &d.nodes.items[try d.index(id)];
    }

    pub fn depth(d: *const Document, id: u32) usize {
        var n: usize = 0;
        var at = id;
        while (at != 0 and n <= max_nodes) : (n += 1) at = (d.node(at) catch return n).parent;
        return n;
    }

    /// Whether `id` is `ancestor` or lies inside it.
    pub fn inside(d: *const Document, id: u32, ancestor: u32) bool {
        var at = id;
        while (at != 0) {
            if (at == ancestor) return true;
            at = (d.node(at) catch return false).parent;
        }
        return false;
    }

    /// The next node above or below the one at `i`, inside the same parent.
    fn beside(d: *const Document, i: usize, up: bool) ?usize {
        var j = i;
        while (if (up) j + 1 < d.nodes.items.len else j > 0) {
            j = if (up) j + 1 else j - 1;
            if (d.nodes.items[j].parent == d.nodes.items[i].parent) return j;
        }
        return null;
    }

    pub fn above(d: *const Document, i: usize) ?usize {
        return d.beside(i, true);
    }

    pub fn below(d: *const Document, i: usize) ?usize {
        return d.beside(i, false);
    }

    /// What the node at `i` is clipped to: the nearest sibling below that is not clipped. Without one, or
    /// where that is an adjustment, clipping has no effect.
    pub fn base(d: *const Document, i: usize) ?usize {
        if (!d.nodes.items[i].clip) return null;
        var at = d.below(i);
        while (at) |j| : (at = d.below(j)) {
            const n = &d.nodes.items[j];
            if (!n.clip) return if (n.kind == .adjustment) null else j;
        }
        return null;
    }

    /// Removes a node and everything inside it. The active node has to be set afterwards.
    pub fn remove(d: *Document, gpa: Allocator, id: u32) void {
        // Contents go first, while parent links still resolve.
        var i: usize = 0;
        while (i < d.nodes.items.len) {
            if (d.nodes.items[i].parent == id) {
                d.remove(gpa, d.nodes.items[i].id);
                i = 0;
            } else i += 1;
        }
        var n = d.nodes.orderedRemove(d.index(id) catch return);
        n.deinit(gpa);
    }

    /// Adds a node directly above the active one and makes it active. Between clipped nodes it is clipped too.
    pub fn add(d: *Document, gpa: Allocator, kind: Kind, name: []const u8) !*Node {
        if (d.nodes.items.len >= max_nodes) return error.TooLarge;
        var parent: u32 = 0;
        var pos = d.nodes.items.len;
        if (d.active != 0) {
            const i = try d.index(d.active);
            parent = d.nodes.items[i].parent;
            pos = i + 1;
        }
        var n: Node = .{ .id = d.next_id, .parent = parent, .kind = kind, .name = try gpa.dupe(u8, name) };
        n.pixels.deep = d.deep;
        errdefer n.deinit(gpa);
        if (d.active != 0) if (d.above(pos - 1)) |j| {
            n.clip = d.nodes.items[j].clip and d.base(j) != null;
        };
        try d.nodes.insert(gpa, pos, n);
        d.next_id += 1;
        d.active = n.id;
        return &d.nodes.items[pos];
    }

    /// Checks everything a loaded file could get wrong about the tree.
    pub fn validate(d: *const Document) Error!void {
        checkSize(d.w, d.h) catch return error.BadFile;
        if (d.nodes.items.len > max_nodes or d.guides.items.len > max_guides) return error.BadFile;
        for (d.guides.items) |g| if (!g.valid()) return error.BadFile;
        for (d.slices.items) |s| if (!s.valid()) return error.BadFile;
        for (d.nodes.items, 0..) |n, i| {
            if (n.id == 0 or n.id >= d.next_id) return error.BadFile;
            for (d.nodes.items[0..i]) |m| if (m.id == n.id) return error.BadFile;
            if (!(n.opacity >= 0 and n.opacity <= 1) or !(n.fill >= 0 and n.fill <= 1)) return error.BadFile;
            if (n.kind != .pixel and n.style == null and n.fill != 1) return error.BadFile;
            if (@abs(@as(i64, n.x)) > 1 << 20 or @abs(@as(i64, n.y)) > 1 << 20) return error.BadFile;
            if ((n.kind == .adjustment) != (n.adjustment != null)) return error.BadFile;
            if (n.adjustment) |a| if (!a.valid()) return error.BadFile;
            const looks = if (n.adjustment) |a| a == .lookup else false;
            const tiled = if (n.source) |s| s.what == .cover and s.what.cover.kind == .pattern else false;
            if ((looks or tiled) != (n.table != null) or looks and n.cube() == null) return error.BadFile;
            if (n.kind != .pixel and n.source != null or n.kind == .adjustment and n.style != null) return error.BadFile;
            if (n.kind != .pixel and n.filters.len > 0 or n.filters.len == 0 and n.filter_mask != null) return error.BadFile;
            if (n.filters.len > kept.max) return error.BadFile;
            for (n.filters) |k| if (!k.filter.valid()) return error.BadFile;
            if (n.source) |*s| if (!s.valid()) return error.BadFile;
            if (n.style) |s| if (!s.valid()) return error.BadFile;
            const dressed = if (n.style) |s| s.pattern != null else false;
            if (dressed != (n.texture != null)) return error.BadFile;
            if (n.parent != 0 and (d.node(n.parent) catch return error.BadFile).kind != .group) return error.BadFile;
            if (d.depth(n.id) > max_depth) return error.BadFile;
        }
        if (d.active != 0) _ = d.index(d.active) catch return error.BadFile;
    }
};
