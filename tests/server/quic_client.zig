//! One gRPC call over HTTP/3, for tests: `quic-client <port> <path>` with the framed request on
//! standard input. Prints the gRPC status and message on one line, then the framed reply.
//! build.zig compiles it next to a copy of Bolt's sources, because Bolt does not export its client.
const std = @import("std");
const client = @import("h3_test_client.zig");
const qpack = @import("qpack.zig");
const quic = @import("quic.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port = try std.fmt.parseInt(u16, args[1], 10);
    var input: [1024]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &.{});
    const body = input[0..try reader.interface.readSliceShort(&input)];

    var section: [512]u8 = undefined;
    const fields = try qpack.encodeSection(&.{
        .{ .name = ":method", .value = "POST" },
        .{ .name = ":scheme", .value = "https" },
        .{ .name = ":path", .value = args[2] },
        .{ .name = ":authority", .value = "localhost" },
        .{ .name = "content-type", .value = "application/grpc" },
    }, &section);
    var message: [1200]u8 = undefined;
    var m = try frame(&message, 1, section[0..fields]);
    m += try frame(message[m..], 0, body);
    var frames: [1200]u8 = undefined;
    // The control stream with empty settings, then the request.
    var n = try quic.writeStream(&frames, 2, 0, &.{ 0, 4, 0 }, false);
    n += try quic.writeStream(frames[n..], 0, 0, message[0..m], true);

    var packet: [4096]u8 = undefined;
    const Collect = struct {
        data: [4096]u8 = undefined,
        len: usize = 0,
        fn visit(p: *anyopaque, s: quic.StreamSlice) void {
            const c: *@This() = @ptrCast(@alignCast(p));
            if (s.id != 0) return;
            const at: usize = @intCast(s.offset);
            @memcpy(c.data[at..][0..s.data.len], s.data);
            c.len = @max(c.len, at + s.data.len);
        }
    };
    var got: Collect = .{};
    quic.readStreams(try client.fetchFrames(port, "h3", frames[0..n], &packet), &got, Collect.visit);

    var status: []const u8 = "none";
    var text: []const u8 = "";
    var data: [4096]u8 = undefined;
    var size: usize = 0;
    var arena: [2][1024]u8 = undefined;
    var headers: [2][32]qpack.Header = undefined;
    var sections: usize = 0;
    var pos: usize = 0;
    while (pos < got.len) {
        const kind = try quic.readVarint(got.data[0..got.len], &pos);
        const len: usize = @intCast(try quic.readVarint(got.data[0..got.len], &pos));
        const part = got.data[pos..][0..len];
        pos += len;
        if (kind == 0) {
            @memcpy(data[size..][0..len], part);
            size += len;
        } else if (kind == 1) {
            const d = try qpack.decodeSection(part, &headers[sections], &arena[sections]);
            for (headers[sections][0..d.headers]) |h| {
                if (std.mem.eql(u8, h.name, "grpc-status")) status = h.value;
                if (std.mem.eql(u8, h.name, "grpc-message")) text = h.value;
            }
            sections += 1;
        }
    }
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.print("{s} {s}\n", .{ status, text });
    try out.interface.writeAll(data[0..size]);
    try out.interface.flush();
}

fn frame(dst: []u8, kind: u64, data: []const u8) !usize {
    var n = try quic.writeVarint(dst, kind);
    n += try quic.writeVarint(dst[n..], data.len);
    if (n + data.len > dst.len) return error.NoSpace;
    @memcpy(dst[n..][0..data.len], data);
    return n + data.len;
}
