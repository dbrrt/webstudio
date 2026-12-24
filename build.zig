const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const wasm = b.addExecutable(.{
        .name = "engine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/abi.zig"),
            // Every supported browser has these; see the constitution for the versions.
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory, .nontrapping_fptoint, .sign_ext }) }),
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    wasm.stack_size = 1024 * 1024;
    b.installArtifact(wasm);
    b.step("engine", "Build the engine for the browser").dependOn(&b.addInstallArtifact(wasm, .{}).step);

    const native_engine = b.createModule(.{
        .root_source_file = b.path("engine/src/abi.zig"),
        .target = target,
        .optimize = optimize,
    });
    const bolt = b.dependency("bolt", .{ .target = target, .optimize = optimize });
    const server_module = b.createModule(.{
        .root_source_file = b.path("server/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "bolt", .module = bolt.module("bolt") },
            .{ .name = "engine", .module = native_engine },
        },
    });
    const server = b.addExecutable(.{ .name = "webstudio-server", .root_module = server_module });
    b.installArtifact(server);
    b.step("server", "Build the server").dependOn(&b.addInstallArtifact(server, .{}).step);

    const client_files = b.addWriteFiles();
    _ = client_files.addCopyDirectory(bolt.path("src"), "", .{});
    const quic_client = b.addExecutable(.{ .name = "quic-client", .root_module = b.createModule(.{
        .root_source_file = client_files.addCopyFile(b.path("tests/server/quic_client.zig"), "quic_client.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    b.step("quic-client", "Build the HTTP/3 client for the server tests").dependOn(&b.addInstallArtifact(quic_client, .{}).step);

    const engine_tests = b.createModule(.{
        .root_source_file = b.path("engine/src/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    engine_tests.addAnonymousImport("test_font", .{ .root_source_file = b.path("web/public/fonts/LiberationSans-Regular.ttf") });
    const test_step = b.step("test", "Run every native test");
    for ([_]struct { []const u8, *std.Build.Module }{ .{ "engine", engine_tests }, .{ "server", server_module } }) |suite| {
        const t = b.addTest(.{ .name = suite[0], .root_module = suite[1] });
        const run = &b.addRunArtifact(t).step;
        test_step.dependOn(run);
        b.step(b.fmt("test-{s}", .{suite[0]}), b.fmt("Run the {s} tests", .{suite[0]})).dependOn(run);
    }
}
