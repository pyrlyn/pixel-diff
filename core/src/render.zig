//! Raster output: the Expected | Actual | Diff composite, the transparent overlay
//! used by the HTML viewer, and per-region crops.
const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("image.zig");
const font = @import("font.zig");
const color = @import("color.zig");
const cmp = @import("compare.zig");
const Image = img.Image;
const Rgba = img.Rgba;

/// Visual style of the diff composite. Every value is a named default.
pub const Style = struct {
    background: Rgba = rgb(0x1C1C1E),
    text: Rgba = rgb(0xF2F2F7),
    label: Rgba = rgb(0xAEAEB2),
    pass: Rgba = rgb(0x30D158),
    fail: Rgba = rgb(0xFF453A),
    diff: Rgba = rgb(0xFF2D55),
    antialias: Rgba = rgb(0xFFCC00),
    ignored: Rgba = rgb(0x0A84FF),
    contour: Rgba = rgb(0xFF2D55),
    contour_outline: Rgba = rgb(0xFFFFFF),
    checker_light: Rgba = rgb(0xFFFFFF),
    checker_dark: Rgba = rgb(0xE5E5EA),
    hatch_light: Rgba = rgb(0x3A3A3C),
    hatch_dark: Rgba = rgb(0x2C2C2E),
    diff_alpha: f32 = 0.85,
    antialias_alpha: f32 = 0.85,
    ignored_alpha: f32 = 0.35,
    /// Opacity of the contours mirrored onto the Expected and Actual panels.
    mirrored_contour_alpha: f32 = 0.55,
    /// Brightness of the grayscale actual image behind the diff overlay.
    dim_factor: f64 = 0.3,
    dim_floor: f64 = 24,
    margin: u32 = 16,
    panel_gap: u32 = 16,
    text_scale: u32 = 2,
    label_scale: u32 = 2,
    region_label_scale: u32 = 2,
    line_gap: u32 = 6,
    contour_width: u32 = 2,
    contour_outline_width: u32 = 1,
    contour_padding: u32 = 2,
    label_padding: u32 = 2,
    checker_size: u32 = 8,
    hatch_period: u32 = 6,
};

const hex_red_shift = 16;
const hex_green_shift = 8;
const byte_mask = 0xFF;

pub fn rgb(hex: u24) Rgba {
    return .{
        .r = @truncate(hex >> hex_red_shift),
        .g = @truncate(hex >> hex_green_shift),
        .b = @truncate(hex & byte_mask),
        .a = img.opaque_alpha,
    };
}

const panel_count = 3;
const header_lines = 2;
const full_alpha: f32 = 1.0;

fn lineHeight(scale: u32, style: Style) u32 {
    return font.glyph_height * scale + style.line_gap;
}

/// Draws `text` with its top-left corner at (x, y), clipped to the image.
pub fn drawText(dst: Image, x: i64, y: i64, text: []const u8, c: Rgba, scale: u32) void {
    var cx = x;
    for (text) |ch| {
        const rows = font.glyph(ch);
        for (0..font.glyph_height) |row| for (0..font.glyph_width) |col| {
            if (!font.isSet(rows, col, row)) continue;
            fillRect(dst, cx + @as(i64, @intCast(col * scale)), y + @as(i64, @intCast(row * scale)), scale, scale, c, full_alpha, null);
        };
        cx += font.advance * scale;
    }
}

const Clip = struct { x0: i64, y0: i64, x1: i64, y1: i64 };

fn fillRect(dst: Image, x: i64, y: i64, w: u32, h: u32, c: Rgba, alpha: f32, clip: ?Clip) void {
    var x0 = @max(x, 0);
    var y0 = @max(y, 0);
    var x1 = @min(x + w, @as(i64, dst.width));
    var y1 = @min(y + h, @as(i64, dst.height));
    if (clip) |k| {
        x0 = @max(x0, k.x0);
        y0 = @max(y0, k.y0);
        x1 = @min(x1, k.x1);
        y1 = @min(y1, k.y1);
    }
    if (x0 >= x1 or y0 >= y1) return;
    var yy = y0;
    while (yy < y1) : (yy += 1) {
        var xx = x0;
        while (xx < x1) : (xx += 1) {
            if (alpha >= full_alpha and c.a == img.opaque_alpha) {
                dst.set(@intCast(xx), @intCast(yy), c);
            } else {
                dst.blend(@intCast(xx), @intCast(yy), c, alpha);
            }
        }
    }
}

