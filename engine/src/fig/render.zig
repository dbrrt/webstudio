//! CPU render of a FigFool document. This is the picture reference.
const std = @import("std");
const session = @import("session.zig");
const Document = session.Document;
const Error = session.Error;
const Layer = session.Layer;

pub fn frame(d: *const Document, width: u32, height: u32, ox: f32, oy: f32, out: []u8) Error!void {
    return view(d, width, height, ox, oy, 1, .{ 0, 0, 0, 0 }, out);
}

pub fn view(d: *const Document, width: u32, height: u32, ox: f32, oy: f32, zoom: f32, bg: [4]u8, out: []u8) Error!void {
    if (width == 0 or height == 0 or !std.math.isFinite(zoom) or zoom <= 0) return error.InvalidParams;
    const total = @as(usize, width) * @as(usize, height) * 4;
    if (out.len < total) return error.InvalidParams;
    var p: usize = 0;
    while (p < total) : (p += 4) {
        out[p] = bg[0];
        out[p + 1] = bg[1];
        out[p + 2] = bg[2];
        out[p + 3] = bg[3];
    }
    for (d.layers.items) |layer| {
        if (layer.hidden or layer.page != d.active_page) continue;
        if (layer.kind == .group or layer.kind == .slice) continue;
        if (ancestorHidden(d, layer.parent)) continue;
        if (layer.shadow and layer.kind != .text and layer.kind != .pen) {
            paintShadow(d, layer, width, height, ox, oy, zoom, out);
        }
        paint(d, layer, width, height, ox, oy, zoom, out);
    }
}

fn findLayer(d: *const Document, id: u32) ?Layer {
    for (d.layers.items) |l| if (l.id == id) return l;
    return null;
}

fn ancestorHidden(d: *const Document, start_parent: u32) bool {
    var pid = start_parent;
    var steps: usize = 0;
    while (pid != 0 and steps < 64) : (steps += 1) {
        const p = findLayer(d, pid) orelse return false;
        if (p.hidden) return true;
        pid = p.parent;
    }
    return false;
}

fn passesClip(d: *const Document, layer: Layer, wx: f32, wy: f32) bool {
    var pid = layer.parent;
    var steps: usize = 0;
    while (pid != 0 and steps < 64) : (steps += 1) {
        const p = findLayer(d, pid) orelse break;
        if (p.clip and shapeSdf(p, wx, wy) > 0) return false;
        pid = p.parent;
    }
    if (layer.mask != 0) {
        const m = findLayer(d, layer.mask) orelse return false;
        if (shapeSdf(m, wx, wy) > 0) return false;
    }
    return true;
}

fn toLocal(l: Layer, wx: f32, wy: f32) [2]f32 {
    if (l.rotation == 0) return .{ wx, wy };
    const cx = l.x + l.w * 0.5;
    const cy = l.y + l.h * 0.5;
    const rad = -l.rotation * std.math.pi / 180.0;
    const c = @cos(rad);
    const s = @sin(rad);
    const dx = wx - cx;
    const dy = wy - cy;
    return .{ cx + dx * c - dy * s, cy + dx * s + dy * c };
}

fn shapeSdf(l: Layer, wx: f32, wy: f32) f32 {
    const pt = toLocal(l, wx, wy);
    const lx = pt[0];
    const ly = pt[1];
    const hw = @max(l.w * 0.5, 0.5);
    const hh = @max(l.h * 0.5, 0.5);
    const cx = l.x + l.w * 0.5;
    const cy = l.y + l.h * 0.5;
    if (l.kind == .ellipse) {
        const nx = (lx - cx) / hw;
        const ny = (ly - cy) / hh;
        return (@sqrt(nx * nx + ny * ny) - 1.0) * @min(hw, hh);
    }
    const r = std.math.clamp(l.radius, 0, @min(hw, hh));
    const dx = @abs(lx - cx) - (hw - r);
    const dy = @abs(ly - cy) - (hh - r);
    const qx = @max(dx, 0);
    const qy = @max(dy, 0);
    return @sqrt(qx * qx + qy * qy) + @min(@max(dx, dy), 0) - r;
}

