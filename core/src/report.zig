//! Machine-readable output of the core: region descriptions and the result JSON.
//! All output is deterministic: keys are written in sorted order, floats use a
//! fixed precision with trailing zeros trimmed, and nothing depends on time.
const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("image.zig");
const cmp = @import("compare.zig");
const Rgba = img.Rgba;
const Writer = std.Io.Writer;

pub const schema_version = 1;
pub const version = "0.2.0";

/// Decimal places kept for ratios and other floats in JSON.
const float_precision = 6;
const float_format = std.fmt.comptimePrint("{{d:.{d}}}", .{float_precision});
const hex_digits = "0123456789ABCDEF";
const nibble_bits = 4;
const nibble_mask = 0xF;

/// "#RRGGBB", or "#RRGGBBAA" when the color is not opaque. Returns the used slice of `buf`.
pub fn hex(c: Rgba, buf: *[9]u8) []const u8 {
    buf[0] = '#';
    const bytes = [_]u8{ c.r, c.g, c.b, c.a };
    const count: usize = if (c.a == img.opaque_alpha) 3 else 4;
    for (bytes[0..count], 0..) |b, i| {
        buf[1 + 2 * i] = hex_digits[b >> nibble_bits];
        buf[2 + 2 * i] = hex_digits[b & nibble_mask];
    }
    return buf[0 .. 1 + 2 * count];
}

/// One-line English description of a region, written to `w`.
pub fn describe(w: *Writer, r: cmp.Region) Writer.Error!void {
    var eb: [9]u8 = undefined;
    var ab: [9]u8 = undefined;
    const e = hex(r.color_expected, &eb);
    const a = hex(r.color_actual, &ab);
    const b = r.box;
    switch (r.kind) {
        .color_change => try w.print("Color changed from {s} to {s} (deltaE {d:.1}) in a {d}x{d} px region at ({d}, {d}).", .{ e, a, r.delta_e, b.width, b.height, b.x, b.y }),
        .content_added => try w.print("New content ({s}) appeared in a {d}x{d} px region at ({d}, {d}) where the baseline shows background ({s}).", .{ a, b.width, b.height, b.x, b.y, e }),
        .content_removed => try w.print("Content ({s}) is missing in a {d}x{d} px region at ({d}, {d}); the actual image shows background ({s}).", .{ e, b.width, b.height, b.x, b.y, a }),
        .shift => try w.print("Content moved by ({d}, {d}) px within a {d}x{d} px region at ({d}, {d}).", .{ r.dx, r.dy, b.width, b.height, b.x, b.y }),
        .resize => try w.print("Content resized from {d}x{d} to {d}x{d} px (scale {d:.2} x {d:.2}) near ({d}, {d}).", .{ r.from_size[0], r.from_size[1], r.to_size[0], r.to_size[1], r.scale_x, r.scale_y, b.x, b.y }),
        .shape_change => try w.print("Shape changed in a {d}x{d} px region at ({d}, {d}); dominant color {s} -> {s}.", .{ b.width, b.height, b.x, b.y, e, a }),
        .antialias_only => try w.print("Only antialiased edge pixels differ in a {d}x{d} px region at ({d}, {d}).", .{ b.width, b.height, b.x, b.y }),
        .size_mismatch => try w.print("Image size differs: expected {d}x{d}, actual {d}x{d}.", .{ r.from_size[0], r.from_size[1], r.to_size[0], r.to_size[1] }),
    }
}

/// Writes `value` with `float_precision` decimals and trailing zeros removed.
pub fn writeFloat(w: *Writer, value: f64) Writer.Error!void {
    var buf: [64]u8 = undefined;
    const v = if (std.math.isFinite(value)) value else 0;
    var s: []const u8 = std.fmt.bufPrint(&buf, float_format, .{v}) catch unreachable;
    if (std.mem.indexOfScalar(u8, s, '.') != null) {
        s = std.mem.trimEnd(u8, s, "0");
        s = std.mem.trimEnd(u8, s, ".");
    }
    if (std.mem.eql(u8, s, "-0")) s = "0";
    try w.writeAll(s);
}

