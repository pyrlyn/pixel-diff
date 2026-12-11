//! Behavioural tests of the comparison pipeline on synthetic images.
const std = @import("std");
const testing = std.testing;
const root = @import("root.zig");
const Image = root.Image;
const Rgba = root.Rgba;
const Kind = root.Kind;

const white: Rgba = .{ .r = 255, .g = 255, .b = 255, .a = 255 };
const blue: Rgba = .{ .r = 0x33, .g = 0x66, .b = 0xFF, .a = 255 };
const red: Rgba = .{ .r = 0xFF, .g = 0x2D, .b = 0x55, .a = 255 };
const green: Rgba = .{ .r = 0x30, .g = 0xD1, .b = 0x58, .a = 255 };

fn canvas(w: u32, h: u32) !Image {
    var i = try Image.init(testing.allocator, w, h);
    i.fill(white);
    return i;
}

fn rect(i: Image, x: usize, y: usize, w: usize, h: usize, c: Rgba) void {
    for (y..y + h) |yy| for (x..x + w) |xx| i.set(xx, yy, c);
}

fn run(e: Image, a: Image, options: root.Options) !root.Result {
    return root.compare.compare(testing.allocator, e, a, options);
}

test "translucent pixels are compared after compositing" {
    var e = try canvas(4, 4);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    a.set(1, 1, .{ .r = 255, .g = 0, .b = 0, .a = 128 });
    var legacy = try run(e, a, .{});
    defer legacy.deinit();
    try testing.expect(!legacy.passed);
    try testing.expect(legacy.diff_pixels >= 1);
    var gated = try run(e, a, .{ .minimum_ssim = 1 });
    defer gated.deinit();
    try testing.expect(gated.ssim.?.score < 1);
    try testing.expectEqual(@as(u64, 16), gated.ssim.?.samples);
}

test "identical images pass with no regions" {
    var e = try canvas(32, 32);
    defer e.deinit(testing.allocator);
    rect(e, 4, 4, 8, 8, blue);
    var r = try run(e, e, .{});
    defer r.deinit();
    try testing.expect(r.passed);
    try testing.expectEqual(root.Reason.none, r.reason);
    try testing.expectEqual(@as(u64, 0), r.diff_pixels);
    try testing.expectEqual(@as(usize, 0), r.regions.len);
}

test "one changed pixel gives one 1x1 region" {
    var e = try canvas(16, 16);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    a.set(5, 7, .{ .r = 0, .g = 0, .b = 0, .a = 255 });
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expect(!r.passed);
    try testing.expectEqual(root.Reason.pixels_differ, r.reason);
    try testing.expectEqual(@as(u64, 1), r.diff_pixels);
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    try testing.expectEqual(root.Box{ .x = 5, .y = 7, .width = 1, .height = 1 }, r.regions[0].box);
    try testing.expectEqual(@as(u32, 1), r.regions[0].id);
}

test "two distant blocks give two regions with exact boxes, largest first" {
    var e = try canvas(100, 60);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(a, 2, 3, 4, 5, blue);
    rect(a, 70, 40, 10, 6, blue);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 2), r.regions.len);
    try testing.expectEqual(root.Box{ .x = 70, .y = 40, .width = 10, .height = 6 }, r.regions[0].box);
    try testing.expectEqual(root.Box{ .x = 2, .y = 3, .width = 4, .height = 5 }, r.regions[1].box);
    try testing.expectEqual(Kind.content_added, r.regions[0].kind);
}

test "nearby clusters merge within the merge distance" {
    var e = try canvas(64, 16);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(a, 2, 2, 3, 3, blue);
    rect(a, 10, 2, 3, 3, blue);
    var merged = try run(e, a, .{});
    defer merged.deinit();
    try testing.expectEqual(@as(usize, 1), merged.regions.len);
    var split = try run(e, a, .{ .merge_distance = 0 });
    defer split.deinit();
    try testing.expectEqual(@as(usize, 2), split.regions.len);
}

