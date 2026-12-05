// SPDX-License-Identifier: Apache-2.0
//! Root build for consumers that fetch this repository as a Zig package:
//!
//!   zig fetch --save git+https://github.com/pyrlyn/pixel-diff#<commit-or-tag>
//!
//! It forwards to the core package in core/ and re-exports its "pixeldiff"
//! module and static library, so `b.dependency("pixeldiff", ...)` works from the
//! repository root. Development happens in core/ (`moon run core:test`).
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const core = b.dependency("pixeldiff_core", .{ .target = target, .optimize = optimize });
    b.modules.put(b.graph.arena, b.graph.dupeString("pixeldiff"), core.module("pixeldiff")) catch @panic("OOM");
    b.installArtifact(core.artifact("pixeldiff"));
}
