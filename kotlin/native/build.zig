// SPDX-License-Identifier: Apache-2.0
//! Native libraries for the Kotlin Multiplatform wrapper, built from the same core sources as
//! the Swift XCFramework. Gradle (kotlin/pixeldiff/build.gradle.kts) runs one step per target:
//!
//!   zig build static -Dtarget=<triple>     lib/libpixeldiff.a + include/pixeldiff.h (cinterop)
//!   zig build jni -Dtarget=<triple> -Djni-include=<jdk>/include -Djni-md-include=<jdk>/include/<os>
//!                                          lib/libpixeldiff_jni.{dylib,so} (JVM)
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // Gradle passes -Doptimize=ReleaseFast, the same mode as the XCFramework.
    const optimize = b.standardOptimizeOption(.{});
    const core = b.dependency("pixeldiff_core", .{});
    const c_api = core.path("src/c_api.zig");
    const header = core.path("include/pixeldiff.h");

    const static_mod = b.createModule(.{
        .root_source_file = c_api,
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .pic = true,
        .strip = true,
    });
    const static_lib = b.addLibrary(.{ .name = "pixeldiff", .linkage = .static, .root_module = static_mod });
    // Kotlin/Native links with its own toolchain, which does not provide Zig's compiler-rt
    // helpers, so the archive must carry them.
    static_lib.bundle_compiler_rt = true;
    const static_step = b.step("static", "Static library + header for Kotlin/Native cinterop");
    static_step.dependOn(&b.addInstallArtifact(static_lib, .{}).step);
    static_step.dependOn(&b.addInstallHeaderFile(header, "pixeldiff.h").step);

    const jni_step = b.step("jni", "JNI shared library for the JVM");
    const jni_include = b.option([]const u8, "jni-include", "Path to the JDK include directory (jni.h)");
    const jni_md_include = b.option([]const u8, "jni-md-include", "Path to the JDK platform include directory (jni_md.h)");
    if (jni_include == null or jni_md_include == null) {
        jni_step.dependOn(&b.addFail("jni needs -Djni-include and -Djni-md-include").step);
        return;
    }
    const jni_mod = b.createModule(.{
        .root_source_file = c_api,
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .pic = true,
        .strip = true,
    });
    jni_mod.addIncludePath(core.path("include"));
    // jni.h is the JDK's. LP64 targets share the host jni_md.h. Windows is LLP64 and must be given
    // kotlin/native/include/win32 instead; the shim still only moves integers and pointers.
    jni_mod.addSystemIncludePath(.{ .cwd_relative = jni_include.? });
    jni_mod.addSystemIncludePath(.{ .cwd_relative = jni_md_include.? });
    // Linux hosts with more than one GCC (Ubuntu 24.04: gcc-13 and gcc-14) make Clang emit
    // -Wgcc-install-dir-libstdcxx. -Werror would turn that host diagnostic into a failed JNI
    // build. The flag is Linux-only: other Clang toolchains reject the unknown warning group.
    const jni_cflags: []const []const u8 = if (target.result.os.tag == .linux)
        &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden", "-Wno-gcc-install-dir-libstdcxx" }
    else
        &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden" };
    jni_mod.addCSourceFile(.{
        .file = b.path("pixeldiff_jni.c"),
        .flags = jni_cflags,
    });
    const jni_lib = b.addLibrary(.{ .name = "pixeldiff_jni", .linkage = .dynamic, .root_module = jni_mod });
    jni_step.dependOn(&b.addInstallArtifact(jni_lib, .{}).step);
}