test "size mismatch fails and reports a sizeMismatch region" {
    var e = try canvas(20, 10);
    defer e.deinit(testing.allocator);
    var a = try canvas(24, 10);
    defer a.deinit(testing.allocator);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expect(!r.passed);
    try testing.expectEqual(root.Reason.size_mismatch, r.reason);
    try testing.expectEqual(@as(u32, 24), r.width);
    try testing.expectEqual(Kind.size_mismatch, r.regions[0].kind);
    try testing.expectEqual(root.Box{ .x = 20, .y = 0, .width = 4, .height = 10 }, r.regions[0].box);
}

test "changes inside ignore regions pass" {
    var e = try canvas(32, 32);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(a, 10, 10, 4, 4, red);
    const ignore = [_]root.Rect{.{ .x = 8, .y = 8, .width = 8, .height = 8 }};
    var r = try run(e, a, .{ .ignore_regions = &ignore });
    defer r.deinit();
    try testing.expect(r.passed);
    try testing.expectEqual(@as(u64, 64), r.ignored_pixels);
}

test "ignore regions with negative sizes are empty" {
    var e = try canvas(32, 32);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(a, 10, 10, 4, 4, red);
    const ignore = [_]root.Rect{
        .{ .x = 20, .y = 8, .width = -8, .height = 8 },
        .{ .x = 8, .y = 20, .width = 8, .height = -8 },
    };
    var r = try run(e, a, .{ .ignore_regions = &ignore });
    defer r.deinit();
    try testing.expect(!r.passed);
    try testing.expectEqual(@as(u64, 0), r.ignored_pixels);
    try testing.expectEqual(@as(u64, 16), r.diff_pixels);
}

test "differences below the threshold pass" {
    var e = try canvas(8, 8);
    defer e.deinit(testing.allocator);
    var a = try canvas(8, 8);
    defer a.deinit(testing.allocator);
    a.fill(.{ .r = 250, .g = 250, .b = 250, .a = 255 });
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expect(r.passed);
    var strict = try run(e, a, .{ .threshold = 0 });
    defer strict.deinit();
    try testing.expect(!strict.passed);
}

test "maxDiffPixels and maxDiffRatio boundaries" {
    var e = try canvas(10, 10);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(a, 0, 0, 5, 1, red);
    var at = try run(e, a, .{ .max_diff_pixels = 5 });
    defer at.deinit();
    try testing.expect(at.passed);
    var below = try run(e, a, .{ .max_diff_pixels = 4 });
    defer below.deinit();
    try testing.expect(!below.passed);
    var ratio_ok = try run(e, a, .{ .max_diff_ratio = 0.05 });
    defer ratio_ok.deinit();
    try testing.expect(ratio_ok.passed);
    var ratio_bad = try run(e, a, .{ .max_diff_ratio = 0.04 });
    defer ratio_bad.deinit();
    try testing.expect(!ratio_bad.passed);
    try testing.expectError(error.InvalidOptions, run(e, a, .{ .threshold = 2 }));
}

/// A white canvas with a dark vertical edge whose boundary column is a gray blend.
fn edge(x_edge: usize, gray: u8) !Image {
    const i = try canvas(16, 16);
    rect(i, x_edge + 1, 0, 16 - x_edge - 1, 16, .{ .r = 0, .g = 0, .b = 0, .a = 255 });
    rect(i, x_edge, 0, 1, 16, .{ .r = gray, .g = gray, .b = gray, .a = 255 });
    return i;
}

test "antialiased edge changes are ignored by default" {
    var e = try edge(8, 128);
    defer e.deinit(testing.allocator);
    var a = try edge(8, 64);
    defer a.deinit(testing.allocator);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expect(r.passed);
    try testing.expect(r.antialiased_pixels > 0);
    try testing.expectEqual(Kind.antialias_only, r.regions[0].kind);
    try testing.expect(!r.regions[0].counts_as_failure);
    var strict = try run(e, a, .{ .ignore_antialiasing = false });
    defer strict.deinit();
    try testing.expect(!strict.passed);
}

test "recolored rectangle is a colorChange with hex colors and deltaE" {
    var e = try canvas(64, 48);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(e, 10, 10, 20, 12, blue);
    rect(a, 10, 10, 20, 12, red);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    const g = r.regions[0];
    try testing.expectEqual(Kind.color_change, g.kind);
    try testing.expectEqual(root.Box{ .x = 10, .y = 10, .width = 20, .height = 12 }, g.box);
    try testing.expect(g.color_expected.eql(blue));
    try testing.expect(g.color_actual.eql(red));
    try testing.expect(g.delta_e > 10);
}

