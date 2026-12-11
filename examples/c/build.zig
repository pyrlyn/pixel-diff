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
        \\0.2.0 FAIL: 2736 px, 2 region(s)
        \\  #1 colorChange Color changed from #3366FF to #FF2D55 (deltaE 118.5) in a 80x30 px region at (20, 20).
        \\  #2 shift Content moved by (4, 2) px within a 44x26 px region at (120, 90).
        \\
    );
    const check = b.addSystemCommand(&.{ "cmp", "-s" });
    check.addFileArg(diff);
    check.addFileArg(b.path("../../fixtures/golden/sample-diff.png"));

    const suite_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    suite_mod.addCSourceFile(.{ .file = b.path("suite.c"), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    suite_mod.linkLibrary(core.artifact("pixeldiff"));
    const suite = b.addExecutable(.{ .name = "suite", .root_module = suite_mod });
    b.installArtifact(suite);
    const suite_run = b.addRunArtifact(suite);
    const heatmap = suite_run.addOutputFileArg("heatmap.png");
    const synthetic = "../../fixtures/synthetic";
    suite_run.addFileArg(b.path(synthetic ++ "/identical.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/shift-expected.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/shift-actual.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/size-expected.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/size-actual.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/ssim-expected.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/ssim-actual.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/mask-expected.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/mask-actual.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/alpha-expected.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/alpha-actual.png"));
    suite_run.addFileArg(b.path(synthetic ++ "/bad.bin"));
    suite_run.expectExitCode(0);
    const report = suite_run.captureStdOut(.{});
    const report_check = b.addSystemCommand(&.{ "cmp", "-s" });
    report_check.addFileArg(report);
    report_check.addFileArg(b.path(synthetic ++ "/report.txt"));
    const heat_check = b.addSystemCommand(&.{ "cmp", "-s" });
    heat_check.addFileArg(heatmap);
    heat_check.addFileArg(b.path(synthetic ++ "/ssim-heatmap.png"));
    heat_check.step.dependOn(&report_check.step);

    const test_step = b.step("test", "Run the example on fixtures/sample and the shared synthetic set");
    test_step.dependOn(&check.step);
    test_step.dependOn(&heat_check.step);
}
