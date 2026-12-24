//! Serves the built application. Editing never depends on it: any static file host works.
//! Usage: webstudio-server [directory] [port]
const std = @import("std");
const Io = std.Io;

const headers_common = [_]std.http.Header{
    .{ .name = "cache-control", .value = "no-cache" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
    .{ .name = "referrer-policy", .value = "no-referrer" },
    .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; connect-src 'self'; manifest-src 'self'; worker-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" },
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const root = if (args.len > 1) args[1] else "dist";
    const port = if (args.len > 2) try std.fmt.parseInt(u16, args[2], 10) else 8080;
    const io = init.io;
    const dir = try Io.Dir.cwd().openDir(io, root, .{});
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    var listener = try address.listen(io, .{ .reuse_address = true });
    std.debug.print("WebStudio is at http://127.0.0.1:{d}\n", .{port});
    var group: Io.Group = .init;
    defer group.cancel(io);
    while (true) {
        const stream = listener.accept(io) catch |e| switch (e) {
            error.ConnectionAborted => continue,
            else => return e,
        };
        group.concurrent(io, serve, .{ io, init.gpa, dir, stream }) catch stream.close(io);
    }
}

fn serve(io: Io, gpa: std.mem.Allocator, dir: Io.Dir, stream: Io.net.Stream) Io.Cancelable!void {
    defer stream.close(io);
    var in: [16 * 1024]u8 = undefined;
    var out: [16 * 1024]u8 = undefined;
    var reader: Io.net.Stream.Reader = .init(stream, io, &in);
    var writer: Io.net.Stream.Writer = .init(stream, io, &out);
    var http: std.http.Server = .init(&reader.interface, &writer.interface);
    while (true) {
        var request = http.receiveHead() catch return;
        respond(io, gpa, dir, &request) catch return;
    }
}

fn respond(io: Io, gpa: std.mem.Allocator, dir: Io.Dir, request: *std.http.Server.Request) !void {
    if (request.head.method != .GET and request.head.method != .HEAD)
        return request.respond("Method not allowed\n", .{ .status = .method_not_allowed });
    const path = resolve(request.head.target) orelse return request.respond("Not found\n", .{ .status = .not_found });
    const body = dir.readFileAlloc(io, path, gpa, .limited(64 * 1024 * 1024)) catch
        return request.respond("Not found\n", .{ .status = .not_found });
    defer gpa.free(body);
    try request.respond(body, .{ .extra_headers = &([_]std.http.Header{.{ .name = "content-type", .value = mime(path) }} ++ headers_common) });
}

/// Only plain names below the served directory are allowed.
fn resolve(target: []const u8) ?[]const u8 {
    const end = std.mem.indexOfAny(u8, target, "?#") orelse target.len;
    if (end == 0 or target[0] != '/') return null;
    const path = target[1..end];
    if (path.len == 0) return "index.html";
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (part.len == 0 or part[0] == '.') return null;
    for (path) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "/._-", c) == null) return null;
    return path;
}

fn mime(path: []const u8) []const u8 {
    const types = .{
        .{ ".html", "text/html; charset=utf-8" },       .{ ".js", "text/javascript; charset=utf-8" },
        .{ ".css", "text/css; charset=utf-8" },         .{ ".wasm", "application/wasm" },
        .{ ".svg", "image/svg+xml" },                   .{ ".webmanifest", "application/manifest+json" },
    };
    inline for (types) |t| if (std.mem.endsWith(u8, path, t[0])) return t[1];
    return "application/octet-stream";
}

test resolve {
    const t = std.testing;
    try t.expectEqualStrings("index.html", resolve("/").?);
    try t.expectEqualStrings("a/b.js", resolve("/a/b.js?x=1").?);
    for ([_][]const u8{ "/../x", "/a/../x", "//etc", "/%2e%2e/x", "/.git/config", "x", "", "/a\\b" }) |bad|
        try t.expectEqual(null, resolve(bad));
}