test "block moved by (4, 2) is a shift" {
    var e = try canvas(80, 60);
    defer e.deinit(testing.allocator);
    var a = try canvas(80, 60);
    defer a.deinit(testing.allocator);
    rect(e, 20, 20, 16, 10, green);
    rect(a, 24, 22, 16, 10, green);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    try testing.expectEqual(Kind.shift, r.regions[0].kind);
    try testing.expectEqual(@as(i32, 4), r.regions[0].dx);
    try testing.expectEqual(@as(i32, 2), r.regions[0].dy);
}

test "added and removed blocks" {
    var e = try canvas(64, 64);
    defer e.deinit(testing.allocator);
    var a = try canvas(64, 64);
    defer a.deinit(testing.allocator);
    rect(e, 4, 4, 10, 10, blue);
    rect(a, 40, 40, 10, 10, blue);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 2), r.regions.len);
    try testing.expectEqual(Kind.content_removed, r.regions[0].kind);
    try testing.expectEqual(Kind.content_added, r.regions[1].kind);
}

test "growing block is a resize with scale" {
    var e = try canvas(64, 64);
    defer e.deinit(testing.allocator);
    var a = try canvas(64, 64);
    defer a.deinit(testing.allocator);
    rect(e, 10, 10, 20, 20, blue);
    rect(a, 10, 10, 30, 30, blue);
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    const g = r.regions[0];
    try testing.expectEqual(Kind.resize, g.kind);
    try testing.expectEqual([2]u32{ 20, 20 }, g.from_size);
    try testing.expectEqual([2]u32{ 30, 30 }, g.to_size);
    try testing.expectApproxEqAbs(@as(f64, 1.5), g.scale_x, 1e-9);
}

test "changed outline is a shapeChange" {
    var e = try canvas(64, 64);
    defer e.deinit(testing.allocator);
    var a = try canvas(64, 64);
    defer a.deinit(testing.allocator);
    // A horizontal bar becomes a vertical bar of the same color in the same place.
    rect(e, 10, 26, 40, 8, blue);
    rect(a, 26, 10, 8, 40, blue);
    var r = try run(e, a, .{ .merge_distance = 32 });
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    try testing.expectEqual(Kind.shape_change, r.regions[0].kind);
}

test "outputs are deterministic" {
    const gpa = testing.allocator;
    var e = try canvas(40, 30);
    defer e.deinit(gpa);
    var a = try e.clone(gpa);
    defer a.deinit(gpa);
    rect(a, 5, 5, 6, 6, red);
    var r1 = try run(e, a, .{});
    defer r1.deinit();
    var r2 = try run(e, a, .{});
    defer r2.deinit();
    const p1 = try root.renderDiffPng(gpa, r1, "determinism");
    defer gpa.free(p1);
    const p2 = try root.renderDiffPng(gpa, r2, "determinism");
    defer gpa.free(p2);
    try testing.expectEqualSlices(u8, p1, p2);
    const h1 = try root.html.renderHtml(gpa, r1, "determinism", .{});
    defer gpa.free(h1);
    const h2 = try root.html.renderHtml(gpa, r2, "determinism", .{});
    defer gpa.free(h2);
    try testing.expectEqualSlices(u8, h1, h2);
    const j1 = try root.report.resultJson(gpa, r1, "determinism");
    defer gpa.free(j1);
    const j2 = try root.report.resultJson(gpa, r2, "determinism");
    defer gpa.free(j2);
    try testing.expectEqualStrings(j1, j2);
}

test "html is self-contained" {
    const gpa = testing.allocator;
    var e = try canvas(12, 12);
    defer e.deinit(gpa);
    var a = try e.clone(gpa);
    defer a.deinit(gpa);
    rect(a, 2, 2, 2, 2, red);
    var r = try run(e, a, .{});
    defer r.deinit();
    const page = try root.html.renderHtml(gpa, r, "</script><b>", .{});
    defer gpa.free(page);
    try testing.expect(std.mem.indexOf(u8, page, "http://") == null);
    try testing.expect(std.mem.indexOf(u8, page, "https://") == null);
    try testing.expect(std.mem.indexOf(u8, page, "//cdn") == null);
    try testing.expect(std.mem.indexOf(u8, page, "data:image/png;base64,") != null);
    try testing.expect(std.mem.indexOf(u8, page, "</script><b>") == null);
    try testing.expect(std.mem.indexOf(u8, page, "data-mode=\"slider\"") != null);
    try testing.expect(std.mem.indexOf(u8, page, "data-mode=\"onion\"") != null);
}

