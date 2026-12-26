//! Embedded color profiles (ICC.1:2010), as far as pictures need them: what the numbers in a file mean, as sRGB.
//! Reads gray and RGB profiles with curves, and those with tables for any kind of color.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Space = enum {
    gray,
    rgb,
    cmyk,
    lab,

    pub fn count(s: Space) usize {
        return switch (s) {
            .gray => 1,
            .rgb, .lab => 3,
            .cmyk => 4,
        };
    }
};

const Error = error{ BadFile, Unsupported, OutOfMemory };
const V3 = @Vector(3, f32);

/// What to say when a profile was left out.
pub const ignored = "The color profile of this file could not be read, so its colors can look a little different.";

/// From XYZ under the light of profiles to linear sRGB.
const to_rgb = [3][3]f32{
    .{ 3.1341359, -1.6172211, -0.4906617 },
    .{ -0.9787563, 1.9161280, 0.0334545 },
    .{ 0.0719505, -0.2289748, 1.4052494 },
};
/// The three basic colors of sRGB, in columns.
const srgb = [3][3]f32{
    .{ 0.4360657, 0.3851515, 0.1430784 },
    .{ 0.2224932, 0.7168870, 0.0606169 },
    .{ 0.0139160, 0.0970764, 0.7140961 },
};
const white = [3]f32{ 0.9642029, 1, 0.8249054 };

fn times(m: *const [3][3]f32, v: [3]f32) [3]f32 {
    var o: [3]f32 = undefined;
    for (&o, m) |*q, r| q.* = r[0] * v[0] + r[1] * v[1] + r[2] * v[2];
    return o;
}

