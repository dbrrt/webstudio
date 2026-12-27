//! Serves the built application over HTTP/1.1, and the engine as gRPC over HTTP/2 and HTTP/3, with
//! Bolt. The application never depends on it: any static file host works.
//! Usage: webstudio-server [directory] [port] [certificate key]
const std = @import("std");
const Io = std.Io;
const bolt = @import("bolt");
const api = @import("api.zig");

const headers_common = [_]bolt.Header{
    .{ .name = "cache-control", .value = "no-cache" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
    .{ .name = "referrer-policy", .value = "no-referrer" },
    .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; connect-src 'self'; manifest-src 'self'; worker-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" },
};

/// OpenMint writes a theme script into each page, and loads its type from Google Fonts.
const headers_docs = [_]bolt.Header{
    .{ .name = "cache-control", .value = "no-cache" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
    .{ .name = "referrer-policy", .value = "no-referrer" },
    .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; font-src https://fonts.gstatic.com; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" },
};

threadlocal var redirect_to: [256]u8 = undefined;
threadlocal var index_path: [256]u8 = undefined;

/// Read once at the start: Bolt may still be sending a body after the handler returns.
var files: std.StringHashMapUnmanaged([]const u8) = .empty;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const root = if (args.len > 1) args[1] else "dist";
    const port = if (args.len > 2) std.fmt.parseInt(u16, args[2], 10) catch {
        std.debug.print("\"{s}\" is not a port. Give a number up to 65535, such as 8080.\n", .{args[2]});
        std.process.exit(1);
    } else 8080;
    if (args.len == 4 or args.len > 5) return error.CertificateAndKeyBelongTogether;
    const quic = args.len == 5;
    const io = init.io;
    const cwd = Io.Dir.cwd();

    var dir = try cwd.openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(arena);
    while (try walker.next(io)) |entry| if (entry.kind == .file) {
        const path = try arena.dupe(u8, entry.path);
        std.mem.replaceScalar(u8, path, '\\', '/');
        try files.put(arena, path, try dir.readFileAlloc(io, entry.path, arena, .limited(64 * 1024 * 1024)));
    };

    var server = bolt.Server.init("127.0.0.1", port, &handle, .{
        .grpc = true,
        .max_body_len = api.max_request,
        // See `http2_chunk` in api.zig.
        .max_concurrent_streams = 1,
        // Each worker holds two buffers of `max_body_len`, and calls to the engine take turns anyway.
        .workers = 2,
        .http3 = quic,
        .http3_cert_pem = if (quic) try cwd.readFileAlloc(io, args[3], arena, .limited(64 * 1024)) else "",
        .http3_key_pem = if (quic) try cwd.readFileAlloc(io, args[4], arena, .limited(64 * 1024)) else "",
    });
    try server.listen();
    std.debug.print("WebStudio is at http://127.0.0.1:{d}, with gRPC over HTTP/2{s}\n", .{ port, if (quic) " and HTTP/3 (QUIC)" else "" });
    try server.run();
}

fn handle(req: *const bolt.Request, resp: *bolt.Response) void {
    if (std.mem.startsWith(u8, req.target, api.prefix)) return api.handle(req, resp);
    resp.setHeader("content-type", "text/plain; charset=utf-8") catch {};
    if (req.version == .http_2 or req.version == .http_3) {
        // Bolt cannot send files of this size over these protocols; see `http2_chunk` in api.zig.
        resp.status = 421;
        resp.body = "Files are served over HTTP/1.1\n";
        return;
    }
    if (req.method != .GET and req.method != .HEAD) {
        resp.status = 405;
        resp.body = "Method not allowed\n";
        return;
    }
    if (folder(req.target)) |name| {
        resp.status = 302;
        resp.headers_len = 0;
        const location = std.fmt.bufPrint(&redirect_to, "{s}/", .{name}) catch return missing(resp);
        resp.setHeader("location", location) catch {};
        resp.body = "";
        return;
    }
    var path = resolve(req.target) orelse return missing(resp);
    var body = files.get(path);
    if (body == null) {
        const nested = std.fmt.bufPrint(&index_path, "{s}/index.html", .{path}) catch return missing(resp);
        if (files.get(nested)) |page| {
            path = nested;
            body = page;
        }
    }
    const content = body orelse return missing(resp);
    resp.headers_len = 0;
    resp.setHeader("content-type", mime(path)) catch {};
    const headers = if (std.mem.startsWith(u8, path, "docs/")) headers_docs else headers_common;
    for (headers) |h| resp.setHeader(h.name, h.value) catch {};
    resp.body = content;
}

fn missing(resp: *bolt.Response) void {
    resp.status = 404;
    resp.body = "Not found\n";
}

/// Only plain names below the served directory are allowed.
fn resolve(target: []const u8) ?[]const u8 {
    const end = std.mem.indexOfAny(u8, target, "?#") orelse target.len;
    if (end == 0 or target[0] != '/') return null;
    var path = target[1..end];
    if (path.len == 0) return "index.html";
    // Directory URLs, with or without the slash, open that folder's page.
    if (path[path.len - 1] == '/') path = path[0 .. path.len - 1];
    if (path.len == 0) return "index.html";
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (part.len == 0 or (part[0] == '.' and !std.mem.eql(u8, part, ".well-known"))) return null;
    for (path) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "/._-", c) == null) return null;
    if (std.mem.eql(u8, path, "layers")) return "layers/index.html";
    if (std.mem.eql(u8, path, "paths")) return "paths/index.html";
    if (std.mem.eql(u8, path, "sound")) return "sound/index.html";
    if (std.mem.eql(u8, path, "film")) return "film/index.html";
    if (std.mem.eql(u8, path, "fig")) return "fig/index.html";
    if (std.mem.eql(u8, path, "texture")) return "texture/index.html";
    if (std.mem.eql(u8, path, "docs")) return "docs/index.html";
    return path;
}