fn worldBounds(l: Layer) [4]f32 {
    if (l.kind == .pen and l.point_count >= 2) {
        var min_x: f32 = l.pts[0];
        var min_y: f32 = l.pts[1];
        var max_x: f32 = l.pts[0];
        var max_y: f32 = l.pts[1];
        var i: u8 = 1;
        while (i < l.point_count) : (i += 1) {
            min_x = @min(min_x, l.pts[i * 2]);
            min_y = @min(min_y, l.pts[i * 2 + 1]);
            max_x = @max(max_x, l.pts[i * 2]);
            max_y = @max(max_y, l.pts[i * 2 + 1]);
        }
        const pad = @max(2, l.stroke + 2);
        return .{ min_x - pad, min_y - pad, max_x + pad, max_y + pad };
    }
    if (l.rotation == 0) return .{ l.x, l.y, l.x + l.w, l.y + l.h };
    const cx = l.x + l.w * 0.5;
    const cy = l.y + l.h * 0.5;
    const rad = l.rotation * std.math.pi / 180.0;
    const c = @abs(@cos(rad));
    const s = @abs(@sin(rad));
    const ehw = l.w * 0.5 * c + l.h * 0.5 * s;
    const ehh = l.w * 0.5 * s + l.h * 0.5 * c;
    return .{ cx - ehw, cy - ehh, cx + ehw, cy + ehh };
}

fn paintShadow(d: *const Document, layer: Layer, width: u32, height: u32, ox: f32, oy: f32, zoom: f32, out: []u8) void {
    const b = worldBounds(layer);
    const min_x = b[0] - 4 + 2;
    const min_y = b[1] - 4 + 4;
    const max_x = b[2] + 4 + 2;
    const max_y = b[3] + 4 + 4;
    const x0 = @max(@as(i32, 0), @as(i32, @intFromFloat(@floor((min_x - ox) * zoom))) - 1);
    const y0 = @max(@as(i32, 0), @as(i32, @intFromFloat(@floor((min_y - oy) * zoom))) - 1);
    const x1 = @min(@as(i32, @intCast(width)), @as(i32, @intFromFloat(@ceil((max_x - ox) * zoom))) + 1);
    const y1 = @min(@as(i32, @intCast(height)), @as(i32, @intFromFloat(@ceil((max_y - oy) * zoom))) + 1);
    var py = y0;
    while (py < y1) : (py += 1) {
        const wy = oy + (@as(f32, @floatFromInt(py)) + 0.5) / zoom;
        var px = x0;
        while (px < x1) : (px += 1) {
            const wx = ox + (@as(f32, @floatFromInt(px)) + 0.5) / zoom;
            if (!passesClip(d, layer, wx, wy)) continue;
            const sd = shapeSdf(layer, wx - 2, wy - 4);
            if (sd > 4) continue;
            const falloff = std.math.clamp(1.0 - @max(sd, 0) / 4.0, 0, 1);
            blendPixel(out, width, px, py, .{ 0, 0, 0, 255 }, 0.25 * falloff * layer.opacity);
        }
    }
}