pub fn toLinear(v: f32) f32 {
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

pub fn fromLinear(v: f32) f32 {
    if (!(v > 0)) return 0;
    if (v >= 1) return 1;
    return if (v <= 0.0031308) v * 12.92 else 1.055 * std.math.pow(f32, v, 1.0 / 2.4) - 0.055;
}

fn finish(xyz: [3]f32) [3]f32 {
    var c = times(&to_rgb, xyz);
    for (&c) |*v| v.* = fromLinear(v.*);
    return c;
}

fn labToXyz(lab: [3]f32) [3]f32 {
    const y = (lab[0] + 16) / 116;
    var o: [3]f32 = .{ y + lab[1] / 500, y, y - lab[2] / 200 };
    for (&o, white) |*v, w| v.* = w * if (v.* > 6.0 / 29.0) v.* * v.* * v.* else 3 * (6.0 / 29.0) * (6.0 / 29.0) * (v.* - 4.0 / 29.0);
    return o;
}

const Reader = struct {
    b: []const u8,

    fn int(r: Reader, comptime T: type, at: usize) !T {
        const n = @sizeOf(T);
        if (at > r.b.len or r.b.len - at < n) return error.BadFile;
        return std.mem.readInt(T, r.b[at..][0..n], .big);
    }
    /// A number with 16 bits after the point.
    fn fixed(r: Reader, at: usize) !f32 {
        return @as(f32, @floatFromInt(try r.int(i32, at))) / 65536;
    }
    fn from(r: Reader, at: usize) !Reader {
        return if (at > r.b.len) error.BadFile else .{ .b = r.b[at..] };
    }
};

/// How one channel changes on its own.
const Curve = union(enum) {
    same,
    /// Even steps from 0 to 1.
    table: []const f32,
    /// `(a*x + b)^g + e` from `d` on, and `c*x + f` below.
    formula: struct { g: f32, a: f32 = 1, b: f32 = 0, c: f32 = 0, d: f32 = 0, e: f32 = 0, f: f32 = 0 },

    /// Returns how many bytes the curve takes.
    fn read(arena: Allocator, r: Reader, out: *Curve) !usize {
        const kind = try r.int(u32, 0);
        if (kind == 0x63757276) { // curv
            const n = try r.int(u32, 8);
            if (n > 65536) return error.BadFile;
            if (n == 0) out.* = .same else if (n == 1) out.* = .{ .formula = .{ .g = @as(f32, @floatFromInt(try r.int(u16, 12))) / 256 } } else {
                const t = try arena.alloc(f32, n);
                for (t, 0..) |*o, i| o.* = @as(f32, @floatFromInt(try r.int(u16, 12 + i * 2))) / 65535;
                out.* = .{ .table = t };
            }
            return 12 + @as(usize, n) * 2;
        }
        if (kind != 0x70617261) return error.Unsupported; // para
        const which = try r.int(u16, 8);
        const counts = [_]usize{ 1, 3, 4, 5, 7 };
        if (which >= counts.len) return error.Unsupported;
        var p: [7]f32 = @splat(0);
        for (p[0..counts[which]], 0..) |*o, i| o.* = try r.fixed(12 + i * 4);
        out.* = .{ .formula = switch (which) {
            0 => .{ .g = p[0] },
            1, 2 => .{ .g = p[0], .a = p[1], .b = p[2], .d = if (p[1] != 0) -p[2] / p[1] else 0, .e = p[3], .f = p[3] },
            else => .{ .g = p[0], .a = p[1], .b = p[2], .c = p[3], .d = p[4], .e = p[5], .f = p[6] },
        } };
        return 12 + counts[which] * 4;
    }

    fn at(c: Curve, v: f32) f32 {
        const x = std.math.clamp(v, 0, 1);
        const y = switch (c) {
            .same => x,
            .table => |t| between(t, x),
            .formula => |f| if (x >= f.d) std.math.pow(f32, @max(0, f.a * x + f.b), f.g) + f.e else f.c * x + f.f,
        };
        return if (y >= 0 and y <= 1) y else if (y > 1) 1 else 0;
    }
};

fn between(t: []const f32, x: f32) f32 {
    const p = x * @as(f32, @floatFromInt(t.len - 1));
    const i: usize = @min(@as(usize, @intFromFloat(p)), t.len - 1);
    const next = t[@min(i + 1, t.len - 1)];
    return t[i] + (next - t[i]) * (p - @floor(p));
}

/// Colors in a grid with up to four directions.
const Grid = struct {
    size: [4]usize = @splat(1),
    inputs: usize,
    colors: []const V3,

    fn at(g: *const Grid, in: [4]f32) [3]f32 {
        var low: [4]usize = undefined;
        var part: [4]f32 = undefined;
        for (0..g.inputs) |i| {
            const p = std.math.clamp(in[i], 0, 1) * @as(f32, @floatFromInt(g.size[i] - 1));
            low[i] = @min(@as(usize, @intFromFloat(p)), g.size[i] -| 2);
            part[i] = p - @as(f32, @floatFromInt(low[i]));
        }
        var base: usize = 0;
        for (0..g.inputs) |i| base = base * g.size[i] + low[i];
        // Between grid points, colors follow the edges of the box, in the order of how far they are along it. This
        // keeps neutral colors neutral, and other programs do the same. With four inks, the first is mixed last.
        const from = g.inputs - @min(3, g.inputs);
        const sum = g.along(base, &part, from);
        if (from == 0 or part[0] == 0) return sum;
        const next = g.along(base + g.step(0), &part, from);
        return sum + (next - sum) * @as(V3, @splat(part[0]));
    }

    fn step(g: *const Grid, i: usize) usize {
        var n: usize = 1;
        for (g.size[i + 1 .. g.inputs]) |s| n *= s;
        return n;
    }

    fn along(g: *const Grid, base: usize, part: *const [4]f32, from: usize) V3 {
        var order = [4]usize{ 0, 1, 2, 3 };
        const o = order[from..g.inputs];
        for (1..o.len) |i| {
            var j = i;
            while (j > 0 and part[o[j]] > part[o[j - 1]]) : (j -= 1) std.mem.swap(usize, &o[j], &o[j - 1]);
        }
        var i = base;
        var sum = g.colors[i];
        for (o) |axis| {
            // At the end of the grid there is nothing further.
            if (part[axis] == 0) break;
            const next = i + g.step(axis);
            sum += (g.colors[next] - g.colors[i]) * @as(V3, @splat(part[axis]));
            i = next;
        }
        return sum;
    }
};

const Table = struct {
    first: [4]Curve = @splat(.same),
    grid: ?Grid = null,
    /// The curves, the matrix and what it adds, which newer profiles can have between the grid and the end.
    middle: [3]Curve = @splat(.same),
    matrix: [3][3]f32 = .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } },
    add: [3]f32 = @splat(0),
    last: [3]Curve = @splat(.same),
    /// How the three results are to be read.
    way: enum { xyz, lab, old_lab },
    /// The light that the darkest color still gives back. It becomes black, as in other programs.
    black: [3]f32 = @splat(0),

    fn xyz(t: *const Table, in: [4]f32) [3]f32 {
        var x: [4]f32 = undefined;
        for (&x, t.first, in) |*o, c, v| o.* = c.at(v);
        var y: [3]f32 = if (t.grid) |*g| g.at(x) else x[0..3].*;
        for (&y, t.middle) |*v, c| v.* = c.at(v.*);
        y = times(&t.matrix, y);
        for (&y, t.add, t.last) |*v, a, c| v.* = c.at(v.* + a);
        return switch (t.way) {
            .xyz => .{ y[0] * 1.99997, y[1] * 1.99997, y[2] * 1.99997 },
            .lab => labToXyz(.{ y[0] * 100, y[1] * 255 - 128, y[2] * 255 - 128 }),
            .old_lab => labToXyz(.{ y[0] * 6553500.0 / 65280.0, y[1] * 65535.0 / 256.0 - 128, y[2] * 65535.0 / 256.0 - 128 }),
        };
    }
};

