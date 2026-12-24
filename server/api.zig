//! The engine as a gRPC service; see specs/002-bolt-web-api/contracts/grpc-api.md.
const std = @import("std");
const bolt = @import("bolt");
const engine = @import("engine");
const pb = bolt.protobuf;

pub const prefix = "/webstudio.v1.Engine/";
/// The largest image or file a call may carry.
pub const max_request = 64 * 1024 * 1024;
/// Bolt closes an HTTP/2 connection when a reply exceeds the client's flow-control window, which is
/// 64 KiB in most clients and may be half used. This fits as long as calls run one at a time.
const http2_chunk = 16 * 1024;
/// Bolt answers an HTTP/3 request in one datagram, and that has to fit a common network packet.
const http3_chunk = 1000;

const CommandRequest = struct {
    json: []const u8 = "",
    pub const proto = .{pb.string("json", 1)};
};
const OpenRequest = struct {
    name: []const u8 = "",
    data: []const u8 = "",
    pub const proto = .{ pb.string("name", 1), pb.bytes("data", 2) };
};
const AddImageRequest = struct {
    name: []const u8 = "",
    width: u32 = 0,
    height: u32 = 0,
    pixels: []const u8 = "",
    as_document: bool = false,
    pub const proto = .{ pb.string("name", 1), pb.uint32("width", 2), pb.uint32("height", 3), pb.bytes("pixels", 4), pb.boolean("as_document", 5) };
};
const ExportRequest = struct {
    scale: f64 = 0,
    pub const proto = .{pb.double("scale", 1)};
};
const ReadRequest = struct {
    id: u32 = 0,
    offset: u64 = 0,
    pub const proto = .{ pb.uint32("id", 1), pb.uint64("offset", 2) };
};
const Result = struct {
    id: u32 = 0,
    size: u64 = 0,
    data: []const u8 = "",
    pub const proto = .{ pb.uint32("id", 1), pb.uint64("size", 2), pb.bytes("data", 3) };
};

const Method = enum { Commands, Command, State, Open, AddImage, Save, ExportPng, Read };

const Status = enum(u8) {
    invalid_argument = 3,
    not_found = 5,
    resource_exhausted = 8,
    failed_precondition = 9,
    aborted = 10,
    out_of_range = 11,
    unimplemented = 12,
    internal = 13,

    fn text(s: Status) []const u8 {
        return switch (s) {
            inline else => |v| std.fmt.comptimePrint("{d}", .{@intFromEnum(v)}),
        };
    }
};

/// The engine has one session and one result, so calls from Bolt's workers take turns.
var mutex: std.c.pthread_mutex_t = .{};
/// Names the engine's current result.
var result_id: u32 = 0;

/// Bolt sends the reply on the thread that ran the handler, before that thread's next call.
threadlocal var reply: [http2_chunk + 64]u8 = undefined;
threadlocal var reason: [256]u8 = undefined;

pub fn handle(req: *const bolt.Request, resp: *bolt.Response) void {
    const kind = req.header("content-type") orelse "";
    const grpc = std.ascii.eqlIgnoreCase(kind, "application/grpc") or std.ascii.eqlIgnoreCase(kind, "application/grpc+proto");
    if (req.method != .POST or req.version == .http_1_1 or !grpc) {
        resp.status = 415;
        resp.body = "This address takes gRPC calls over HTTP/2 or HTTP/3\n";
        return;
    }
    const method = std.meta.stringToEnum(Method, req.target[prefix.len..]) orelse
        return fail(resp, .unimplemented, "This method does not exist.");
    const chunk: usize = if (req.version == .http_3) http3_chunk else http2_chunk;

    _ = std.c.pthread_mutex_lock(&mutex);
    defer _ = std.c.pthread_mutex_unlock(&mutex);
    run(method, req.body, chunk, resp) catch fail(resp, .invalid_argument, "The request message is malformed.");
}

fn run(method: Method, body: []const u8, chunk: usize, resp: *bolt.Response) pb.Error!void {
    if (method == .Read) {
        const m = try decode(ReadRequest, body);
        if (m.id == 0 or m.id != result_id) return fail(resp, .aborted, "Another call replaced this result. Make the original call again.");
        return send(resp, m.offset, chunk);
    }
    // Even a failed call can replace the engine's result.
    result_id +%= 1;
    if (result_id == 0) result_id = 1;
    const failed = switch (method) {
        .Read => unreachable,
        .Commands => engine.ws_commands(),
        .State => engine.ws_state(),
        .Save => engine.ws_save(0),
        .Command => blk: {
            const m = try decode(CommandRequest, body);
            const code = engine.ws_command(m.json.ptr, m.json.len);
            break :blk if (code != 0) code else engine.ws_state();
        },
        .Open => blk: {
            const m = try decode(OpenRequest, body);
            break :blk engine.ws_open(m.data.ptr, m.data.len, m.name.ptr, m.name.len);
        },
        .AddImage => blk: {
            const m = try decode(AddImageRequest, body);
            // The engine trusts its caller about the length, and refuses larger sides by itself.
            if (m.width <= 16384 and m.height <= 16384 and @as(u64, m.width) * m.height * 4 != m.pixels.len)
                return fail(resp, .invalid_argument, "The pixels must hold width x height x 4 bytes.");
            const limit = std.math.maxInt(i32);
            const code = engine.ws_add_image(m.pixels.ptr, @intCast(@min(m.width, limit)), @intCast(@min(m.height, limit)), m.name.ptr, m.name.len, @intFromBool(m.as_document));
            break :blk if (code != 0) code else engine.ws_state();
        },
        .ExportPng => blk: {
            const m = try decode(ExportRequest, body);
            break :blk engine.ws_export_png(if (m.scale == 0) 1 else m.scale);
        },
    };
    if (failed != 0) return engineError(resp);
    send(resp, 0, chunk);
}