fn paint(d: *const Document, layer: Layer, width: u32, height: u32, ox: f32, oy: f32, zoom: f32, out: []u8) void {
    const b = worldBounds(layer);
    const x0 = @max(@as(i32, 0), @as(i32, @intFromFloat(@floor((b[0] - ox) * zoom))) - 1);
    const y0 = @max(@as(i32, 0), @as(i32, @intFromFloat(@floor((b[1] - oy) * zoom))) - 1);
    const x1 = @min(@as(i32, @intCast(width)), @as(i32, @intFromFloat(@ceil((b[2] - ox) * zoom))) + 1);
    const y1 = @min(@as(i32, @intCast(height)), @as(i32, @intFromFloat(@ceil((b[3] - oy) * zoom))) + 1);

    var py = y0;
    while (py < y1) : (py += 1) {
        const wy = oy + (@as(f32, @floatFromInt(py)) + 0.5) / zoom;
        var px = x0;
        while (px < x1) : (px += 1) {
            const wx = ox + (@as(f32, @floatFromInt(px)) + 0.5) / zoom;
            if (!passesClip(d, layer, wx, wy)) continue;

            if (layer.kind == .text) {
                const pt = toLocal(layer, wx, wy);
                if (pt[0] < layer.x or pt[1] < layer.y or pt[0] > layer.x + layer.w or pt[1] > layer.y + layer.h) continue;
                const label = if (layer.text.len > 0) layer.text else layer.name;
                if (sampleText(label, layer.font_size, pt[0] - layer.x, pt[1] - layer.y)) {
                    blendPixel(out, width, px, py, layer.fill, layer.opacity);
                }
                continue;
            }

            if (layer.kind == .pen and layer.point_count >= 2) {
                const pt = toLocal(layer, wx, wy);
                const stroke_w = @max(1.0, layer.stroke);
                const dist = distToPath(layer, pt[0], pt[1]);
                const on_stroke = dist <= stroke_w * 0.5;
                const in_fill = layer.closed and layer.point_count >= 3 and pointInPoly(layer, pt[0], pt[1]);
                if (!on_stroke and !in_fill) continue;
                const rgba = if (on_stroke and layer.stroke > 0) layer.stroke_color else layer.fill;
                blendPixel(out, width, px, py, rgba, layer.opacity);
                continue;
            }

            const sd = shapeSdf(layer, wx, wy);
            if (sd > 0) continue;

            var rgba = layer.fill;
            const pt = toLocal(layer, wx, wy);
            if (layer.gradient) {
                const t = if (layer.w <= 0) 0 else std.math.clamp((pt[0] - layer.x) / layer.w, 0, 1);
                rgba[0] = lerp(layer.fill[0], layer.fill2[0], t);
                rgba[1] = lerp(layer.fill[1], layer.fill2[1], t);
                rgba[2] = lerp(layer.fill[2], layer.fill2[2], t);
            }
            if (layer.glass > 0) {
                rgba[0] = lerp(rgba[0], 220, layer.glass);
                rgba[1] = lerp(rgba[1], 230, layer.glass);
                rgba[2] = lerp(rgba[2], 240, layer.glass);
            }
            if (layer.inner_shadow and -sd < 3.0) {
                const t = (3.0 + sd) / 3.0 * 0.25;
                rgba[0] = lerp(rgba[0], 0, t);
                rgba[1] = lerp(rgba[1], 0, t);
                rgba[2] = lerp(rgba[2], 0, t);
            }
            if (layer.stroke > 0 and -sd <= layer.stroke) {
                rgba = layer.stroke_color;
            }
            blendPixel(out, width, px, py, rgba, layer.opacity);
        }
    }
}

fn pointInPoly(l: Layer, x: f32, y: f32) bool {
    var inside = false;
    var i: usize = 0;
    const n: usize = l.point_count;
    var j: usize = n - 1;
    while (i < n) : ({
        j = i;
        i += 1;
    }) {
        const xi = l.pts[i * 2];
        const yi = l.pts[i * 2 + 1];
        const xj = l.pts[j * 2];
        const yj = l.pts[j * 2 + 1];
        const intersect = ((yi > y) != (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi + 1e-6) + xi);
        if (intersect) inside = !inside;
    }
    return inside;
}

fn distToPath(l: Layer, x: f32, y: f32) f32 {
    var best: f32 = 1e9;
    const n: usize = l.point_count;
    const segs = if (l.closed) n else n - 1;
    for (0..segs) |i| {
        const j = (i + 1) % n;
        best = @min(best, distToSegment(x, y, l.pts[i * 2], l.pts[i * 2 + 1], l.pts[j * 2], l.pts[j * 2 + 1]));
    }
    return best;
}