pub const Profile = struct {
    space: Space,
    how: union(enum) {
        gray: Curve,
        matrix: struct { curves: [3]Curve, m: [3][3]f32 },
        table: Table,
    },

    /// Everything in the result belongs to `arena`.
    pub fn read(arena: Allocator, bytes: []const u8) Error!Profile {
        const r: Reader = .{ .b = bytes };
        if (bytes.len < 132 or !std.mem.eql(u8, bytes[36..40], "acsp")) return error.BadFile;
        const spaces = std.StaticStringMap(Space).initComptime(.{ .{ "GRAY", .gray }, .{ "RGB ", .rgb }, .{ "CMYK", .cmyk }, .{ "Lab ", .lab } });
        const space = spaces.get(bytes[16..20]) orelse return error.Unsupported;
        const lab = std.mem.eql(u8, bytes[20..24], "Lab ");
        if (!lab and !std.mem.eql(u8, bytes[20..24], "XYZ ")) return error.Unsupported;
        const table = if (try find(r, "A2B0")) |t| t else try find(r, "A2B1");
        if (table) |t| {
            // Where the table cannot be read, the curves next to it say nearly the same.
            if (readTable(arena, t, space, lab)) |v| {
                var out = v;
                // Never lighter than a medium gray, so that odd profiles do not lose all contrast.
                if (space != .lab) for (&out.black, v.xyz(@splat(if (space == .cmyk) 1 else 0)), white) |*o, x, w| {
                    o.* = std.math.clamp(x, 0, 0.1842 * w);
                };
                return .{ .space = space, .how = .{ .table = out } };
            } else |e| {
                if (e == error.OutOfMemory or space == .cmyk or space == .lab) return e;
            }
        }
        switch (space) {
            .gray => {
                var c: Curve = .same;
                _ = try Curve.read(arena, try find(r, "kTRC") orelse return error.BadFile, &c);
                return .{ .space = space, .how = .{ .gray = c } };
            },
            .rgb => {
                var curves: [3]Curve = undefined;
                var m: [3][3]f32 = undefined;
                for (&curves, [3]*const [4]u8{ "rTRC", "gTRC", "bTRC" }, [3]*const [4]u8{ "rXYZ", "gXYZ", "bXYZ" }, 0..) |*c, curve, color, i| {
                    _ = try Curve.read(arena, try find(r, curve) orelse return error.BadFile, c);
                    const xyz = try find(r, color) orelse return error.BadFile;
                    for (&m, 0..) |*row, k| row[i] = try xyz.fixed(8 + k * 4);
                }
                return .{ .space = space, .how = .{ .matrix = .{ .curves = curves, .m = m } } };
            },
            else => return error.Unsupported,
        }
    }

    /// For files that name their basic colors, their white and a power instead of a profile. All are places on the
    /// usual map of colors.
    pub fn from(gamma: f32, light: [2]f32, basic: [3][2]f32) ?Profile {
        if (!(gamma > 0.05 and gamma < 20)) return null;
        const xyz = struct {
            fn f(p: [2]f32) ?[3]f32 {
                if (!(p[0] >= 0 and p[1] > 0.0001 and p[0] + p[1] <= 1.0001)) return null;
                return .{ p[0] / p[1], 1, (1 - p[0] - p[1]) / p[1] };
            }
        }.f;
        const w = xyz(light) orelse return null;
        var m: [3][3]f32 = undefined;
        for (basic, 0..) |b, i| for (xyz(b) orelse return null, 0..) |v, k| {
            m[k][i] = v;
        };
        const share = times(&(inverse(m) orelse return null), w);
        for (&m) |*row| for (row, share) |*v, k| {
            v.* *= k;
        };
        // Eyes get used to a light; this is the usual formula for it.
        const eye = [3][3]f32{ .{ 0.8951, 0.2664, -0.1614 }, .{ -0.7502, 1.7135, 0.0367 }, .{ 0.0389, -0.0685, 1.0296 } };
        const a = times(&eye, w);
        const b = times(&eye, white);
        var seen = product(&eye, &m);
        for (&seen, a, b) |*row, p, q| for (row) |*v| {
            v.* *= q / p;
        };
        return .{ .space = .rgb, .how = .{ .matrix = .{ .curves = @splat(.{ .formula = .{ .g = gamma } }), .m = product(&inverse(eye).?, &seen) } } };
    }

    /// Whether the numbers mean what they mean without a profile, except for differences nobody sees.
    pub fn plain(p: *const Profile) bool {
        switch (p.how) {
            .matrix => |v| {
                if (!near(&v.m)) return false;
                for (v.curves) |c| for (0..256) |i| {
                    const x = @as(f32, @floatFromInt(i)) / 255;
                    if (@abs(fromLinear(c.at(x)) - x) > 0.4 / 255.0) return false;
                };
                return true;
            },
            .gray => |c| {
                for (0..256) |i| {
                    const x = @as(f32, @floatFromInt(i)) / 255;
                    if (@abs(fromLinear(c.at(x)) - x) > 0.4 / 255.0) return false;
                }
                return true;
            },
            .table => return false,
        }
    }

    /// From values in 0..1, as they are in a file, to sRGB in 0..1. For CMYK, 1 is full ink.
    pub fn convert(p: *const Profile, in: [4]f32) [3]f32 {
        switch (p.how) {
            .gray => |c| return @splat(fromLinear(c.at(in[0]))),
            .matrix => |*v| return finish(times(&v.m, .{ v.curves[0].at(in[0]), v.curves[1].at(in[1]), v.curves[2].at(in[2]) })),
            .table => |*t| {
                var y = t.xyz(in);
                for (&y, white, t.black) |*v, w, b| v.* = (v.* - b) * w / (w - b);
                return finish(y);
            },
        }
    }
};