test "diff composite has the expected geometry and decodes" {
    const gpa = testing.allocator;
    var e = try canvas(30, 20);
    defer e.deinit(gpa);
    var a = try e.clone(gpa);
    defer a.deinit(gpa);
    rect(a, 3, 3, 4, 4, red);
    var r = try run(e, a, .{});
    defer r.deinit();
    const bytes = try root.renderDiffPng(gpa, r, "geometry");
    defer gpa.free(bytes);
    var decoded = try root.png.decode(gpa, bytes);
    defer decoded.deinit(gpa);
    const style: root.Style = .{};
    try testing.expect(decoded.width >= 3 * r.width + 2 * style.panel_gap + 2 * style.margin);
    try testing.expect(decoded.height > r.height + 2 * style.margin);
}

test "images and canvases above image.max_pixels are refused" {
    const gpa = testing.allocator;
    const side = 16384;
    var pixel: [root.image.channels]u8 = @splat(0);
    try testing.expectError(error.ImageTooLarge, Image.fromRgba(gpa, side + 1, side, &pixel));
    try testing.expectError(error.ImageTooLarge, Image.init(gpa, std.math.maxInt(u32), 2));
    // Each image is small, but together they span a 16384x16385 canvas.
    var wide = try canvas(side, 1);
    defer wide.deinit(gpa);
    var tall = try canvas(1, side + 1);
    defer tall.deinit(gpa);
    try testing.expectError(error.ImageTooLarge, run(wide, tall, .{}));
}

test "a recolored thin diagonal line is not a shift" {
    var e = try canvas(220, 220);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    for (10..210) |i| {
        e.set(i, i, .{ .r = 0, .g = 0, .b = 0, .a = 255 });
        a.set(i, i, red);
    }
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    try testing.expect(r.regions[0].kind != Kind.shift);
}

test "dense noise merges into the same regions in linear-ish time" {
    // Thousands of one-pixel clusters within the merge distance of each other: the old in-place
    // removal made this quadratic. The result must be one region covering the noise.
    const gpa = testing.allocator;
    var e = try canvas(400, 300);
    defer e.deinit(gpa);
    var a = try e.clone(gpa);
    defer a.deinit(gpa);
    var y: usize = 0;
    while (y < 300) : (y += 3) {
        var x: usize = (y / 3) % 3;
        while (x < 400) : (x += 3) a.set(x, y, red);
    }
    var r = try run(e, a, .{});
    defer r.deinit();
    try testing.expectEqual(@as(usize, 1), r.regions.len);
    try testing.expectEqual(root.Box{ .x = 0, .y = 0, .width = 400, .height = 298 }, r.regions[0].box);
    var split = try run(e, a, .{ .merge_distance = 1 });
    defer split.deinit();
    try testing.expectEqual(@as(usize, 64), split.regions.len);
    try testing.expect(split.omitted_regions > 10000);
}

test "titles with invalid UTF-8 still give valid JSON" {
    const gpa = testing.allocator;
    var e = try canvas(8, 8);
    defer e.deinit(gpa);
    var r = try run(e, e, .{});
    defer r.deinit();
    const json = try root.report.resultJson(gpa, r, "bad\xff\xfe title \xe2\x82 \xf0\x9f\x98\x80 \xed\xa0\x80");
    defer gpa.free(json);
    try testing.expect(std.unicode.utf8ValidateSlice(json));
    const parsed = try std.json.parseFromSlice(std.json.Value, gpa, json, .{});
    defer parsed.deinit();
    const title = parsed.value.object.get("title").?.string;
    try testing.expectEqualStrings("bad\u{fffd}\u{fffd} title \u{fffd}\u{fffd} \u{1f600} \u{fffd}\u{fffd}\u{fffd}", title);
}