fn decode(comptime T: type, body: []const u8) pb.Error!T {
    var m: T = .{};
    try pb.decode(T, body, &m);
    return m;
}

fn send(resp: *bolt.Response, offset: u64, chunk: usize) void {
    const all = engine.ws_result_ptr()[0..engine.ws_result_len()];
    if (offset > all.len) return fail(resp, .out_of_range, "The offset is past the end of the result.");
    const rest = all[@intCast(offset)..];
    const part: Result = .{ .id = result_id, .size = all.len, .data = rest[0..@min(rest.len, chunk)] };
    const n = pb.encode(Result, &part, &reply) catch return fail(resp, .internal, "The reply could not be written.");
    resp.body = reply[0..n];
}

fn fail(resp: *bolt.Response, status: Status, message: []const u8) void {
    resp.body = "";
    resp.setHeader("grpc-status", status.text()) catch {};
    resp.setHeader("grpc-message", message) catch {};
}

/// Passes on the error that the engine left as its result.
fn engineError(resp: *bolt.Response) void {
    var memory: [2048]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&memory);
    const Failure = struct { @"error": []const u8, message: []const u8 };
    const json = engine.ws_result_ptr()[0..engine.ws_result_len()];
    const e = std.json.parseFromSliceLeaky(Failure, fixed.allocator(), json, .{}) catch
        return fail(resp, .resource_exhausted, "There is not enough memory for this.");
    const n = @min(e.message.len, reason.len);
    @memcpy(reason[0..n], e.message[0..n]);
    fail(resp, statusOf(e.@"error"), reason[0..n]);
}

fn statusOf(name: []const u8) Status {
    const table = .{
        .{ "OutOfMemory", .resource_exhausted }, .{ "TooLarge", .resource_exhausted },
        .{ "NoDocument", .not_found },           .{ "NoSuchLayer", .not_found },
        .{ "InvalidParams", .invalid_argument }, .{ "UnknownCommand", .invalid_argument },
        .{ "BadFile", .invalid_argument },       .{ "Unsupported", .invalid_argument },
    };
    inline for (table) |row| if (std.mem.eql(u8, name, row[0])) return row[1];
    return .failed_precondition;
}

const t = std.testing;

fn call(method: []const u8, message: anytype, version: bolt.Version, resp: *bolt.Response) !Result {
    var buffer: [512]u8 = undefined;
    const n = try pb.encode(@TypeOf(message), &message, &buffer);
    return callRaw(method, buffer[0..n], version, resp);
}

fn callRaw(method: []const u8, body: []const u8, version: bolt.Version, resp: *bolt.Response) !Result {
    const S = struct {
        var target: [64]u8 = undefined;
    };
    resp.reset(&.{});
    const headers = [_]bolt.Header{.{ .name = "content-type", .value = "application/grpc" }};
    handle(&.{
        .method = .POST,
        .target = try std.fmt.bufPrint(&S.target, "{s}{s}", .{ prefix, method }),
        .version = version,
        .headers = &headers,
        .body = body,
        .keep_alive = true,
    }, resp);
    return decode(Result, resp.body);
}

fn statusIn(resp: *const bolt.Response) []const u8 {
    for (resp.headers_buf[0..resp.headers_len]) |h| if (std.mem.eql(u8, h.name, "grpc-status")) return h.value;
    return "0";
}

test "results are cut to what each protocol can carry, and can be read to the end" {
    defer engine.reset();
    var resp: bolt.Response = undefined;
    for ([_]bolt.Version{ .http_2, .http_3 }, [_]usize{ http2_chunk, http3_chunk }) |version, chunk| {
        const first = try call("Commands", CommandRequest{}, version, &resp);
        try t.expectEqualStrings("0", statusIn(&resp));
        try t.expectEqual(@min(chunk, first.size), first.data.len);
        var got: u64 = first.data.len;
        while (got < first.size) {
            const r = try call("Read", ReadRequest{ .id = first.id, .offset = got }, version, &resp);
            try t.expect(r.data.len > 0 and r.data.len <= chunk);
            got += r.data.len;
        }
        try t.expectEqual(first.size, got);
        const end = try call("Read", ReadRequest{ .id = first.id, .offset = got }, version, &resp);
        try t.expectEqual(0, end.data.len);
        _ = try call("Read", ReadRequest{ .id = first.id, .offset = got + 1 }, version, &resp);
        try t.expectEqualStrings("11", statusIn(&resp));
    }
}

test "bad calls are refused" {
    defer engine.reset();
    var resp: bolt.Response = undefined;
    _ = try call("Save", CommandRequest{}, .http_2, &resp);
    try t.expectEqualStrings("5", statusIn(&resp));
    for ([_][]const u8{ "\xff", "\x0a\x05ab", "\x0a\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff" }) |bytes| for ([_][]const u8{ "Command", "Open", "AddImage", "Read" }) |method| {
        _ = try callRaw(method, bytes, .http_2, &resp);
        try t.expectEqualStrings("3", statusIn(&resp));
    };
    for ([_]AddImageRequest{
        .{ .width = 2, .height = 2, .pixels = "short", .as_document = true },
        .{ .as_document = true },
    }) |m| {
        _ = try call("AddImage", m, .http_2, &resp);
        try t.expect(!std.mem.eql(u8, statusIn(&resp), "0"));
    }
    for ([_]u32{ 16385, 1 << 31, std.math.maxInt(u32) }) |side| {
        _ = try call("AddImage", AddImageRequest{ .width = side, .height = side, .as_document = true }, .http_2, &resp);
        try t.expectEqualStrings("8", statusIn(&resp));
    }
}
