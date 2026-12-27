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
    const sound = b.addExecutable(.{
        .name = "sound",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/sound/abi.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory, .nontrapping_fptoint, .sign_ext }) }),
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    sound.entry = .disabled;
    sound.rdynamic = true;
    sound.stack_size = 1024 * 1024;
    b.installArtifact(sound);
    const film = b.addExecutable(.{
        .name = "film",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/film/abi.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory, .nontrapping_fptoint, .sign_ext }) }),
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    film.entry = .disabled;
    film.rdynamic = true;
    film.stack_size = 1024 * 1024;
    b.installArtifact(film);
    const engine_step = b.step("engine", "Build only the engine");
    engine_step.dependOn(&b.addInstallArtifact(wasm, .{}).step);
    engine_step.dependOn(&b.addInstallArtifact(sound, .{}).step);
    engine_step.dependOn(&b.addInstallArtifact(film, .{}).step);
    const fig = b.addExecutable(.{
        .name = "fig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/fig/abi.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory, .nontrapping_fptoint, .sign_ext }) }),
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    fig.entry = .disabled;
    fig.rdynamic = true;
    fig.stack_size = 1024 * 1024;
    b.installArtifact(fig);
    engine_step.dependOn(&b.addInstallArtifact(fig, .{}).step);
    const texture = b.addExecutable(.{
        .name = "texture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/texture/abi.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory, .nontrapping_fptoint, .sign_ext }) }),
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    texture.entry = .disabled;
    texture.rdynamic = true;
    texture.stack_size = 1024 * 1024;
    b.installArtifact(texture);
    engine_step.dependOn(&b.addInstallArtifact(texture, .{}).step);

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
    b.step("server", "Build only the server").dependOn(&b.addInstallArtifact(server, .{}).step);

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
    const sound_tests = b.createModule(.{
        .root_source_file = b.path("engine/src/sound/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    const film_tests = b.createModule(.{
        .root_source_file = b.path("engine/src/film/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    const test_step = b.step("test", "Run every native test");
    const fig_tests = b.createModule(.{
        .root_source_file = b.path("engine/src/fig/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    const texture_tests = b.createModule(.{
        .root_source_file = b.path("engine/src/texture/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    for ([_]struct { []const u8, *std.Build.Module }{ .{ "engine", engine_tests }, .{ "sound", sound_tests }, .{ "film", film_tests }, .{ "fig", fig_tests }, .{ "texture", texture_tests }, .{ "server", server_module } }) |suite| {
        const t = b.addTest(.{ .name = suite[0], .root_module = suite[1] });
        const run = &b.addRunArtifact(t).step;
        test_step.dependOn(run);
        b.step(b.fmt("test-{s}", .{suite[0]}), b.fmt("Run the {s} tests", .{suite[0]})).dependOn(run);
    }
}