/// Rectangle outline of `width` pixels drawn inwards from the given outer bounds.
fn strokeRect(dst: Image, x: i64, y: i64, w: u32, h: u32, width: u32, c: Rgba, alpha: f32, clip: Clip) void {
    if (w == 0 or h == 0) return;
    const t = @min(width, @min(w, h));
    fillRect(dst, x, y, w, t, c, alpha, clip);
    fillRect(dst, x, y + h - t, w, t, c, alpha, clip);
    fillRect(dst, x, y + t, t, h - 2 * t, c, alpha, clip);
    fillRect(dst, x + w - t, y + t, t, h - 2 * t, c, alpha, clip);
}

fn checker(style: Style, x: usize, y: usize) Rgba {
    const cell = (x / style.checker_size + y / style.checker_size) % 2;
    return if (cell == 0) style.checker_light else style.checker_dark;
}

fn hatch(style: Style, x: usize, y: usize) Rgba {
    return if (((x + y) / style.hatch_period) % 2 == 0) style.hatch_light else style.hatch_dark;
}

/// Copies `src` into `dst` at (ox, oy), composited over a checkerboard; the rest of
/// the `cw` x `ch` canvas is hatched.
fn drawPanel(dst: Image, src: Image, ox: usize, oy: usize, cw: u32, ch: u32, style: Style) void {
    for (0..ch) |y| for (0..cw) |x| {
        if (x < src.width and y < src.height) {
            dst.set(ox + x, oy + y, checker(style, x, y));
            const c = src.get(x, y);
            dst.blend(ox + x, oy + y, .{ .r = c.r, .g = c.g, .b = c.b, .a = img.opaque_alpha }, @as(f32, @floatFromInt(c.a)) / @as(f32, @floatFromInt(img.max_channel)));
        } else {
            dst.set(ox + x, oy + y, hatch(style, x, y));
        }
    };
}

/// Color of one diff-panel pixel: dimmed grayscale actual plus the class overlay.
fn diffPixel(r: cmp.Result, x: usize, y: usize, style: Style) Rgba {
    const cls = r.class(x, y);
    if (cls == .missing) return hatch(style, x, y);
    const base = r.actual.get(x, y);
    const v: u8 = @intFromFloat(@round(@min(color.luma(base) * style.dim_factor + style.dim_floor, @as(f64, img.max_channel))));
    const gray: Rgba = .{ .r = v, .g = v, .b = v, .a = img.opaque_alpha };
    const overlay_color: ?struct { Rgba, f32 } = switch (cls) {
        .diff => .{ style.diff, style.diff_alpha },
        .antialias => .{ style.antialias, style.antialias_alpha },
        .ignored => .{ style.ignored, style.ignored_alpha },
        else => null,
    };
    const o = overlay_color orelse return gray;
    return mix(gray, o[0], o[1]);
}

/// Source-over of `c` with coverage `amount` onto opaque `dst`.
fn mix(dst: Rgba, c: Rgba, amount: f32) Rgba {
    const a = amount * (@as(f32, @floatFromInt(c.a)) / @as(f32, @floatFromInt(img.max_channel)));
    const d = [_]u8{ dst.r, dst.g, dst.b };
    const src = [_]u8{ c.r, c.g, c.b };
    var out: [3]u8 = undefined;
    for (0..out.len) |i| {
        const df: f32 = @floatFromInt(d[i]);
        const sf: f32 = @floatFromInt(src[i]);
        out[i] = @intFromFloat(@round(df + (sf - df) * a));
    }
    return .{ .r = out[0], .g = out[1], .b = out[2], .a = img.opaque_alpha };
}

fn drawDiffPanel(dst: Image, r: cmp.Result, ox: usize, oy: usize, style: Style) void {
    for (0..r.height) |y| for (0..r.width) |x| {
        dst.set(ox + x, oy + y, diffPixel(r, x, y, style));
    };
}

