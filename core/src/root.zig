//! pixel-diff: screenshot comparison core.
//!
//! Pure Zig, no I/O and no dependencies beyond the standard library. The same
//! functionality is exported with a C ABI (see `c_api.zig` and
//! `include/pixeldiff.h`) for bindings in other languages.
const std = @import("std");

pub const image = @import("image.zig");
pub const png = @import("png.zig");
pub const color = @import("color.zig");
pub const compare = @import("compare.zig");
pub const render = @import("render.zig");
pub const html = @import("html.zig");
pub const report = @import("report.zig");
pub const font = @import("font.zig");

pub const Image = image.Image;
pub const Rgba = image.Rgba;
pub const Options = compare.Options;
pub const Result = compare.Result;
pub const Region = compare.Region;
pub const Kind = compare.Kind;
pub const Reason = compare.Reason;
pub const Rect = compare.Rect;
pub const Box = compare.Box;
pub const Style = render.Style;

pub const version: [:0]const u8 = report.version;

/// Which diff artifacts to write. `png` is the default.
pub const OutputFormat = enum(u8) {
    png = 0,
    html = 1,
    both = 2,

    pub const default: OutputFormat = .png;
    const all = [_]OutputFormat{ .png, .html, .both };

    /// Parses "png", "html" or "both" (ASCII case-insensitive, surrounding spaces ignored).
    pub fn parse(text: []const u8) ?OutputFormat {
        const t = std.mem.trim(u8, text, " \t\r\n");
        for (all) |f| {
            if (std.ascii.eqlIgnoreCase(t, @tagName(f))) return f;
        }
        return null;
    }

    pub fn includesPng(self: OutputFormat) bool {
        return self != .html;
    }

    pub fn includesHtml(self: OutputFormat) bool {
        return self != .png;
    }

    /// Resolves the effective format: explicit parameter > CLI flag > environment > default.
    /// Unknown CLI or environment values are errors rather than silently ignored.
    pub fn resolve(parameter: ?OutputFormat, cli: ?[]const u8, env: ?[]const u8) error{UnknownOutputFormat}!OutputFormat {
        if (parameter) |p| return p;
        if (cli) |c| return parse(c) orelse error.UnknownOutputFormat;
        if (env) |e| {
            if (std.mem.trim(u8, e, " \t\r\n").len == 0) return default;
            return parse(e) orelse error.UnknownOutputFormat;
        }
        return default;
    }
};

/// Convenience: decode two PNGs and compare them.
pub fn comparePng(gpa: std.mem.Allocator, expected_png: []const u8, actual_png: []const u8, options: Options) !Result {
    var e = try png.decode(gpa, expected_png);
    defer e.deinit(gpa);
    var a = try png.decode(gpa, actual_png);
    defer a.deinit(gpa);
    return compare.compare(gpa, e, a, options);
}

/// Encodes the Expected | Actual | Diff composite as PNG.
pub fn renderDiffPng(gpa: std.mem.Allocator, result: Result, title: []const u8) ![]u8 {
    var composite = try render.composite(gpa, result, title, .{});
    defer composite.deinit(gpa);
    return png.encode(gpa, composite, .fast);
}

test {
    std.testing.refAllDecls(@This());
    _ = @import("tests.zig");
}

test "output format parsing and priority" {
    const t = std.testing;
    try t.expectEqual(OutputFormat.png, OutputFormat.parse("PNG").?);
    try t.expectEqual(OutputFormat.both, OutputFormat.parse(" both ").?);
    try t.expectEqual(@as(?OutputFormat, null), OutputFormat.parse("svg"));
    try t.expectEqual(OutputFormat.png, try OutputFormat.resolve(null, null, null));
    try t.expectEqual(OutputFormat.html, try OutputFormat.resolve(null, null, "html"));
    try t.expectEqual(OutputFormat.both, try OutputFormat.resolve(null, "both", "html"));
    try t.expectEqual(OutputFormat.png, try OutputFormat.resolve(.png, "both", "html"));
    try t.expectEqual(OutputFormat.png, try OutputFormat.resolve(null, null, ""));
    try t.expectError(error.UnknownOutputFormat, OutputFormat.resolve(null, "svg", null));
    try t.expectError(error.UnknownOutputFormat, OutputFormat.resolve(null, null, "jpeg"));
}