test "SSIM is opt-in and independently gates pixel-tolerated changes" {
    var e = try canvas(8, 8);
    defer e.deinit(testing.allocator);
    var a = try Image.init(testing.allocator, 8, 8);
    defer a.deinit(testing.allocator);
    a.fill(.{ .r = 0, .g = 0, .b = 0, .a = 255 });
    var legacy = try run(e, a, .{ .threshold = 1 });
    defer legacy.deinit();
    try testing.expect(legacy.passed);
    var r = try run(e, a, .{ .threshold = 1, .minimum_ssim = 0.99 });
    defer r.deinit();
    try testing.expect(!r.passed);
    try testing.expectEqual(root.Reason.structural_similarity, r.reason);
    try testing.expectEqual(@as(u64, 64), r.ssim.?.samples);
    try testing.expectApproxEqAbs(@as(f64, 0.0001 / 1.0001), r.ssim.?.score, 1e-9);
    var same = try run(e, e, .{ .minimum_ssim = 1 });
    defer same.deinit();
    try testing.expect(same.passed);
    try testing.expectEqual(@as(f64, 1), same.ssim.?.score);
    try testing.expectError(error.InvalidOptions, run(e, a, .{ .minimum_ssim = 1.01 }));
}
test "SSIM excludes masks and covers partial blocks; all masked is unavailable" {
    var e = try canvas(9, 7);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    rect(a, 0, 0, 2, 3, red);
    const ignore = [_]root.Rect{.{ .x = 0, .y = 0, .width = 2, .height = 3 }};
    var r = try run(e, a, .{ .minimum_ssim = 1, .ignore_regions = &ignore });
    defer r.deinit();
    try testing.expect(r.passed);
    try testing.expectEqual(@as(u64, 57), r.ssim.?.samples);
    try testing.expectEqual(@as(f64, 1), r.ssim.?.score);
    const all = [_]root.Rect{.{ .x = 0, .y = 0, .width = 9, .height = 7 }};
    var masked = try run(e, a, .{ .minimum_ssim = 0, .ignore_regions = &all });
    defer masked.deinit();
    try testing.expect(!masked.passed);
    try testing.expect(masked.ssim == null);
}
test "geometry and heatmap preserve masks and size mismatch" {
    var e = try canvas(2, 1);
    defer e.deinit(testing.allocator);
    var a = try canvas(3, 1);
    defer a.deinit(testing.allocator);
    a.set(0, 0, red);
    a.set(1, 0, blue);
    const ignore = [_]root.Rect{.{ .x = 0, .y = 0, .width = 1, .height = 1 }};
    var r = try run(e, a, .{ .threshold = 1, .minimum_ssim = 0, .ignore_regions = &ignore });
    defer r.deinit();
    try testing.expectEqual(root.Reason.size_mismatch, r.reason);
    try testing.expect(r.ssim == null);
    try testing.expect(root.compare.rectFits(e, .{ .x = 1, .y = 0, .width = 1, .height = 1 }));
    try testing.expect(!root.compare.rectFits(e, .{ .x = 1, .y = 0, .width = 2, .height = 1 }));
    try testing.expect(!root.compare.rectFits(e, .{ .x = -1, .y = 0, .width = 1, .height = 1 }));
    try testing.expect(!root.compare.rectFits(e, .{ .x = 0, .y = 0, .width = 0, .height = 1 }));
    var map = try root.compare.heatmap(testing.allocator, r);
    defer map.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 3), map.width);
    try testing.expectEqual(@as(u8, 0), map.get(0, 0).a);
    try testing.expect(map.get(1, 0).r > 0);
    try testing.expectEqual(root.Rgba{ .r = 255, .g = 0, .b = 255, .a = 255 }, map.get(2, 0));
}
test "SSIM anti-correlated pattern preserves negative similarity" {
    var e = try canvas(2, 1);
    defer e.deinit(testing.allocator);
    var a = try e.clone(testing.allocator);
    defer a.deinit(testing.allocator);
    const black: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    e.set(0, 0, black);
    a.set(1, 0, black);
    var r = try run(e, a, .{ .threshold = 1, .minimum_ssim = 0 });
    defer r.deinit();
    try testing.expect(r.ssim.?.score < -0.99);
    try testing.expect(!r.passed);
}