/// A contour around every region, padded away from the changed pixels so they stay visible: a
/// light outline band under a colored stroke, readable on dark and light content. The region
/// number sits above the box, or inside the top edge when the box touches the panel's top.
fn drawContours(dst: Image, r: cmp.Result, ox: usize, oy: usize, alpha: f32, style: Style) void {
    const clip: Clip = .{ .x0 = @intCast(ox), .y0 = @intCast(oy), .x1 = @intCast(ox + r.width), .y1 = @intCast(oy + r.height) };
    const pad: i64 = style.contour_padding + style.contour_outline_width;
    const band = style.contour_width + 2 * style.contour_outline_width;
    for (r.regions) |region| {
        const x: i64 = @as(i64, @intCast(ox)) + region.box.x - pad;
        const y: i64 = @as(i64, @intCast(oy)) + region.box.y - pad;
        const w: u32 = region.box.width + @as(u32, @intCast(2 * pad));
        const h: u32 = region.box.height + @as(u32, @intCast(2 * pad));
        strokeRect(dst, x, y, w, h, band, style.contour_outline, alpha, clip);
        const o: i64 = style.contour_outline_width;
        const ow: u32 = 2 * style.contour_outline_width;
        strokeRect(dst, x + o, y + o, w - ow, h - ow, style.contour_width, style.contour, alpha, clip);

        var buf: [16]u8 = undefined;
        const label = std.fmt.bufPrint(&buf, "{d}", .{region.id}) catch continue;
        const lw: u32 = @intCast(font.textWidth(label) * style.region_label_scale + 2 * style.label_padding);
        const lh: u32 = font.glyph_height * style.region_label_scale + 2 * style.label_padding;
        var lx = x;
        var ly = y - lh;
        if (ly < clip.y0) ly = y + @as(i64, band);
        if (lx < clip.x0) lx = clip.x0;
        fillRect(dst, lx, ly, lw, lh, style.contour, alpha, clip);
        drawTextClipped(dst, lx + style.label_padding, ly + style.label_padding, label, style.contour_outline, style.region_label_scale, clip);
    }
}

fn drawTextClipped(dst: Image, x: i64, y: i64, text: []const u8, c: Rgba, scale: u32, clip: Clip) void {
    var cx = x;
    for (text) |ch| {
        const rows = font.glyph(ch);
        for (0..font.glyph_height) |row| for (0..font.glyph_width) |col| {
            if (!font.isSet(rows, col, row)) continue;
            fillRect(dst, cx + @as(i64, @intCast(col * scale)), y + @as(i64, @intCast(row * scale)), scale, scale, c, full_alpha, clip);
        };
        cx += font.advance * scale;
    }
}