fn distToSegment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) f32 {
    const dx = bx - ax;
    const dy = by - ay;
    const len2 = dx * dx + dy * dy;
    if (len2 <= 1e-6) return @sqrt((px - ax) * (px - ax) + (py - ay) * (py - ay));
    const t = std.math.clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0, 1);
    const cx = ax + t * dx;
    const cy = ay + t * dy;
    return @sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
}

fn blendPixel(out: []u8, width: u32, px: i32, py: i32, rgba: [4]u8, opacity: f32) void {
    const sa = (@as(f32, @floatFromInt(rgba[3])) / 255.0) * std.math.clamp(opacity, 0, 1);
    if (sa <= 0) return;
    const idx = (@as(usize, @intCast(py)) * width + @as(usize, @intCast(px))) * 4;
    const da = @as(f32, @floatFromInt(out[idx + 3])) / 255.0;
    const oa = sa + da * (1.0 - sa);
    if (oa <= 0) return;
    inline for (0..3) |c| {
        const src = @as(f32, @floatFromInt(rgba[c]));
        const dst = @as(f32, @floatFromInt(out[idx + c]));
        const v = (src * sa + dst * da * (1.0 - sa)) / oa;
        out[idx + c] = @intFromFloat(std.math.clamp(v, 0, 255));
    }
    out[idx + 3] = @intFromFloat(std.math.clamp(oa * 255.0, 0, 255));
}

fn lerp(a: u8, b: u8, t: f32) u8 {
    return @intFromFloat(std.math.clamp(@as(f32, @floatFromInt(a)) + (@as(f32, @floatFromInt(b)) - @as(f32, @floatFromInt(a))) * t, 0, 255));
}

/// 5x7 bitmap font for printable ASCII (32..126), stored as 5 columns of 7-bit bitmasks (LSB = top row).
fn sampleText(text: []const u8, font_size: u32, lx: f32, ly: f32) bool {
    const scale = @max(1.0, @as(f32, @floatFromInt(@max(font_size, 7))) / 7.0);
    const gx_f = lx / scale;
    const gy_f = ly / scale;
    if (gx_f < 0 or gy_f < 0) return false;
    const row: usize = @intFromFloat(@floor(gy_f));
    if (row >= 7) return false;
    const cell_x: usize = @intFromFloat(@floor(gx_f));
    const char_idx = cell_x / 6;
    const col = cell_x % 6;
    if (col >= 5 or char_idx >= text.len) return false;
    const ch = text[char_idx];
    const glyph = glyphCols(ch);
    return ((glyph[col] >> @intCast(row)) & 1) != 0;
}

fn glyphCols(ch: u8) [5]u8 {
    if (ch < 32 or ch > 126) return .{ 0x7f, 0x41, 0x41, 0x41, 0x7f };
    return font_5x7[ch - 32];
}

