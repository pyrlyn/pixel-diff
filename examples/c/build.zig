// SPDX-License-Identifier: Apache-2.0
//! The C example from docs/c-abi.md, linked against the core's static library.
//!
//!   zig build test                       runs it on fixtures/sample and checks the output
//!   zig build run -- e.png a.png out.png
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const core = b.dependency("pixeldiff_core", .{ .target = target, .optimize = optimize });

    const mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    mod.addCSourceFile(.{ .file = b.path("compare.c"), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    mod.linkLibrary(core.artifact("pixeldiff"));
    const exe = b.addExecutable(.{ .name = "compare", .root_module = mod });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the example").dependOn(&run.step);

    // The diff image must be byte-identical to the golden file the Swift and Kotlin tests use.
    const sample = b.addRunArtifact(exe);
    sample.addFileArg(b.path("../../fixtures/sample/expected.png"));
    sample.addFileArg(b.path("../../fixtures/sample/actual.png"));
    const diff = sample.addOutputFileArg("diff.png");
    sample.expectExitCode(1);
    sample.expectStdOutEqual(
        \\0.1.2 FAIL: 2736 px, 2 region(s)
        \\  #1 colorChange Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 80x30 px region at (20, 20).
        \\  #2 shift Content moved by (4, 2) px within a 44x26 px region at (120, 90).
        \\
    );
    const check = b.addSystemCommand(&.{ "cmp", "-s" });
    check.addFileArg(diff);
    check.addFileArg(b.path("../../fixtures/golden/sample-diff.png"));
    b.step("test", "Run the example on fixtures/sample").dependOn(&check.step);
}
