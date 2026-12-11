//! C ABI exports. See include/pixeldiff.h for the documented contract.
const std = @import("std");
const root = @import("root.zig");
const img = root.image;
const cmp = root.compare;
const Image = img.Image;

const gpa = std.heap.c_allocator;

pub const Status = enum(c_int) {
    ok = 0,
    invalid_argument = 1,
    decode = 2,
    out_of_memory = 3,
    invalid_options = 4,
    unsupported = 5,
    out_of_range = 6,
};

pub const Buffer = extern struct { data: ?[*]u8, len: usize };
pub const Rect = extern struct { x: i32, y: i32, width: i32, height: i32 };
pub const Color = extern struct { r: u8, g: u8, b: u8, a: u8 };

pub const Options = extern struct {
    threshold: f64,
    ignore_antialiasing: bool,
    max_diff_pixels: i64,
    max_diff_ratio: f64,
    merge_distance: u32,
    max_regions: u32,
    ignore_regions: ?[*]const Rect,
    ignore_region_count: usize,
};

pub const Summary = extern struct {
    passed: bool,
    reason: c_int,
    width: u32,
    height: u32,
    expected_width: u32,
    expected_height: u32,
    actual_width: u32,
    actual_height: u32,
    diff_pixels: u64,
    antialiased_pixels: u64,
    ignored_pixels: u64,
    diff_ratio: f64,
    region_count: usize,
    omitted_regions: u32,
};

pub const Region = extern struct {
    id: u32,
    x: u32,
    y: u32,
    width: u32,
    height: u32,
    pixel_count: u64,
    area_ratio: f64,
    kind: c_int,
    confidence: f64,
    color_expected: Color,
    color_actual: Color,
    delta_e: f64,
    dx: i32,
    dy: i32,
    scale_x: f64,
    scale_y: f64,
    from_width: u32,
    from_height: u32,
    to_width: u32,
    to_height: u32,
    counts_as_failure: bool,
};

const unset: i64 = -1;

fn status(s: Status) c_int {
    return @backingInt(s);
}

fn color(c: img.Rgba) Color {
    return .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a };
}

fn give(out: *Buffer, bytes: []u8) c_int {
    out.* = .{ .data = bytes.ptr, .len = bytes.len };
    return status(.ok);
}

fn errorStatus(err: anyerror) c_int {
    return status(switch (err) {
        // Writer.Allocating reports a failed allocation as WriteFailed.
        error.OutOfMemory, error.WriteFailed => .out_of_memory,
        error.InvalidOptions => .invalid_options,
        error.UnsupportedFormat => .unsupported,
        error.InvalidPixelBuffer, error.EmptyImage, error.ImageTooLarge => .invalid_argument,
        else => .decode,
    });
}

fn titleSlice(title: ?[*:0]const u8) []const u8 {
    return if (title) |t| std.mem.span(t) else "";
}

export fn pd_version() [*:0]const u8 {
    return root.version;
}

export fn pd_status_message(s: c_int) [*:0]const u8 {
    const value = std.enums.fromInt(Status, s) orelse return "unknown status";
    return switch (value) {
        .ok => "ok",
        .invalid_argument => "invalid argument",
        .decode => "could not decode PNG data",
        .out_of_memory => "out of memory",
        .invalid_options => "invalid options",
        .unsupported => "unsupported PNG format",
        .out_of_range => "index out of range",
    };
}

export fn pd_kind_name(kind: c_int) [*:0]const u8 {
    const value = std.enums.fromInt(cmp.Kind, kind) orelse return "unknown";
    return switch (value) {
        inline else => |k| comptime nameZ(k),
    };
}

fn nameZ(comptime k: cmp.Kind) [*:0]const u8 {
    const n = k.name();
    return (n ++ "")[0..n.len :0];
}

export fn pd_options_init(out: ?*Options) void {
    const o = out orelse return;
    const d: cmp.Options = .{};
    o.* = .{
        .threshold = d.threshold,
        .ignore_antialiasing = d.ignore_antialiasing,
        .max_diff_pixels = unset,
        .max_diff_ratio = unset,
        .merge_distance = d.merge_distance,
        .max_regions = d.max_regions,
        .ignore_regions = null,
        .ignore_region_count = 0,
    };
}

export fn pd_output_format_parse(text: ?[*:0]const u8, out: ?*c_int) c_int {
    const t = text orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const f = root.OutputFormat.parse(std.mem.span(t)) orelse return status(.invalid_argument);
    o.* = @backingInt(f);
    return status(.ok);
}

export fn pd_image_decode_png(data: ?[*]const u8, len: usize, out: ?*?*Image) c_int {
    const d = data orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const handle = gpa.create(Image) catch return status(.out_of_memory);
    handle.* = root.png.decode(gpa, d[0..len]) catch |e| {
        gpa.destroy(handle);
        return errorStatus(e);
    };
    o.* = handle;
    return status(.ok);
}