/// Folder URLs need a trailing slash, so that the page loads files from its folder.
fn folder(target: []const u8) ?[]const u8 {
    const end = std.mem.indexOfAny(u8, target, "?#") orelse target.len;
    if (end < 2 or target[0] != '/') return null;
    const path = target[1..end];
    if (std.mem.eql(u8, path, "layers") or std.mem.eql(u8, path, "paths") or std.mem.eql(u8, path, "sound") or std.mem.eql(u8, path, "film") or std.mem.eql(u8, path, "fig") or std.mem.eql(u8, path, "texture") or std.mem.eql(u8, path, "docs")) return path;
    if (std.mem.startsWith(u8, path, "docs/") and path[path.len - 1] != '/' and std.mem.indexOfScalar(u8, path, '.') == null) return path;
    return null;
}

fn mime(path: []const u8) []const u8 {
    const types = .{
        .{ ".html", "text/html; charset=utf-8" }, .{ ".js", "text/javascript; charset=utf-8" },
        .{ ".css", "text/css; charset=utf-8" },   .{ ".wasm", "application/wasm" },
        .{ ".ttf", "font/ttf" },                 .{ ".svg", "image/svg+xml" },             .{ ".webmanifest", "application/manifest+json" },
        .{ ".json", "application/json" },        .{ ".txt", "text/plain; charset=utf-8" }, .{ ".md", "text/markdown; charset=utf-8" },
        .{ ".xml", "application/xml" },
    };
    inline for (types) |t| if (std.mem.endsWith(u8, path, t[0])) return t[1];
    return "application/octet-stream";
}

test resolve {
    const t = std.testing;
    try t.expectEqualStrings("index.html", resolve("/").?);
    try t.expectEqualStrings("a/b.js", resolve("/a/b.js?x=1").?);
    try t.expectEqualStrings("layers", folder("/layers").?);
    try t.expectEqualStrings("paths", folder("/paths?x=1").?);
    try t.expectEqual(null, folder("/layers/"));
    try t.expectEqualStrings("layers/index.html", resolve("/layers").?);
    try t.expectEqualStrings("layers/index.html", resolve("/layers/").?);
    try t.expectEqualStrings("paths/index.html", resolve("/paths").?);
    try t.expectEqualStrings("paths/index.html", resolve("/paths/").?);
    try t.expectEqualStrings("sound/index.html", resolve("/sound").?);
    try t.expectEqualStrings("sound/index.html", resolve("/sound/").?);
    try t.expectEqualStrings("film/index.html", resolve("/film").?);
    try t.expectEqualStrings("film/index.html", resolve("/film/").?);
    try t.expectEqualStrings("fig/index.html", resolve("/fig/").?);
    try t.expectEqualStrings("texture/index.html", resolve("/texture/").?);
    try t.expectEqualStrings("layers/index.html", resolve("/layers/index.html").?);
    try t.expectEqualStrings("docs", folder("/docs").?);
    try t.expectEqualStrings("docs/photofool", folder("/docs/photofool").?);
    try t.expectEqual(null, folder("/docs/"));
    try t.expectEqualStrings("docs/index.html", resolve("/docs").?);
    try t.expectEqualStrings("docs/index.html", resolve("/docs/").?);
    try t.expectEqualStrings("docs/photofool", resolve("/docs/photofool/").?);
    try t.expectEqualStrings("docs/.well-known/llms.txt", resolve("/docs/.well-known/llms.txt").?);
    for ([_][]const u8{ "/../x", "/a/../x", "//etc", "/%2e%2e/x", "/.git/config", "x", "", "/a\\b" }) |bad|
        try t.expectEqual(null, resolve(bad));
}

test {
    _ = api;
}
