const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const wasm = b.addExecutable(.{
        .name = "engine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/abi.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    wasm.stack_size = 1024 * 1024;
    b.installArtifact(wasm);

    const server = b.addExecutable(.{
        .name = "webstudio-server",
        .root_module = b.createModule(.{
            .root_source_file = b.path("server/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(server);

    const test_step = b.step("test", "Run every native test");
    for ([_][2][]const u8{ .{ "engine", "engine/src/tests.zig" }, .{ "server", "server/main.zig" } }) |suite| {
        const t = b.addTest(.{ .name = suite[0], .root_module = b.createModule(.{
            .root_source_file = b.path(suite[1]),
            .target = target,
            .optimize = optimize,
        }) });
        const run = &b.addRunArtifact(t).step;
        test_step.dependOn(run);
        b.step(b.fmt("test-{s}", .{suite[0]}), b.fmt("Run the {s} tests", .{suite[0]})).dependOn(run);
    }
}