export fn pd_image_from_rgba(width: u32, height: u32, rgba: ?[*]const u8, len: usize, out: ?*?*Image) c_int {
    const d = rgba orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const handle = gpa.create(Image) catch return status(.out_of_memory);
    handle.* = Image.fromRgba(gpa, width, height, d[0..len]) catch |e| {
        gpa.destroy(handle);
        return errorStatus(e);
    };
    o.* = handle;
    return status(.ok);
}

export fn pd_image_width(image: ?*const Image) u32 {
    return if (image) |i| i.width else 0;
}

export fn pd_image_height(image: ?*const Image) u32 {
    return if (image) |i| i.height else 0;
}

export fn pd_image_pixels(image: ?*const Image) ?[*]const u8 {
    return if (image) |i| i.pixels.ptr else null;
}

pub const PngCompression = enum(c_int) { default = 0, fast = 1 };

export fn pd_image_encode_png(image: ?*const Image, compression: c_int, out: ?*Buffer) c_int {
    const i = image orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const level: root.png.Level = switch (std.enums.fromInt(PngCompression, compression) orelse return status(.invalid_argument)) {
        .default => .default,
        .fast => .fast,
    };
    const bytes = root.png.encode(gpa, i.*, level) catch |e| return errorStatus(e);
    return give(o, bytes);
}

export fn pd_image_free(image: ?*Image) void {
    const i = image orelse return;
    i.deinit(gpa);
    gpa.destroy(i);
}

export fn pd_compare(expected: ?*const Image, actual: ?*const Image, options: ?*const Options, out: ?*?*cmp.Result) c_int {
    return compareImpl(expected, actual, options, null, out);
}

export fn pd_compare_with_ssim(expected: ?*const Image, actual: ?*const Image, options: ?*const Options, minimum_ssim: f64, out: ?*?*cmp.Result) c_int {
    if (!(minimum_ssim >= 0 and minimum_ssim <= 1)) return status(.invalid_options);
    return compareImpl(expected, actual, options, minimum_ssim, out);
}

fn compareImpl(expected: ?*const Image, actual: ?*const Image, options: ?*const Options, minimum_ssim: ?f64, out: ?*?*cmp.Result) c_int {
    const e = expected orelse return status(.invalid_argument);
    const a = actual orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    var opts: cmp.Options = .{};
    var rects: []cmp.Rect = &.{};
    defer gpa.free(rects);
    if (options) |c| {
        opts = .{
            .threshold = c.threshold,
            .ignore_antialiasing = c.ignore_antialiasing,
            .max_diff_pixels = if (c.max_diff_pixels < 0) null else @intCast(c.max_diff_pixels),
            .max_diff_ratio = if (c.max_diff_ratio < 0) null else c.max_diff_ratio,
            .merge_distance = c.merge_distance,
            .max_regions = c.max_regions,
        };
        if (c.ignore_region_count > 0) {
            const src = c.ignore_regions orelse return status(.invalid_argument);
            rects = gpa.alloc(cmp.Rect, c.ignore_region_count) catch return status(.out_of_memory);
            for (src[0..c.ignore_region_count], rects) |s, *d| d.* = .{ .x = s.x, .y = s.y, .width = s.width, .height = s.height };
            opts.ignore_regions = rects;
        }
    }
    opts.minimum_ssim = minimum_ssim;
    const handle = gpa.create(cmp.Result) catch return status(.out_of_memory);
    handle.* = cmp.compare(gpa, e.*, a.*, opts) catch |err| {
        gpa.destroy(handle);
        return errorStatus(err);
    };
    o.* = handle;
    return status(.ok);
}

export fn pd_result_summary(result: ?*const cmp.Result, out: ?*Summary) void {
    const r = result orelse return;
    const o = out orelse return;
    o.* = .{
        .passed = r.passed,
        .reason = @backingInt(r.reason),
        .width = r.width,
        .height = r.height,
        .expected_width = r.expected.width,
        .expected_height = r.expected.height,
        .actual_width = r.actual.width,
        .actual_height = r.actual.height,
        .diff_pixels = r.diff_pixels,
        .antialiased_pixels = r.antialiased_pixels,
        .ignored_pixels = r.ignored_pixels,
        .diff_ratio = r.diff_ratio,
        .region_count = r.regions.len,
        .omitted_regions = r.omitted_regions,
    };
}

export fn pd_result_region(result: ?*const cmp.Result, index: usize, out: ?*Region) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    if (index >= r.regions.len) return status(.out_of_range);
    const g = r.regions[index];
    o.* = .{
        .id = g.id,
        .x = g.box.x,
        .y = g.box.y,
        .width = g.box.width,
        .height = g.box.height,
        .pixel_count = g.pixel_count,
        .area_ratio = g.area_ratio,
        .kind = @backingInt(g.kind),
        .confidence = g.confidence,
        .color_expected = color(g.color_expected),
        .color_actual = color(g.color_actual),
        .delta_e = g.delta_e,
        .dx = g.dx,
        .dy = g.dy,
        .scale_x = g.scale_x,
        .scale_y = g.scale_y,
        .from_width = g.from_size[0],
        .from_height = g.from_size[1],
        .to_width = g.to_size[0],
        .to_height = g.to_size[1],
        .counts_as_failure = g.counts_as_failure,
    };
    return status(.ok);
}