/// Whether these are the basic colors of sRGB, except for differences nobody sees.
fn near(m: *const [3][3]f32) bool {
    for (m, srgb) |a, b| for (a, b) |x, y| if (@abs(x - y) > 0.0015) return false;
    return true;
}

fn product(a: *const [3][3]f32, b: *const [3][3]f32) [3][3]f32 {
    var o: [3][3]f32 = undefined;
    for (0..3) |i| for (0..3) |j| {
        o[i][j] = a[i][0] * b[0][j] + a[i][1] * b[1][j] + a[i][2] * b[2][j];
    };
    return o;
}

fn inverse(m: [3][3]f32) ?[3][3]f32 {
    var o: [3][3]f32 = undefined;
    for (0..3) |i| for (0..3) |j| {
        const a = [2]usize{ (j + 1) % 3, (j + 2) % 3 };
        const b = [2]usize{ (i + 1) % 3, (i + 2) % 3 };
        o[i][j] = m[a[0]][b[0]] * m[a[1]][b[1]] - m[a[0]][b[1]] * m[a[1]][b[0]];
    };
    const det = m[0][0] * o[0][0] + m[0][1] * o[1][0] + m[0][2] * o[2][0];
    if (!(@abs(det) > 1e-9)) return null;
    for (&o) |*r| for (r) |*v| {
        v.* /= det;
    };
    return o;
}