/// JSON string with escaping; '<', '>' and '&' are escaped so the JSON can be embedded in HTML.
/// Text comes from callers (titles), so it may be any bytes: invalid UTF-8 becomes U+FFFD, one
/// replacement per bad byte, because JSON must be valid UTF-8 for strict parsers.
pub fn writeString(w: *Writer, s: []const u8) Writer.Error!void {
    try w.writeByte('"');
    var i: usize = 0;
    while (i < s.len) {
        const ch = s[i];
        if (ch >= 0x80) {
            const len = std.unicode.utf8ByteSequenceLength(ch) catch 0;
            const valid = len > 0 and i + len <= s.len and
                if (std.unicode.utf8Decode(s[i..][0..len])) |_| true else |_| false;
            if (valid) {
                try w.writeAll(s[i..][0..len]);
                i += len;
            } else {
                try w.writeAll("\\ufffd");
                i += 1;
            }
            continue;
        }
        switch (ch) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            '<', '>', '&' => try w.print("\\u{x:0>4}", .{ch}),
            else => if (ch < ' ') try w.print("\\u{x:0>4}", .{ch}) else try w.writeByte(ch),
        }
        i += 1;
    }
    try w.writeByte('"');
}

fn writeColor(w: *Writer, c: Rgba) Writer.Error!void {
    var buf: [9]u8 = undefined;
    try writeString(w, hex(c, &buf));
}

fn writeBox(w: *Writer, b: cmp.Box) Writer.Error!void {
    try w.print("{{\"height\":{d},\"width\":{d},\"x\":{d},\"y\":{d}}}", .{ b.height, b.width, b.x, b.y });
}

fn writeNormalizedBox(w: *Writer, b: cmp.Box, width: u32, height: u32) Writer.Error!void {
    const fw: f64 = @floatFromInt(width);
    const fh: f64 = @floatFromInt(height);
    try w.writeAll("{\"height\":");
    try writeFloat(w, @as(f64, @floatFromInt(b.height)) / fh);
    try w.writeAll(",\"width\":");
    try writeFloat(w, @as(f64, @floatFromInt(b.width)) / fw);
    try w.writeAll(",\"x\":");
    try writeFloat(w, @as(f64, @floatFromInt(b.x)) / fw);
    try w.writeAll(",\"y\":");
    try writeFloat(w, @as(f64, @floatFromInt(b.y)) / fh);
    try w.writeByte('}');
}

pub fn writeRegion(w: *Writer, r: cmp.Region, canvas_w: u32, canvas_h: u32) Writer.Error!void {
    try w.writeAll("{\"areaRatio\":");
    try writeFloat(w, r.area_ratio);
    try w.writeAll(",\"bbox\":");
    try writeBox(w, r.box);
    try w.writeAll(",\"bboxNormalized\":");
    try writeNormalizedBox(w, r.box, canvas_w, canvas_h);
    try w.writeAll(",\"colorActual\":");
    try writeColor(w, r.color_actual);
    try w.writeAll(",\"colorExpected\":");
    try writeColor(w, r.color_expected);
    try w.writeAll(",\"confidence\":");
    try writeFloat(w, r.confidence);
    try w.print(",\"countsAsFailure\":{},\"deltaE\":", .{r.counts_as_failure});
    try writeFloat(w, r.delta_e);
    try w.writeAll(",\"description\":");
    var buf: [512]u8 = undefined;
    var dw: Writer = .fixed(&buf);
    describe(&dw, r) catch {};
    try writeString(w, dw.buffered());
    try w.print(",\"dx\":{d},\"dy\":{d},\"id\":{d},\"kind\":", .{ r.dx, r.dy, r.id });
    try writeString(w, r.kind.name());
    try w.print(",\"pixelCount\":{d}", .{r.pixel_count});
    if (r.kind == .resize or r.kind == .size_mismatch) {
        try w.writeAll(",\"scaleX\":");
        try writeFloat(w, r.scale_x);
        try w.writeAll(",\"scaleY\":");
        try writeFloat(w, r.scale_y);
        try w.print(",\"sizeActual\":{{\"height\":{d},\"width\":{d}}},\"sizeExpected\":{{\"height\":{d},\"width\":{d}}}", .{ r.to_size[1], r.to_size[0], r.from_size[1], r.from_size[0] });
    }
    try w.writeByte('}');
}

