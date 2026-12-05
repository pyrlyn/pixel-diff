// SPDX-License-Identifier: Apache-2.0
//! Build for the pixel-diff Zig core.
//!
//!   zig build                 static library + header in zig-out/
//!   zig build test            unit tests
//!   zig build fmt-check       verify formatting
//!
//! As a dependency (build.zig.zon), import the "pixeldiff" module or link the
//! "pixeldiff" static library artifact.
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Pure Zig module for Zig consumers; no libc required.
    const mod = b.addModule("pixeldiff", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const strip = b.option(bool, "strip", "Strip debug info from the static library") orelse (optimize != .debug);

    // C ABI static library; uses the C allocator, so it links libc.
    const lib_mod = b.createModule(.{
        .root_source_file = b.path("src/c_api.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .pic = true,
        .strip = strip,
    });
    const lib = b.addLibrary(.{
        .name = "pixeldiff",
        .linkage = .static,
        .root_module = lib_mod,
    });
    lib.installHeader(b.path("include/pixeldiff.h"), "pixeldiff.h");
    b.installArtifact(lib);

    const unit_tests = b.addTest(.{ .root_module = mod });
    const c_api_tests = b.addTest(.{ .root_module = lib_mod });
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&b.addRunArtifact(unit_tests).step);
    test_step.dependOn(&b.addRunArtifact(c_api_tests).step);

    const fmt = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src"), b.path("bench") }, .check = true });
    const bench = b.addExecutable(.{
        .name = "pixeldiff-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "pixeldiff", .module = mod }},
        }),
    });
    const run_bench = b.addRunArtifact(bench);
    run_bench.addPassthruArgs();
    b.step("bench", "Run the stage benchmark (pass two PNG paths after --)").dependOn(&run_bench.step);

    b.step("fmt-check", "Check formatting").dependOn(&fmt.step);
}