fn find(r: Reader, name: *const [4]u8) !?Reader {
    const n = try r.int(u32, 128);
    if (n > 200) return error.BadFile;
    for (0..n) |i| {
        const at = 132 + i * 12;
        if (at + 12 > r.b.len) return error.BadFile;
        if (!std.mem.eql(u8, r.b[at..][0..4], name)) continue;
        return try r.from(try r.int(u32, at + 4));
    }
    return null;
}

fn readTable(arena: Allocator, r: Reader, space: Space, lab: bool) !Table {
    const kind = try r.int(u32, 0);
    const inputs = try r.int(u8, 8);
    if (inputs != space.count() or try r.int(u8, 9) != 3) return error.Unsupported;
    var t: Table = .{ .way = if (lab) .lab else .xyz };
    if (kind == 0x6d414220) { // mAB
        const places = [5]u32{ try r.int(u32, 12), try r.int(u32, 16), try r.int(u32, 20), try r.int(u32, 24), try r.int(u32, 28) };
        if (places[0] != 0) try curvesOf(arena, try r.from(places[0]), &t.last);
        if (places[1] != 0) {
            const m = try r.from(places[1]);
            for (0..9) |i| t.matrix[i / 3][i % 3] = try m.fixed(i * 4);
            for (&t.add, 0..) |*v, i| v.* = try m.fixed(36 + i * 4);
        }
        if (places[2] != 0) try curvesOf(arena, try r.from(places[2]), &t.middle);
        if (places[4] != 0) try curvesOf(arena, try r.from(places[4]), t.first[0..inputs]);
        if (places[3] != 0) {
            const g = try r.from(places[3]);
            var size: [4]usize = @splat(1);
            for (size[0..inputs], 0..) |*s, i| s.* = try g.int(u8, i);
            const bytes = try g.int(u8, 16);
            if (bytes != 1 and bytes != 2) return error.BadFile;
            t.grid = try grid(arena, try g.from(20), size, inputs, bytes);
        } else if (inputs != 3) return error.BadFile;
        return t;
    }
    // The older kinds have even tables with 8 or 16 bits.
    const bytes: u8 = switch (kind) {
        0x6d667431 => 1, // mft1
        0x6d667432 => 2, // mft2
        else => return error.Unsupported,
    };
    if (lab and bytes == 2) t.way = .old_lab;
    const across = try r.int(u8, 10);
    const count: [2]usize = if (bytes == 1) .{ 256, 256 } else .{ try r.int(u16, 48), try r.int(u16, 50) };
    for (count) |n| if (n < 2 or n > 4096) return error.BadFile;
    var at: usize = if (bytes == 1) 48 else 52;
    for (t.first[0..inputs]) |*c| c.* = .{ .table = try line(arena, r, &at, count[0], bytes) };
    var size: [4]usize = @splat(1);
    @memset(size[0..inputs], across);
    t.grid = try grid(arena, try r.from(at), size, inputs, bytes);
    at += t.grid.?.colors.len * 3 * bytes;
    for (&t.last) |*c| c.* = .{ .table = try line(arena, r, &at, count[1], bytes) };
    return t;
}

fn line(arena: Allocator, r: Reader, at: *usize, n: usize, bytes: u8) ![]f32 {
    const out = try arena.alloc(f32, n);
    for (out) |*o| {
        o.* = try entry(r, at.*, bytes);
        at.* += bytes;
    }
    return out;
}

fn entry(r: Reader, at: usize, bytes: u8) !f32 {
    return if (bytes == 1) @as(f32, @floatFromInt(try r.int(u8, at))) / 255 else @as(f32, @floatFromInt(try r.int(u16, at))) / 65535;
}

/// Curves one after the other, each at a multiple of four bytes.
fn curvesOf(arena: Allocator, r: Reader, out: []Curve) !void {
    var at: usize = 0;
    for (out) |*c| at = std.mem.alignForward(usize, at + try Curve.read(arena, try r.from(at), c), 4);
}