const font_5x7 = [95][5]u8{
    .{ 0x00, 0x00, 0x00, 0x00, 0x00 }, // ' '
    .{ 0x00, 0x00, 0x5f, 0x00, 0x00 }, // '!'
    .{ 0x00, 0x07, 0x00, 0x07, 0x00 }, // '"'
    .{ 0x14, 0x7f, 0x14, 0x7f, 0x14 }, // '#'
    .{ 0x24, 0x2a, 0x7f, 0x2a, 0x12 }, // '$'
    .{ 0x23, 0x13, 0x08, 0x64, 0x62 }, // '%'
    .{ 0x36, 0x49, 0x55, 0x22, 0x50 }, // '&'
    .{ 0x00, 0x05, 0x03, 0x00, 0x00 }, // '\''
    .{ 0x00, 0x1c, 0x22, 0x41, 0x00 }, // '('
    .{ 0x00, 0x41, 0x22, 0x1c, 0x00 }, // ')'
    .{ 0x14, 0x08, 0x3e, 0x08, 0x14 }, // '*'
    .{ 0x08, 0x08, 0x3e, 0x08, 0x08 }, // '+'
    .{ 0x00, 0x50, 0x30, 0x00, 0x00 }, // ','
    .{ 0x08, 0x08, 0x08, 0x08, 0x08 }, // '-'
    .{ 0x00, 0x60, 0x60, 0x00, 0x00 }, // '.'
    .{ 0x20, 0x10, 0x08, 0x04, 0x02 }, // '/'
    .{ 0x3e, 0x51, 0x49, 0x45, 0x3e }, // '0'
    .{ 0x00, 0x42, 0x7f, 0x40, 0x00 }, // '1'
    .{ 0x42, 0x61, 0x51, 0x49, 0x46 }, // '2'
    .{ 0x21, 0x41, 0x45, 0x4b, 0x31 }, // '3'
    .{ 0x18, 0x14, 0x12, 0x7f, 0x10 }, // '4'
    .{ 0x27, 0x45, 0x45, 0x45, 0x39 }, // '5'
    .{ 0x3c, 0x4a, 0x49, 0x49, 0x30 }, // '6'
    .{ 0x01, 0x71, 0x09, 0x05, 0x03 }, // '7'
    .{ 0x36, 0x49, 0x49, 0x49, 0x36 }, // '8'
    .{ 0x06, 0x49, 0x49, 0x29, 0x1e }, // '9'
    .{ 0x00, 0x36, 0x36, 0x00, 0x00 }, // ':'
    .{ 0x00, 0x56, 0x36, 0x00, 0x00 }, // ';'
    .{ 0x08, 0x14, 0x22, 0x41, 0x00 }, // '<'
    .{ 0x14, 0x14, 0x14, 0x14, 0x14 }, // '='
    .{ 0x00, 0x41, 0x22, 0x14, 0x08 }, // '>'
    .{ 0x02, 0x01, 0x51, 0x09, 0x06 }, // '?'
    .{ 0x32, 0x49, 0x79, 0x41, 0x3e }, // '@'
    .{ 0x7e, 0x11, 0x11, 0x11, 0x7e }, // 'A'
    .{ 0x7f, 0x49, 0x49, 0x49, 0x36 }, // 'B'
    .{ 0x3e, 0x41, 0x41, 0x41, 0x22 }, // 'C'
    .{ 0x7f, 0x41, 0x41, 0x22, 0x1c }, // 'D'
    .{ 0x7f, 0x49, 0x49, 0x49, 0x41 }, // 'E'
    .{ 0x7f, 0x09, 0x09, 0x09, 0x01 }, // 'F'
    .{ 0x3e, 0x41, 0x49, 0x49, 0x7a }, // 'G'
    .{ 0x7f, 0x08, 0x08, 0x08, 0x7f }, // 'H'
    .{ 0x00, 0x41, 0x7f, 0x41, 0x00 }, // 'I'
    .{ 0x20, 0x40, 0x41, 0x3f, 0x01 }, // 'J'
    .{ 0x7f, 0x08, 0x14, 0x22, 0x41 }, // 'K'
    .{ 0x7f, 0x40, 0x40, 0x40, 0x40 }, // 'L'
    .{ 0x7f, 0x02, 0x0c, 0x02, 0x7f }, // 'M'
    .{ 0x7f, 0x04, 0x08, 0x10, 0x7f }, // 'N'
    .{ 0x3e, 0x41, 0x41, 0x41, 0x3e }, // 'O'
    .{ 0x7f, 0x09, 0x09, 0x09, 0x06 }, // 'P'
    .{ 0x3e, 0x41, 0x51, 0x21, 0x5e }, // 'Q'
    .{ 0x7f, 0x09, 0x19, 0x29, 0x46 }, // 'R'
    .{ 0x46, 0x49, 0x49, 0x49, 0x31 }, // 'S'
    .{ 0x01, 0x01, 0x7f, 0x01, 0x01 }, // 'T'
    .{ 0x3f, 0x40, 0x40, 0x40, 0x3f }, // 'U'
    .{ 0x1f, 0x20, 0x40, 0x20, 0x1f }, // 'V'
    .{ 0x3f, 0x40, 0x38, 0x40, 0x3f }, // 'W'
    .{ 0x63, 0x14, 0x08, 0x14, 0x63 }, // 'X'
    .{ 0x07, 0x08, 0x70, 0x08, 0x07 }, // 'Y'
    .{ 0x61, 0x51, 0x49, 0x45, 0x43 }, // 'Z'
    .{ 0x00, 0x7f, 0x41, 0x41, 0x00 }, // '['
    .{ 0x02, 0x04, 0x08, 0x10, 0x20 }, // '\\'
    .{ 0x00, 0x41, 0x41, 0x7f, 0x00 }, // ']'
    .{ 0x04, 0x02, 0x01, 0x02, 0x04 }, // '^'
    .{ 0x40, 0x40, 0x40, 0x40, 0x40 }, // '_'
    .{ 0x00, 0x01, 0x02, 0x04, 0x00 }, // '`'
    .{ 0x20, 0x54, 0x54, 0x54, 0x78 }, // 'a'
    .{ 0x7f, 0x48, 0x44, 0x44, 0x38 }, // 'b'
    .{ 0x38, 0x44, 0x44, 0x44, 0x20 }, // 'c'
    .{ 0x38, 0x44, 0x44, 0x48, 0x7f }, // 'd'
    .{ 0x38, 0x54, 0x54, 0x54, 0x18 }, // 'e'
    .{ 0x08, 0x7e, 0x09, 0x01, 0x02 }, // 'f'
    .{ 0x0c, 0x52, 0x52, 0x52, 0x3e }, // 'g'
    .{ 0x7f, 0x08, 0x04, 0x04, 0x78 }, // 'h'
    .{ 0x00, 0x44, 0x7d, 0x40, 0x00 }, // 'i'
    .{ 0x20, 0x40, 0x44, 0x3d, 0x00 }, // 'j'
    .{ 0x7f, 0x10, 0x28, 0x44, 0x00 }, // 'k'
    .{ 0x00, 0x41, 0x7f, 0x40, 0x00 }, // 'l'
    .{ 0x7c, 0x04, 0x18, 0x04, 0x78 }, // 'm'
    .{ 0x7c, 0x08, 0x04, 0x04, 0x78 }, // 'n'
    .{ 0x38, 0x44, 0x44, 0x44, 0x38 }, // 'o'
    .{ 0x7c, 0x14, 0x14, 0x14, 0x08 }, // 'p'
    .{ 0x08, 0x14, 0x14, 0x18, 0x7c }, // 'q'
    .{ 0x7c, 0x08, 0x04, 0x04, 0x08 }, // 'r'
    .{ 0x48, 0x54, 0x54, 0x54, 0x20 }, // 's'
    .{ 0x04, 0x3f, 0x44, 0x40, 0x20 }, // 't'
    .{ 0x3c, 0x40, 0x40, 0x20, 0x7c }, // 'u'
    .{ 0x1c, 0x20, 0x40, 0x20, 0x1c }, // 'v'
    .{ 0x3c, 0x40, 0x30, 0x40, 0x3c }, // 'w'
    .{ 0x44, 0x28, 0x10, 0x28, 0x44 }, // 'x'
    .{ 0x0c, 0x50, 0x50, 0x50, 0x3c }, // 'y'
    .{ 0x44, 0x64, 0x54, 0x4c, 0x44 }, // 'z'
    .{ 0x00, 0x08, 0x36, 0x41, 0x00 }, // '{'
    .{ 0x00, 0x00, 0x7f, 0x00, 0x00 }, // '|'
    .{ 0x00, 0x41, 0x36, 0x08, 0x00 }, // '}'
    .{ 0x08, 0x04, 0x08, 0x10, 0x08 }, // '~'
};