export fn pd_result_region_description(result: ?*const cmp.Result, index: usize, out: ?*Buffer) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    if (index >= r.regions.len) return status(.out_of_range);
    var w: std.Io.Writer.Allocating = .init(gpa);
    defer w.deinit();
    root.report.describe(&w.writer, r.regions[index]) catch return status(.out_of_memory);
    return give(o, w.toOwnedSlice() catch return status(.out_of_memory));
}

export fn pd_result_render_png(result: ?*const cmp.Result, title: ?[*:0]const u8, out: ?*Buffer) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const bytes = root.renderDiffPng(gpa, r.*, titleSlice(title)) catch |e| return errorStatus(e);
    return give(o, bytes);
}

export fn pd_result_render_html(result: ?*const cmp.Result, title: ?[*:0]const u8, out: ?*Buffer) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const bytes = root.html.renderHtml(gpa, r.*, titleSlice(title), .{}) catch |e| return errorStatus(e);
    return give(o, bytes);
}

export fn pd_result_json(result: ?*const cmp.Result, title: ?[*:0]const u8, out: ?*Buffer) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const bytes = root.report.resultJson(gpa, r.*, titleSlice(title)) catch |e| return errorStatus(e);
    return give(o, bytes);
}

export fn pd_result_crop_png(result: ?*const cmp.Result, index: usize, source: c_int, out: ?*Buffer) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    if (index >= r.regions.len) return status(.out_of_range);
    const s = std.enums.fromInt(root.render.CropSource, source) orelse return status(.invalid_argument);
    var c = root.render.crop(gpa, r.*, r.regions[index], s, .{}) catch |e| return errorStatus(e);
    defer c.deinit(gpa);
    const bytes = root.png.encode(gpa, c, .fast) catch |e| return errorStatus(e);
    return give(o, bytes);
}

pub const Similarity = extern struct { score: f64, samples: u64, available: bool };
export fn pd_result_ssim(result: ?*const cmp.Result, out: ?*Similarity) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    const value = r.ssim orelse cmp.structuralSimilarity(r.*);
    o.* = if (value) |v| .{ .score = v.score, .samples = v.samples, .available = true } else .{ .score = 0, .samples = 0, .available = false };
    return status(.ok);
}
export fn pd_image_rect_fits(image: ?*const Image, rect: Rect) bool {
    const i = image orelse return false;
    return cmp.rectFits(i.*, .{ .x = rect.x, .y = rect.y, .width = rect.width, .height = rect.height });
}
export fn pd_result_heatmap_png(result: ?*const cmp.Result, out: ?*Buffer) c_int {
    const r = result orelse return status(.invalid_argument);
    const o = out orelse return status(.invalid_argument);
    var image = cmp.heatmap(gpa, r.*) catch |e| return errorStatus(e);
    defer image.deinit(gpa);
    const bytes = root.png.encode(gpa, image, .fast) catch |e| return errorStatus(e);
    return give(o, bytes);
}

export fn pd_result_free(result: ?*cmp.Result) void {
    const r = result orelse return;
    r.deinit();
    gpa.destroy(r);
}

export fn pd_buffer_free(buffer: ?*Buffer) void {
    const b = buffer orelse return;
    if (b.data) |d| gpa.free(d[0..b.len]);
    b.* = .{ .data = null, .len = 0 };
}

test "pd_image_encode_png validates the compression argument" {
    const t = std.testing;
    const side = 4;
    var pixels: [side * side * root.image.channels]u8 = @splat(0);
    var handle: ?*Image = null;
    try t.expectEqual(@as(c_int, 0), pd_image_from_rgba(side, side, &pixels, pixels.len, &handle));
    defer pd_image_free(handle);
    var buf: Buffer = .{ .data = null, .len = 0 };
    const invalid_compression = 7;
    try t.expectEqual(status(.invalid_argument), pd_image_encode_png(handle, invalid_compression, &buf));
    for ([_]PngCompression{ .default, .fast }) |c| {
        try t.expectEqual(@as(c_int, 0), pd_image_encode_png(handle, @backingInt(c), &buf));
        pd_buffer_free(&buf);
    }
}

test "allocation failures inside writers are reported as out of memory" {
    const t = std.testing;
    try t.expectEqual(status(.out_of_memory), errorStatus(error.WriteFailed));
    try t.expectEqual(status(.out_of_memory), errorStatus(error.OutOfMemory));
    try t.expectEqual(status(.invalid_argument), errorStatus(error.ImageTooLarge));
}