fn grid(arena: Allocator, r: Reader, size: [4]usize, inputs: usize, bytes: u8) !Grid {
    var n: usize = 1;
    for (size[0..inputs]) |s| {
        if (s < 2) return error.BadFile;
        n *= s;
        if (n > r.b.len) return error.BadFile;
    }
    if (n * 3 * bytes > r.b.len) return error.BadFile;
    const colors = try arena.alloc(V3, n);
    for (colors, 0..) |*c, i| {
        const at = i * 3 * bytes;
        c.* = .{ try entry(r, at, bytes), try entry(r, at + bytes, bytes), try entry(r, at + 2 * bytes, bytes) };
    }
    return .{ .size = size, .inputs = inputs, .colors = colors };
}

/// Pixels from a file: RGB with straight transparency, in 8 or 16 bits. One of the two is empty.
pub const Picture = struct {
    w: i32,
    h: i32,
    px: []u8 = &.{},
    wide: []u16 = &.{},
    /// Whether the file has a color profile that could not be used.
    ignored: bool = false,

    pub fn of(comptime T: type, w: usize, h: usize, px: []T) Picture {
        var p: Picture = .{ .w = @intCast(w), .h = @intCast(h) };
        p.pixels(T).* = px;
        return p;
    }

    pub fn pixels(p: *Picture, comptime T: type) *[]T {
        return if (T == u8) &p.px else &p.wide;
    }

    pub fn deinit(p: *Picture, gpa: Allocator) void {
        gpa.free(p.px);
        gpa.free(p.wide);
        p.* = undefined;
    }
};

/// Turns the values of a file into sRGB.
pub const Converter = struct {
    space: Space,
    profile: ?Profile = null,
    /// Whether the numbers in the file are amounts of light, as with 32 bits. They have to be given as if they
    /// were sRGB, because dark colors would lose too much otherwise.
    light: bool = false,
    /// Neighbors often have the same color.
    last: [4]f32 = @splat(-1),
    result: [3]f32 = @splat(0),

    /// Profiles that do not fit or cannot be read are left out, and `ignored` is set.
    pub fn init(arena: Allocator, space: Space, bytes: ?[]const u8, light: bool, skipped: *bool) error{OutOfMemory}!Converter {
        var c: Converter = .{ .space = space, .light = light };
        const b = bytes orelse return c;
        var p = Profile.read(arena, b) catch |e| {
            if (e == error.OutOfMemory) return error.OutOfMemory;
            skipped.* = true;
            return c;
        };
        if (p.space != space) {
            skipped.* = true;
            return c;
        }
        if (light) switch (p.how) {
            // Only the basic colors count.
            .matrix => |*m| {
                m.curves = @splat(.same);
                if (near(&m.m)) return c;
            },
            .gray => return c,
            .table => {
                skipped.* = true;
                return c;
            },
        } else if (p.plain()) return c;
        c.profile = p;
        return c;
    }

    /// Whether colors stay as they are.
    pub fn idle(c: *const Converter) bool {
        return c.space == .rgb and c.profile == null;
    }

    /// Values are in 0..1. For CMYK, 1 is full ink, and for Lab, all go from the least to the most.
    pub fn at(c: *Converter, in: [4]f32) [3]f32 {
        if (@reduce(.And, @as(@Vector(4, f32), in) == @as(@Vector(4, f32), c.last))) return c.result;
        c.last = in;
        c.result = if (c.profile) |*p| p.convert(if (c.light) .{ toLinear(in[0]), toLinear(in[1]), toLinear(in[2]), 0 } else in) else switch (c.space) {
            .gray => @splat(in[0]),
            .rgb => in[0..3].*,
            .cmyk => .{ (1 - in[0]) * (1 - in[3]), (1 - in[1]) * (1 - in[3]), (1 - in[2]) * (1 - in[3]) },
            .lab => finish(labToXyz(.{ in[0] * 100, in[1] * 255 - 128, in[2] * 255 - 128 })),
        };
        return c.result;
    }

    /// A single color, which can be of another kind than the file.
    pub fn one(c: *Converter, space: Space, in: [4]f32) [3]f32 {
        if (space == c.space) return c.at(in);
        var plain: Converter = .{ .space = space };
        return plain.at(in);
    }

    /// Converts RGB with transparency in place.
    pub fn pixels(c: *Converter, comptime T: type, px: []T) void {
        if (c.idle()) return;
        for (0..px.len / 4) |i| {
            const q = px[i * 4 ..][0..4];
            q[0..3].* = number(T, c.at(.{ unit(T, q[0]), unit(T, q[1]), unit(T, q[2]), 0 }));
        }
    }
};