/// Builds the Expected | Actual | Diff composite with a metrics header.
pub fn composite(gpa: Allocator, r: cmp.Result, title: []const u8, style: Style) !Image {
    var line1_buf: [512]u8 = undefined;
    var line2_buf: [256]u8 = undefined;
    const status = if (r.passed) "PASS" else "FAIL";
    const safe_title = title[0..@min(title.len, line1_buf.len / 2)];
    const line1 = try std.fmt.bufPrint(&line1_buf, "{s}  {s}", .{ status, safe_title });
    const line2 = try std.fmt.bufPrint(&line2_buf, "DIFF PIXELS {d}  RATIO {d:.4}%  THRESHOLD {d:.2}  REGIONS {d}", .{
        r.diff_pixels, r.diff_ratio * percent, r.options.threshold, r.regions.len + r.omitted_regions,
    });
    var label_bufs: [panel_count][64]u8 = undefined;
    const labels = [panel_count][]const u8{
        try std.fmt.bufPrint(&label_bufs[0], "EXPECTED {d}X{d}", .{ r.expected.width, r.expected.height }),
        try std.fmt.bufPrint(&label_bufs[1], "ACTUAL {d}X{d}", .{ r.actual.width, r.actual.height }),
        try std.fmt.bufPrint(&label_bufs[2], "DIFF", .{}),
    };

    // Checked: a wrapped width would allocate a small image and the panels would be drawn past
    // its end (no safety checks in ReleaseFast). Image.init then enforces image.max_pixels.
    const math = std.math;
    const panels_w = math.add(u32, math.mul(u32, panel_count, r.width) catch return error.ImageTooLarge, (panel_count - 1) * style.panel_gap) catch return error.ImageTooLarge;
    const text_w: u32 = @intCast(@max(font.textWidth(line1), font.textWidth(line2)) * style.text_scale);
    const width = math.add(u32, 2 * style.margin, @max(panels_w, text_w)) catch return error.ImageTooLarge;
    const header_h = header_lines * lineHeight(style.text_scale, style) + lineHeight(style.label_scale, style);
    const height = math.add(u32, 2 * style.margin + header_h, r.height) catch return error.ImageTooLarge;

    var out = try Image.init(gpa, width, height);
    errdefer out.deinit(gpa);
    out.fill(style.background);
    const m: i64 = style.margin;
    drawText(out, m, m, line1, if (r.passed) style.pass else style.fail, style.text_scale);
    drawText(out, m, m + lineHeight(style.text_scale, style), line2, style.text, style.text_scale);

    const panel_y = style.margin + header_h;
    const label_y: i64 = panel_y - lineHeight(style.label_scale, style);
    for (0..panel_count) |p| {
        const px = style.margin + p * (r.width + style.panel_gap);
        drawText(out, @intCast(px), label_y, labels[p], style.label, style.label_scale);
    }
    const ex = style.margin;
    const ax = style.margin + r.width + style.panel_gap;
    const dx = style.margin + 2 * (r.width + style.panel_gap);
    drawPanel(out, r.expected, ex, panel_y, r.width, r.height, style);
    drawPanel(out, r.actual, ax, panel_y, r.width, r.height, style);
    drawDiffPanel(out, r, dx, panel_y, style);
    drawContours(out, r, ex, panel_y, style.mirrored_contour_alpha, style);
    drawContours(out, r, ax, panel_y, style.mirrored_contour_alpha, style);
    drawContours(out, r, dx, panel_y, full_alpha, style);
    return out;
}

const percent = 100.0;

/// The diff panel alone (dimmed grayscale actual plus overlay), without contours.
pub fn diffPanel(gpa: Allocator, r: cmp.Result, style: Style) !Image {
    const out = try Image.init(gpa, r.width, r.height);
    drawDiffPanel(out, r, 0, 0, style);
    return out;
}

/// Transparent canvas-sized image with only the overlay colors; used by the HTML viewer.
pub fn overlay(gpa: Allocator, r: cmp.Result, style: Style) !Image {
    const out = try Image.init(gpa, r.width, r.height);
    for (0..r.height) |y| for (0..r.width) |x| {
        const c: ?struct { Rgba, f32 } = switch (r.class(x, y)) {
            .diff => .{ style.diff, style.diff_alpha },
            .antialias => .{ style.antialias, style.antialias_alpha },
            .ignored => .{ style.ignored, style.ignored_alpha },
            else => null,
        };
        if (c) |v| out.set(x, y, .{ .r = v[0].r, .g = v[0].g, .b = v[0].b, .a = @intFromFloat(@round(v[1] * @as(f32, @floatFromInt(img.max_channel)))) });
    };
    return out;
}

pub const CropSource = enum(u8) { expected = 0, actual = 1, diff = 2 };

/// Margin (in pixels) of context kept around a region in crops.
pub const crop_margin: u32 = 8;

/// Crop of one region (with `crop_margin` of context) from the chosen source.
pub fn crop(gpa: Allocator, r: cmp.Result, region: cmp.Region, source: CropSource, style: Style) !Image {
    const x0 = region.box.x -| crop_margin;
    const y0 = region.box.y -| crop_margin;
    const x1 = @min(region.box.right() + crop_margin, r.width);
    const y1 = @min(region.box.bottom() + crop_margin, r.height);
    var out = try Image.init(gpa, x1 - x0, y1 - y0);
    errdefer out.deinit(gpa);
    for (y0..y1) |y| for (x0..x1) |x| {
        const c: Rgba = switch (source) {
            .expected => if (x < r.expected.width and y < r.expected.height) r.expected.get(x, y) else transparent,
            .actual => if (x < r.actual.width and y < r.actual.height) r.actual.get(x, y) else transparent,
            .diff => diffPixel(r, x, y, style),
        };
        out.set(x - x0, y - y0, c);
    };
    return out;
}

const transparent: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