/// The full comparison result as compact JSON.
pub fn writeResult(w: *Writer, r: cmp.Result, title: []const u8) Writer.Error!void {
    try w.print("{{\"actual\":{{\"height\":{d},\"width\":{d}}},\"antialiasedPixels\":{d},\"canvas\":{{\"height\":{d},\"width\":{d}}},\"diffPixels\":{d},\"diffRatio\":", .{
        r.actual.height, r.actual.width, r.antialiased_pixels, r.height, r.width, r.diff_pixels,
    });
    try writeFloat(w, r.diff_ratio);
    try w.print(",\"expected\":{{\"height\":{d},\"width\":{d}}},\"ignoredPixels\":{d},\"omittedRegions\":{d},\"options\":{{\"ignoreAntialiasing\":{},\"ignoreRegions\":[", .{
        r.expected.height, r.expected.width, r.ignored_pixels, r.omitted_regions, r.options.ignore_antialiasing,
    });
    for (r.options.ignore_regions, 0..) |rect, i| {
        if (i > 0) try w.writeByte(',');
        try w.print("{{\"height\":{d},\"width\":{d},\"x\":{d},\"y\":{d}}}", .{ rect.height, rect.width, rect.x, rect.y });
    }
    try w.writeAll("],\"maxDiffPixels\":");
    if (r.options.max_diff_pixels) |v| try w.print("{d}", .{v}) else try w.writeAll("null");
    try w.writeAll(",\"maxDiffRatio\":");
    if (r.options.max_diff_ratio) |v| try writeFloat(w, v) else try w.writeAll("null");
    try w.print(",\"maxRegions\":{d},\"mergeDistance\":{d}", .{ r.options.max_regions, r.options.merge_distance });
    if (r.options.minimum_ssim) |minimum| {
        try w.writeAll(",\"minimumSSIM\":");
        try writeFloat(w, minimum);
    }
    try w.writeAll(",\"threshold\":");
    try writeFloat(w, r.options.threshold);
    try w.print("}},\"passed\":{},\"reason\":", .{r.passed});
    try writeString(w, r.reason.name());
    try w.writeAll(",\"regions\":[");
    for (r.regions, 0..) |region, i| {
        if (i > 0) try w.writeByte(',');
        try writeRegion(w, region, r.width, r.height);
    }
    try w.print("],\"schemaVersion\":{d}", .{schema_version});
    if (r.options.minimum_ssim != null) {
        try w.writeAll(",\"ssim\":");
        if (r.ssim) |value| {
            try w.print("{{\"samples\":{d},\"score\":", .{value.samples});
            try writeFloat(w, value.score);
            try w.writeByte('}');
        } else try w.writeAll("null");
    }
    try w.writeAll(",\"title\":");
    try writeString(w, title);
    try w.writeAll(",\"version\":");
    try writeString(w, version);
    try w.writeByte('}');
}

/// Allocates the result JSON.
pub fn resultJson(gpa: Allocator, r: cmp.Result, title: []const u8) ![]u8 {
    var out: Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeResult(&out.writer, r, title);
    return out.toOwnedSlice();
}

const testing = std.testing;

test "floats are trimmed and strings escaped" {
    var buf: [128]u8 = undefined;
    var w: Writer = .fixed(&buf);
    try writeFloat(&w, 0.1);
    try w.writeByte(' ');
    try writeFloat(&w, 2);
    try w.writeByte(' ');
    try writeString(&w, "a\"</b>");
    try testing.expectEqualStrings("0.1 2 \"a\\\"\\u003c/b\\u003e\"", w.buffered());
}

test "hex colors" {
    var buf: [9]u8 = undefined;
    try testing.expectEqualStrings("#FF2D55", hex(.{ .r = 0xFF, .g = 0x2D, .b = 0x55, .a = 255 }, &buf));
    try testing.expectEqualStrings("#00000080", hex(.{ .r = 0, .g = 0, .b = 0, .a = 0x80 }, &buf));
}
