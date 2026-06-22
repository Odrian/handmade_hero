const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const win32_dep = b.dependency("win32", .{});
    const win32_module = win32_dep.module("win32");

    const engine_dll = b.addLibrary(.{
        .name = "engine_lib",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/engine.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
        .linkage = .dynamic,
    });

    const exe = b.addExecutable(.{
        .name = "engine",
        .root_module = b.createModule(.{
            .root_source_file = switch (target.result.os.tag) {
                .windows => b.path("src/main_win32.zig"),
                // .linux => b.path("src/main_linux.zig"),
                // .macos => b.path("src/main_macos.zig"),
                else => @panic("unknown os")
            },
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "win32", .module = win32_module },
            },
            .link_libc = true,
        }),
    });

    // exe.root_module.linkLibrary(sdl_lib);

    // exe.subsystem = .windows;

    b.installArtifact(engine_dll);
    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    // Allow args as `zig build run -- args...`
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    // run tests from main
    const run_exe_tests = b.addRunArtifact(
        b.addTest(.{
            .root_module = exe.root_module,
        })
    );

    // zig build test
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);
}