/// From 0..1 to the range of a type.
pub fn number(comptime T: type, c: [3]f32) [3]T {
    var o: [3]T = undefined;
    for (&o, c) |*q, v| q.* = @intFromFloat(@round(v * std.math.maxInt(T)));
    return o;
}

pub fn unit(comptime T: type, v: T) f32 {
    return @as(f32, @floatFromInt(v)) / std.math.maxInt(T);
}

/// A profile that says sRGB, for files that others open.
pub const plain_profile: [plain_size]u8 = made: {
    @setEvalBranchQuota(20000);
    break :made makePlain();
};
const texts = [2][]const u8{ "sRGB", "No rights reserved" };
const plain_size = 132 + 9 * 12 + (12 + 16 + 4 * 2) + (12 + 16 + 18 * 2) + 4 * 20 + 32;

fn makePlain() [plain_size]u8 {
    var b: [plain_size]u8 = @splat(0);
    const put = struct {
        fn f(out: []u8, at: usize, v: u32) void {
            std.mem.writeInt(u32, out[at..][0..4], v, .big);
        }
    }.f;
    put(&b, 0, plain_size);
    put(&b, 8, 0x04200000);
    b[12..24].* = "mntrRGB XYZ ".*;
    for ([6]u16{ 2025, 1, 1, 0, 0, 0 }, 0..) |v, i| std.mem.writeInt(u16, b[24 + i * 2 ..][0..2], v, .big);
    b[36..40].* = "acsp".*;
    for ([3]u32{ 0xf6d6, 0x10000, 0xd32d }, 0..) |v, i| put(&b, 68 + i * 4, v);
    put(&b, 128, 9);
    var at: usize = 132 + 9 * 12;
    var tag: usize = 0;
    const add = struct {
        fn f(out: []u8, n: *usize, name: *const [4]u8, from: usize, len: usize) void {
            const to = 132 + n.* * 12;
            out[to..][0..4].* = name.*;
            std.mem.writeInt(u32, out[to + 4 ..][0..4], @intCast(from), .big);
            std.mem.writeInt(u32, out[to + 8 ..][0..4], @intCast(len), .big);
            n.* += 1;
        }
    }.f;
    for ([2]*const [4]u8{ "desc", "cprt" }, texts) |name, text| {
        const len = 28 + text.len * 2;
        add(&b, &tag, name, at, len);
        b[at..][0..4].* = "mluc".*;
        put(&b, at + 8, 1);
        put(&b, at + 12, 12);
        b[at + 16 ..][0..4].* = "enUS".*;
        put(&b, at + 20, text.len * 2);
        put(&b, at + 24, 28);
        for (text, 0..) |c, i| b[at + 28 + i * 2 + 1] = c;
        at += len;
    }
    const colors = [4][3]f32{ .{ srgb[0][0], srgb[1][0], srgb[2][0] }, .{ srgb[0][1], srgb[1][1], srgb[2][1] }, .{ srgb[0][2], srgb[1][2], srgb[2][2] }, white };
    for ([4]*const [4]u8{ "rXYZ", "gXYZ", "bXYZ", "wtpt" }, colors) |name, c| {
        add(&b, &tag, name, at, 20);
        b[at..][0..4].* = "XYZ ".*;
        for (c, 0..) |v, i| put(&b, at + 8 + i * 4, @intFromFloat(@round(v * 65536)));
        at += 20;
    }
    for ([3]*const [4]u8{ "rTRC", "gTRC", "bTRC" }) |name| add(&b, &tag, name, at, 32);
    b[at..][0..4].* = "para".*;
    std.mem.writeInt(u16, b[at + 8 ..][0..2], 3, .big);
    for ([5]f32{ 2.4, 1.0 / 1.055, 0.055 / 1.055, 1.0 / 12.92, 0.04045 }, 0..) |v, i| put(&b, at + 12 + i * 4, @intFromFloat(@round(v * 65536)));
    if (at + 32 != plain_size) unreachable;
    return b;
}
