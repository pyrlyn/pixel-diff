//! Pixel comparison, clustering and region classification.
const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("image.zig");
const color = @import("color.zig");
const Image = img.Image;
const Rgba = img.Rgba;

pub const default_threshold: f64 = 0.1;
pub const default_merge_distance: u32 = 8;
pub const default_max_regions: u32 = 64;

/// Rectangle in pixels; may extend past the image (it is clipped).
pub const Rect = struct {
    x: i64,
    y: i64,
    width: i64,
    height: i64,
};

/// Axis-aligned pixel box with exclusive end coordinates.
pub const Box = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    pub fn right(self: Box) u32 {
        return self.x + self.width;
    }

    pub fn bottom(self: Box) u32 {
        return self.y + self.height;
    }

    pub fn area(self: Box) u64 {
        return @as(u64, self.width) * self.height;
    }
};

pub const Kind = enum(u8) {
    color_change = 0,
    content_added = 1,
    content_removed = 2,
    shift = 3,
    resize = 4,
    shape_change = 5,
    antialias_only = 6,
    size_mismatch = 7,

    /// The stable camelCase name used in reports.
    pub fn name(self: Kind) []const u8 {
        return switch (self) {
            .color_change => "colorChange",
            .content_added => "contentAdded",
            .content_removed => "contentRemoved",
            .shift => "shift",
            .resize => "resize",
            .shape_change => "shapeChange",
            .antialias_only => "antialiasOnly",
            .size_mismatch => "sizeMismatch",
        };
    }
};

pub const Reason = enum(u8) {
    none = 0,
    pixels_differ = 1,
    size_mismatch = 2,
    structural_similarity = 3,

    pub fn name(self: Reason) []const u8 {
        return switch (self) {
            .none => "none",
            .pixels_differ => "pixelsDiffer",
            .size_mismatch => "sizeMismatch",
            .structural_similarity => "structuralSimilarity",
        };
    }
};

/// Per-pixel classification of the comparison canvas.
pub const PixelClass = enum(u8) {
    same = 0,
    diff = 1,
    antialias = 2,
    ignored = 3,
    /// Outside one of the images (size mismatch).
    missing = 4,
};

pub const Options = struct {
    /// Per-pixel YIQ threshold in [0, 1]; smaller is stricter.
    threshold: f64 = default_threshold,
    /// When true, antialiased pixels are reported but never fail the comparison.
    ignore_antialiasing: bool = true,
    /// Fail when more pixels than this differ. When neither limit is set, the limit is 0.
    max_diff_pixels: ?u64 = null,
    /// Fail when the differing share of the canvas exceeds this ratio in [0, 1].
    max_diff_ratio: ?f64 = null,
    /// Clusters whose boxes are at most this many pixels apart are merged.
    merge_distance: u32 = default_merge_distance,
    /// Pixels inside these rectangles are never compared.
    ignore_regions: []const Rect = &.{},
    /// Only the largest regions are reported; the rest are counted in `omitted_regions`.
    max_regions: u32 = default_max_regions,
    /// Optional additional SSIM gate. Does not replace pixel or size checks.
    minimum_ssim: ?f64 = null,
};

pub const Region = struct {
    /// 1-based, matching the numbers drawn on the diff image.
    id: u32,
    box: Box,
    pixel_count: u64,
    /// Share of the canvas area covered by `pixel_count`.
    area_ratio: f64,
    kind: Kind,
    confidence: f64,
    color_expected: Rgba,
    color_actual: Rgba,
    delta_e: f64,
    /// Offset for `shift`, zero otherwise.
    dx: i32 = 0,
    dy: i32 = 0,
    /// Scale for `resize`, one otherwise.
    scale_x: f64 = 1,
    scale_y: f64 = 1,
    /// Size of the content before and after for `resize`.
    from_size: [2]u32 = .{ 0, 0 },
    to_size: [2]u32 = .{ 0, 0 },
    /// False for antialiasing-only regions when antialiasing is ignored.
    counts_as_failure: bool,
};

pub const Result = struct {
    gpa: Allocator,
    expected: Image,
    actual: Image,
    /// Canvas size: the maximum of both inputs.
    width: u32,
    height: u32,
    classes: []PixelClass,
    options: Options,
    passed: bool,
    reason: Reason,
    /// Pixels that count towards failure.
    diff_pixels: u64,
    antialiased_pixels: u64,
    ignored_pixels: u64,
    diff_ratio: f64,
    regions: []Region,
    omitted_regions: u32,
    /// Present after an opt-in SSIM gate; null if it cannot be evaluated.
    ssim: ?Similarity = null,

    pub fn deinit(self: *Result) void {
        self.expected.deinit(self.gpa);
        self.actual.deinit(self.gpa);
        self.gpa.free(self.classes);
        self.gpa.free(self.regions);
        self.gpa.free(self.options.ignore_regions);
        self.* = undefined;
    }

    pub fn class(self: Result, x: usize, y: usize) PixelClass {
        return self.classes[y * self.width + x];
    }
};

pub const CompareError = error{ InvalidOptions, OutOfMemory, ImageTooLarge };

/// Compares `actual` against `expected`. Both images are copied into the result.
pub fn compare(gpa: Allocator, expected: Image, actual: Image, options: Options) CompareError!Result {
    if (!(options.threshold >= 0 and options.threshold <= 1)) return error.InvalidOptions;
    if (options.max_diff_ratio) |r| if (!(r >= 0 and r <= 1)) return error.InvalidOptions;
    if (options.minimum_ssim) |r| if (!(r >= 0 and r <= 1)) return error.InvalidOptions;

    const width = @max(expected.width, actual.width);
    const height = @max(expected.height, actual.height);
    const overlap_w = @min(expected.width, actual.width);
    const overlap_h = @min(expected.height, actual.height);
    const size_mismatch = expected.width != actual.width or expected.height != actual.height;
    // Two valid images can still span a huge canvas (16384x1 against 1x16384); the per-pixel
    // class map and the 3-panel composite scale with it.
    if (@as(u64, width) * height > img.max_pixels) return error.ImageTooLarge;

    var e = try expected.clone(gpa);
    errdefer e.deinit(gpa);
    var a = try actual.clone(gpa);
    errdefer a.deinit(gpa);
    const ignore = try gpa.dupe(Rect, options.ignore_regions);
    errdefer gpa.free(ignore);
    var opts = options;
    opts.ignore_regions = ignore;

    const classes = try gpa.alloc(PixelClass, @as(usize, width) * height);
    errdefer gpa.free(classes);
    for (0..height) |y| for (0..width) |x| {
        classes[y * width + x] = if (x < overlap_w and y < overlap_h) .same else .missing;
    };
    var ignored: u64 = 0;
    for (ignore) |r| {
        const x0: usize = @intCast(std.math.clamp(r.x, 0, overlap_w));
        const y0: usize = @intCast(std.math.clamp(r.y, 0, overlap_h));
        // A negative width or height makes the rectangle empty.
        const x1: usize = @max(x0, @as(usize, @intCast(std.math.clamp(r.x +| r.width, 0, overlap_w))));
        const y1: usize = @max(y0, @as(usize, @intCast(std.math.clamp(r.y +| r.height, 0, overlap_h))));
        for (y0..y1) |y| for (x0..x1) |x| {
            if (classes[y * width + x] != .ignored) {
                classes[y * width + x] = .ignored;
                ignored += 1;
            }
        };
    }

    const max_delta = color.maxDeltaFor(opts.threshold);
    var diff: u64 = 0;
    var aa: u64 = 0;
    for (0..overlap_h) |y| for (0..overlap_w) |x| {
        const i = y * width + x;
        if (classes[i] == .ignored) continue;
        const ce = e.get(x, y);
        const ca = a.get(x, y);
        if (ce.eql(ca)) continue;
        const d = color.delta(ce, ca, i, false);
        if (@abs(d) <= max_delta) continue;
        if (antialiased(e, a, x, y, overlap_w, overlap_h) or antialiased(a, e, x, y, overlap_w, overlap_h)) {
            classes[i] = .antialias;
            aa += 1;
        } else {
            classes[i] = .diff;
            diff += 1;
        }
    };

    const canvas_area = @as(u64, width) * height;
    const missing = canvas_area - @as(u64, overlap_w) * overlap_h;
    const counted = diff + missing + (if (opts.ignore_antialiasing) 0 else aa);
    const ratio = @as(f64, @floatFromInt(counted)) / @as(f64, @floatFromInt(canvas_area));
    var failed = size_mismatch;
    if (opts.max_diff_pixels == null and opts.max_diff_ratio == null) {
        failed = failed or counted > 0;
    } else {
        if (opts.max_diff_pixels) |limit| failed = failed or counted > limit;
        if (opts.max_diff_ratio) |limit| failed = failed or ratio > limit;
    }

    var ctx: Context = .{ .gpa = gpa, .e = e, .a = a, .classes = classes, .width = width, .overlap_w = overlap_w, .overlap_h = overlap_h, .max_delta = max_delta, .canvas_area = canvas_area };
    var clusters = try ctx.cluster(opts);
    defer clusters.deinit(gpa);

    var regions: std.ArrayList(Region) = .empty;
    errdefer regions.deinit(gpa);
    for (clusters.items) |c| {
        const counts = c.diff > 0 or !opts.ignore_antialiasing;
        try regions.append(gpa, try ctx.classify(c, counts));
    }
    if (size_mismatch) {
        const box: Box = if (width > overlap_w and height > overlap_h)
            .{ .x = 0, .y = 0, .width = width, .height = height }
        else if (width > overlap_w)
            .{ .x = overlap_w, .y = 0, .width = width - overlap_w, .height = height }
        else
            .{ .x = 0, .y = overlap_h, .width = width, .height = height - overlap_h };
        try regions.append(gpa, .{
            .id = 0,
            .box = box,
            .pixel_count = missing,
            .area_ratio = @as(f64, @floatFromInt(missing)) / @as(f64, @floatFromInt(canvas_area)),
            .kind = .size_mismatch,
            .confidence = confidence_certain,
            .color_expected = transparent,
            .color_actual = transparent,
            .delta_e = 0,
            .scale_x = @as(f64, @floatFromInt(actual.width)) / @as(f64, @floatFromInt(expected.width)),
            .scale_y = @as(f64, @floatFromInt(actual.height)) / @as(f64, @floatFromInt(expected.height)),
            .from_size = .{ expected.width, expected.height },
            .to_size = .{ actual.width, actual.height },
            .counts_as_failure = true,
        });
    }
    std.mem.sort(Region, regions.items, {}, regionLessThan);
    var omitted: u32 = 0;
    if (regions.items.len > opts.max_regions) {
        omitted = @intCast(regions.items.len - opts.max_regions);
        regions.shrinkRetainingCapacity(opts.max_regions);
    }
    for (regions.items, 1..) |*r, id| r.id = @intCast(id);

    var result: Result = .{
        .gpa = gpa,
        .expected = e,
        .actual = a,
        .width = width,
        .height = height,
        .classes = classes,
        .options = opts,
        .passed = !failed,
        .reason = if (size_mismatch) .size_mismatch else if (failed) .pixels_differ else .none,
        .diff_pixels = counted,
        .antialiased_pixels = aa,
        .ignored_pixels = ignored,
        .diff_ratio = ratio,
        .regions = try regions.toOwnedSlice(gpa),
        .omitted_regions = omitted,
    };
    if (opts.minimum_ssim) |minimum| {
        result.ssim = structuralSimilarity(result);
        if (result.passed and (result.ssim == null or result.ssim.?.score < minimum)) {
            result.passed = false;
            result.reason = .structural_similarity;
        }
    }
    return result;
}

/// Block SSIM on equal-size images, ignoring exactly the mask used by comparison.
/// White-composited sRGB luma, 8x8 non-overlapping blocks (partial edge blocks
/// included), population moments, pixel-count weighted mean. Negative scores
/// are preserved. Returns null for unequal geometry or all pixels masked.
pub const Similarity = struct { score: f64, samples: u64 };
pub fn structuralSimilarity(result: Result) ?Similarity {
    if (result.expected.width != result.actual.width or result.expected.height != result.actual.height) return null;
    const side = 8;
    const c1 = (0.01 * 255.0) * (0.01 * 255.0);
    const c2 = (0.03 * 255.0) * (0.03 * 255.0);
    const w: usize = result.width;
    const h: usize = result.height;
    var weighted: f64 = 0;
    var samples: u64 = 0;
    var y: usize = 0;
    while (y < h) : (y += @min(side, h - y)) {
        var x: usize = 0;
        while (x < w) : (x += @min(side, w - x)) {
            var n: u64 = 0;
            var identical = true;
            var sx: f64 = 0;
            var sy: f64 = 0;
            var sxx: f64 = 0;
            var syy: f64 = 0;
            var sxy: f64 = 0;
            for (y..y + @min(side, h - y)) |yy| for (x..x + @min(side, w - x)) |xx| {
                if (result.class(xx, yy) == .ignored) continue;
                const a = compositeLuma(result.expected.get(xx, yy));
                const b = compositeLuma(result.actual.get(xx, yy));
                identical = identical and a == b;
                n += 1;
                sx += a;
                sy += b;
                sxx += a * a;
                syy += b * b;
                sxy += a * b;
            };
            if (n == 0) continue;
            const count: f64 = @floatFromInt(n);
            const mx = sx / count;
            const my = sy / count;
            const vx = @max(0, sxx / count - mx * mx);
            const vy = @max(0, syy / count - my * my);
            const cov = sxy / count - mx * my;
            const score = if (identical) 1 else (2 * mx * my + c1) * (2 * cov + c2) / ((mx * mx + my * my + c1) * (vx + vy + c2));
            weighted += std.math.clamp(score, -1, 1) * count;
            samples += n;
        }
    }
    if (samples == 0) return null;
    return .{ .score = std.math.clamp(weighted / @as(f64, @floatFromInt(samples)), -1, 1), .samples = samples };
}

fn compositeLuma(c: Rgba) f64 {
    const alpha: f64 = @as(f64, @floatFromInt(c.a)) / 255;
    return color.luma(c) * alpha + 255 * (1 - alpha);
}

/// Strict rectangle validation for caller-supplied pixel geometry; unlike masks,
/// no clipping or negative/empty widths are permitted.
pub fn rectFits(image: Image, r: Rect) bool {
    return r.x >= 0 and r.y >= 0 and r.width > 0 and r.height > 0 and
        r.x <= image.width and r.y <= image.height and
        r.width <= @as(i64, image.width) - r.x and r.height <= @as(i64, image.height) - r.y;
}

/// Native-size heatmap of raw perceptual delta, independent of threshold. Black
/// means unchanged; yellow/red mean increasing delta; ignored pixels transparent,
/// missing pixels magenta. The heatmap never determines pass/fail.
pub fn heatmap(gpa: Allocator, result: Result) !Image {
    const out = try Image.init(gpa, result.width, result.height);
    for (0..result.height) |y| for (0..result.width) |x| {
        const c: Rgba = switch (result.class(x, y)) {
            .ignored => transparent,
            .missing => .{ .r = 255, .g = 0, .b = 255, .a = 255 },
            else => blk: {
                const v = @sqrt(@min(1, @abs(color.delta(result.expected.get(x, y), result.actual.get(x, y), y * @as(usize, result.width) + x, false)) / color.max_yiq_delta));
                break :blk .{ .r = @intFromFloat(@round(@min(v * 2, 1) * 255)), .g = @intFromFloat(@round(@max(0, 1 - @abs(2 * v - 1)) * 255)), .b = 0, .a = 255 };
            },
        };
        out.set(x, y, c);
    };
    return out;
}

const transparent: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 0 };

/// Largest first, so the most important change is region #1 and `max_regions` keeps the biggest;
/// position breaks ties so the order (and the numbers drawn on images) is deterministic.
fn regionLessThan(_: void, l: Region, r: Region) bool {
    if (l.pixel_count != r.pixel_count) return l.pixel_count > r.pixel_count;
    if (l.box.y != r.box.y) return l.box.y < r.box.y;
    return l.box.x < r.box.x;
}

/// Number of identical neighbours above which a pixel is "inside" a flat area (pixelmatch).
const sibling_limit = 2;

/// pixelmatch's antialiasing test: is the pixel at (x, y) of `image` part of an
/// antialiased edge, judged by its luma neighbourhood and flat areas in both images?
fn antialiased(image: Image, other: Image, x1: usize, y1: usize, w: usize, h: usize) bool {
    const x0 = x1 -| 1;
    const y0 = y1 -| 1;
    const x2 = @min(x1 + 1, w - 1);
    const y2 = @min(y1 + 1, h - 1);
    var zeroes: u32 = if (x1 == x0 or x1 == x2 or y1 == y0 or y1 == y2) 1 else 0;
    var min: f64 = 0;
    var max: f64 = 0;
    var min_x: usize = 0;
    var min_y: usize = 0;
    var max_x: usize = 0;
    var max_y: usize = 0;
    const center = image.get(x1, y1);
    for (x0..x2 + 1) |x| for (y0..y2 + 1) |y| {
        if (x == x1 and y == y1) continue;
        const d = color.delta(center, image.get(x, y), 0, true);
        if (d == 0) {
            zeroes += 1;
            if (zeroes > sibling_limit) return false;
        } else if (d < min) {
            min = d;
            min_x = x;
            min_y = y;
        } else if (d > max) {
            max = d;
            max_x = x;
            max_y = y;
        }
    };
    if (min == 0 or max == 0) return false;
    return (hasManySiblings(image, min_x, min_y, w, h) and hasManySiblings(other, min_x, min_y, w, h)) or
        (hasManySiblings(image, max_x, max_y, w, h) and hasManySiblings(other, max_x, max_y, w, h));
}

/// True when more than `sibling_limit` of the 8 neighbours of (x1, y1) have exactly its color,
/// i.e. the pixel lies in a flat area rather than on an edge. A pixel on the image border counts
/// one extra sibling, as in pixelmatch, so borders do not look like edges.
fn hasManySiblings(image: Image, x1: usize, y1: usize, w: usize, h: usize) bool {
    const x0 = x1 -| 1;
    const y0 = y1 -| 1;
    const x2 = @min(x1 + 1, w - 1);
    const y2 = @min(y1 + 1, h - 1);
    const value = image.get(x1, y1);
    var zeroes: u32 = if (x1 == x0 or x1 == x2 or y1 == y0 or y1 == y2) 1 else 0;
    for (x0..x2 + 1) |x| for (y0..y2 + 1) |y| {
        if (x == x1 and y == y1) continue;
        if (value.eql(image.get(x, y))) zeroes += 1;
        if (zeroes > sibling_limit) return true;
    };
    return false;
}

const Cluster = struct {
    x0: u32,
    y0: u32,
    x1: u32,
    y1: u32,
    diff: u64,
    aa: u64,
    /// Merged into another cluster; dropped when mergeClusters compacts the list.
    dead: bool = false,

    fn box(self: Cluster) Box {
        return .{ .x = self.x0, .y = self.y0, .width = self.x1 - self.x0 + 1, .height = self.y1 - self.y0 + 1 };
    }
};

// Classification tuning. Confidence values are heuristics in [0, 1].
const confidence_certain = 1.0;
const confidence_resize = 0.75;
const confidence_shape = 0.5;
/// Largest offset (in pixels, per axis) searched when detecting a shift.
pub const max_shift_search: i32 = 16;
/// Regions larger than this (in pixels) skip shift detection to bound the cost.
const max_shift_area: u64 = 256 * 256;
/// Share of the changed pixels that may still mismatch after undoing a shift.
const shift_mismatch_tolerance = 0.02;
/// Share of the region that must be background for added/removed content.
const background_majority = 0.95;
/// Mask overlap (IoU) above which the shape is considered unchanged.
const same_shape_iou = 0.9;
/// Unchanged ring pixels in the content color needed to call growth a resize.
const resize_contact_pixels = 2;
/// Statistics use at most this many sampled pixels per region.
const max_samples: u64 = 65536;

const Context = struct {
    gpa: Allocator,
    e: Image,
    a: Image,
    classes: []PixelClass,
    width: u32,
    overlap_w: u32,
    overlap_h: u32,
    max_delta: f64,
    canvas_area: u64,

    fn isChanged(self: *const Context, x: usize, y: usize) bool {
        const c = self.classes[y * self.width + x];
        return c == .diff or c == .antialias;
    }

    fn cluster(self: *const Context, opts: Options) !std.ArrayList(Cluster) {
        const gpa = self.gpa;
        var out: std.ArrayList(Cluster) = .empty;
        errdefer out.deinit(gpa);
        const visited = try gpa.alloc(bool, @as(usize, self.overlap_w) * self.overlap_h);
        defer gpa.free(visited);
        @memset(visited, false);
        var stack: std.ArrayList(u32) = .empty;
        defer stack.deinit(gpa);
        const w = self.overlap_w;
        for (0..self.overlap_h) |sy| for (0..w) |sx| {
            if (visited[sy * w + sx] or !self.isChanged(sx, sy)) continue;
            var c: Cluster = .{ .x0 = @intCast(sx), .y0 = @intCast(sy), .x1 = @intCast(sx), .y1 = @intCast(sy), .diff = 0, .aa = 0 };
            visited[sy * w + sx] = true;
            try stack.append(gpa, @intCast(sy * w + sx));
            while (stack.pop()) |p| {
                const x = p % w;
                const y = p / w;
                if (self.classes[y * self.width + x] == .diff) c.diff += 1 else c.aa += 1;
                c.x0 = @min(c.x0, x);
                c.y0 = @min(c.y0, y);
                c.x1 = @max(c.x1, x);
                c.y1 = @max(c.y1, y);
                const nx0 = x -| 1;
                const ny0 = y -| 1;
                const nx1 = @min(x + 1, w - 1);
                const ny1 = @min(y + 1, self.overlap_h - 1);
                for (ny0..ny1 + 1) |ny| for (nx0..nx1 + 1) |nx| {
                    const q = ny * w + nx;
                    if (visited[q] or !self.isChanged(nx, ny)) continue;
                    visited[q] = true;
                    try stack.append(gpa, @intCast(q));
                };
            }
            try out.append(gpa, c);
        };
        mergeClusters(&out, opts.merge_distance, opts.ignore_antialiasing);
        return out;
    }

    fn sampleStep(count: u64) usize {
        if (count <= max_samples) return 1;
        const ratio = @as(f64, @floatFromInt(count)) / @as(f64, @floatFromInt(max_samples));
        return @intFromFloat(@ceil(std.math.sqrt(ratio)));
    }

    fn near(self: *const Context, c1: Rgba, c2: Rgba) bool {
        if (c1.eql(c2)) return true;
        return @abs(color.delta(c1, c2, 0, false)) <= self.max_delta;
    }

    /// Most frequent color among the 1-pixel ring around `box` (within the overlap).
    fn ringMode(self: *const Context, image: Image, box: Box, buf: *std.ArrayList(u32)) !?Rgba {
        buf.clearRetainingCapacity();
        const x0: i64 = @as(i64, box.x) - 1;
        const y0: i64 = @as(i64, box.y) - 1;
        const x1: i64 = box.right();
        const y1: i64 = box.bottom();
        var y = y0;
        while (y <= y1) : (y += 1) {
            var x = x0;
            while (x <= x1) : (x += 1) {
                const on_ring = x == x0 or x == x1 or y == y0 or y == y1;
                if (!on_ring or x < 0 or y < 0 or x >= self.overlap_w or y >= self.overlap_h) continue;
                try buf.append(self.gpa, image.get(@intCast(x), @intCast(y)).pack());
            }
        }
        return mode(buf.items);
    }

    fn classify(self: *const Context, c: Cluster, counts: bool) !Region {
        const gpa = self.gpa;
        const box = c.box();
        const step = sampleStep(box.area());
        var buf_e: std.ArrayList(u32) = .empty;
        defer buf_e.deinit(gpa);
        var buf_a: std.ArrayList(u32) = .empty;
        defer buf_a.deinit(gpa);
        var y: usize = box.y;
        while (y < box.bottom()) : (y += step) {
            var x: usize = box.x;
            while (x < box.right()) : (x += step) {
                if (!self.isChanged(x, y)) continue;
                try buf_e.append(gpa, self.e.get(x, y).pack());
                try buf_a.append(gpa, self.a.get(x, y).pack());
            }
        }
        const ce = mode(buf_e.items) orelse transparent;
        const ca = mode(buf_a.items) orelse transparent;
        const pixel_count = c.diff + c.aa;
        var r: Region = .{
            .id = 0,
            .box = box,
            .pixel_count = pixel_count,
            .area_ratio = @as(f64, @floatFromInt(pixel_count)) / @as(f64, @floatFromInt(self.canvas_area)),
            .kind = .shape_change,
            .confidence = confidence_shape,
            .color_expected = ce,
            .color_actual = ca,
            .delta_e = color.deltaE(ce, ca),
            .counts_as_failure = counts,
        };
        if (c.diff == 0) {
            r.kind = .antialias_only;
            r.confidence = confidence_certain;
            return r;
        }

        var ring: std.ArrayList(u32) = .empty;
        defer ring.deinit(gpa);
        const bg_e = (try self.ringMode(self.e, box, &ring)) orelse ce;
        const bg_a = (try self.ringMode(self.a, box, &ring)) orelse ca;

        var samples: u64 = 0;
        var e_bg: u64 = 0;
        var a_bg: u64 = 0;
        var inter: u64 = 0;
        var uni: u64 = 0;
        y = box.y;
        while (y < box.bottom()) : (y += step) {
            var x: usize = box.x;
            while (x < box.right()) : (x += step) {
                if (!self.isChanged(x, y)) continue;
                samples += 1;
                const fe = !self.near(self.e.get(x, y), bg_e);
                const fa = !self.near(self.a.get(x, y), bg_a);
                if (!fe) e_bg += 1;
                if (!fa) a_bg += 1;
                if (fe and fa) inter += 1;
                if (fe or fa) uni += 1;
            }
        }
        const n: f64 = @floatFromInt(@max(samples, 1));
        const e_bg_share = @as(f64, @floatFromInt(e_bg)) / n;
        const a_bg_share = @as(f64, @floatFromInt(a_bg)) / n;
        if (e_bg_share >= background_majority and a_bg_share < background_majority) {
            if (self.touchesUnchanged(self.a, box, ca)) {
                self.fillResize(&r, box, bg_e, bg_a);
            } else {
                r.kind = .content_added;
                r.confidence = e_bg_share;
            }
            return r;
        }
        if (a_bg_share >= background_majority and e_bg_share < background_majority) {
            if (self.touchesUnchanged(self.e, box, ce)) {
                self.fillResize(&r, box, bg_e, bg_a);
            } else {
                r.kind = .content_removed;
                r.confidence = a_bg_share;
            }
            return r;
        }
        if (self.detectShift(box, c.diff + c.aa)) |s| {
            r.kind = .shift;
            r.dx = s.dx;
            r.dy = s.dy;
            r.confidence = s.confidence;
            return r;
        }
        const iou = if (uni == 0) confidence_certain else @as(f64, @floatFromInt(inter)) / @as(f64, @floatFromInt(uni));
        if (iou >= same_shape_iou) {
            r.kind = .color_change;
            r.confidence = iou;
            return r;
        }
        return r;
    }

    /// True when unchanged pixels of `content` color touch the changed pixels of the
    /// region in `image`: the change extends existing content instead of adding new content.
    fn touchesUnchanged(self: *const Context, image: Image, box: Box, content: Rgba) bool {
        var hits: u32 = 0;
        const x0 = box.x -| 1;
        const y0 = box.y -| 1;
        const x1 = @min(box.right() + 1, self.overlap_w);
        const y1 = @min(box.bottom() + 1, self.overlap_h);
        for (y0..y1) |y| for (x0..x1) |x| {
            if (self.classes[y * self.width + x] != .same) continue;
            if (!self.near(image.get(x, y), content)) continue;
            if (!self.hasChangedNeighbour(x, y)) continue;
            hits += 1;
            if (hits >= resize_contact_pixels) return true;
        };
        return false;
    }

    fn hasChangedNeighbour(self: *const Context, x: usize, y: usize) bool {
        const nx1 = @min(x + 1, self.overlap_w - 1);
        const ny1 = @min(y + 1, self.overlap_h - 1);
        for ((y -| 1)..ny1 + 1) |ny| for ((x -| 1)..nx1 + 1) |nx| {
            if (self.isChanged(nx, ny)) return true;
        };
        return false;
    }

    fn fillResize(self: *const Context, r: *Region, box: Box, bg_e: Rgba, bg_a: Rgba) void {
        const from = self.contentExtent(self.e, box, bg_e);
        const to = self.contentExtent(self.a, box, bg_a);
        r.kind = .resize;
        r.confidence = confidence_resize;
        r.from_size = .{ from.width, from.height };
        r.to_size = .{ to.width, to.height };
        if (from.width > 0 and from.height > 0) {
            r.scale_x = @as(f64, @floatFromInt(to.width)) / @as(f64, @floatFromInt(from.width));
            r.scale_y = @as(f64, @floatFromInt(to.height)) / @as(f64, @floatFromInt(from.height));
        }
    }

    fn isForeground(self: *const Context, image: Image, x: usize, y: usize, bg: Rgba) bool {
        return !self.near(image.get(x, y), bg);
    }

    /// Bounding box of non-background content that touches `box` (grown by one pixel),
    /// extended outwards while the adjacent row or column still contains content.
    fn contentExtent(self: *const Context, image: Image, box: Box, bg: Rgba) Box {
        const w = self.overlap_w;
        const h = self.overlap_h;
        var x0: usize = w;
        var y0: usize = h;
        var x1: usize = 0;
        var y1: usize = 0;
        var found = false;
        const sx0 = box.x -| 1;
        const sy0 = box.y -| 1;
        const sx1 = @min(box.right() + 1, w);
        const sy1 = @min(box.bottom() + 1, h);
        for (sy0..sy1) |y| for (sx0..sx1) |x| {
            if (!self.isForeground(image, x, y, bg)) continue;
            found = true;
            x0 = @min(x0, x);
            y0 = @min(y0, y);
            x1 = @max(x1, x);
            y1 = @max(y1, y);
        };
        if (!found) return .{ .x = box.x, .y = box.y, .width = 0, .height = 0 };
        var grew = true;
        while (grew) {
            grew = false;
            if (x0 > 0 and self.columnHas(image, x0 - 1, y0, y1, bg)) {
                x0 -= 1;
                grew = true;
            }
            if (x1 + 1 < w and self.columnHas(image, x1 + 1, y0, y1, bg)) {
                x1 += 1;
                grew = true;
            }
            if (y0 > 0 and self.rowHas(image, y0 - 1, x0, x1, bg)) {
                y0 -= 1;
                grew = true;
            }
            if (y1 + 1 < h and self.rowHas(image, y1 + 1, x0, x1, bg)) {
                y1 += 1;
                grew = true;
            }
        }
        return .{ .x = @intCast(x0), .y = @intCast(y0), .width = @intCast(x1 - x0 + 1), .height = @intCast(y1 - y0 + 1) };
    }

    fn columnHas(self: *const Context, image: Image, x: usize, y0: usize, y1: usize, bg: Rgba) bool {
        for (y0..y1 + 1) |y| if (self.isForeground(image, x, y, bg)) return true;
        return false;
    }

    fn rowHas(self: *const Context, image: Image, y: usize, x0: usize, x1: usize, bg: Rgba) bool {
        for (x0..x1 + 1) |x| if (self.isForeground(image, x, y, bg)) return true;
        return false;
    }

    const Shift = struct { dx: i32, dy: i32, confidence: f64 };

    /// Finds an offset (dx, dy) such that actual(p) == expected(p - d) over the region.
    fn detectShift(self: *const Context, box: Box, changed: u64) ?Shift {
        const area = box.area();
        if (area > max_shift_area or changed == 0) return null;
        // The tolerance is a share of the changed pixels, not of the box: a thin recolored
        // stroke fills a tiny part of its box, so any offset would "explain" it within 2% of
        // the box area and the recolor would be reported as a shift.
        const allowed: u64 = @intFromFloat(@floor(@as(f64, @floatFromInt(changed)) * shift_mismatch_tolerance));
        var best: ?Shift = null;
        var best_mismatch: u64 = std.math.maxInt(u64);
        var dy: i32 = -max_shift_search;
        while (dy <= max_shift_search) : (dy += 1) {
            var dx: i32 = -max_shift_search;
            while (dx <= max_shift_search) : (dx += 1) {
                if (dx == 0 and dy == 0) continue;
                const limit = @min(allowed, best_mismatch -| 1);
                if (self.shiftMismatch(box, dx, dy, limit)) |m| {
                    best_mismatch = m;
                    best = .{ .dx = dx, .dy = dy, .confidence = confidence_certain - @as(f64, @floatFromInt(m)) / @as(f64, @floatFromInt(changed)) };
                    if (m == 0) return best;
                }
            }
        }
        return best;
    }

    /// Mismatch count for one offset, or null once it exceeds `limit`.
    fn shiftMismatch(self: *const Context, box: Box, dx: i32, dy: i32, limit: u64) ?u64 {
        var mismatch: u64 = 0;
        for (box.y..box.bottom()) |y| for (box.x..box.right()) |x| {
            const sx = @as(i64, @intCast(x)) - dx;
            const sy = @as(i64, @intCast(y)) - dy;
            const ok = sx >= 0 and sy >= 0 and sx < self.overlap_w and sy < self.overlap_h and
                self.near(self.a.get(x, y), self.e.get(@intCast(sx), @intCast(sy)));
            if (!ok) {
                mismatch += 1;
                if (mismatch > limit) return null;
            }
        };
        return mismatch;
    }
};

/// Most frequent value; ties resolve to the smallest packed color. Sorts `values`.
fn mode(values: []u32) ?Rgba {
    if (values.len == 0) return null;
    std.mem.sort(u32, values, {}, std.sort.asc(u32));
    var best = values[0];
    var best_run: usize = 0;
    var run: usize = 0;
    for (values, 0..) |v, i| {
        run = if (i > 0 and values[i - 1] == v) run + 1 else 1;
        if (run > best_run) {
            best_run = run;
            best = v;
        }
    }
    return Rgba.unpack(best);
}

/// Pixels strictly between the inclusive intervals [a0, a1] and [b0, b1] on one axis; 0 when
/// they touch or overlap.
fn gap(a0: u32, a1: u32, b0: u32, b1: u32) u32 {
    const start = @max(a0, b0);
    const end = @min(a1, b1);
    return if (start > end) start - end - 1 else 0;
}

fn clusterLessThan(_: void, l: Cluster, r: Cluster) bool {
    if (l.x0 != r.x0) return l.x0 < r.x0;
    return l.y0 < r.y0;
}

/// Merges clusters whose boxes are within `distance` pixels on both axes and that
/// agree on whether they count as failures. Repeats until stable.
///
/// Sort-and-sweep on x. A merged cluster is only marked dead and the list is compacted once
/// per pass: removing it in place shifted the whole tail on every merge, which made noisy
/// screenshots (hundreds of thousands of small clusters) quadratic.
fn mergeClusters(list: *std.ArrayList(Cluster), distance: u32, ignore_aa: bool) void {
    var changed = true;
    while (changed) {
        changed = false;
        std.mem.sort(Cluster, list.items, {}, clusterLessThan);
        const items = list.items;
        for (0..items.len) |i| {
            if (items[i].dead) continue;
            const a = &items[i];
            for (items[i + 1 ..]) |*b| {
                if (b.x0 > a.x1 +| distance +| 1) break;
                if (b.dead) continue;
                const same_kind = !ignore_aa or ((a.diff > 0) == (b.diff > 0));
                if (same_kind and gap(a.x0, a.x1, b.x0, b.x1) <= distance and gap(a.y0, a.y1, b.y0, b.y1) <= distance) {
                    a.x0 = @min(a.x0, b.x0);
                    a.y0 = @min(a.y0, b.y0);
                    a.x1 = @max(a.x1, b.x1);
                    a.y1 = @max(a.y1, b.y1);
                    a.diff += b.diff;
                    a.aa += b.aa;
                    b.dead = true;
                    changed = true;
                }
            }
        }
        var kept: usize = 0;
        for (items) |c| {
            if (c.dead) continue;
            items[kept] = c;
            kept += 1;
        }
        list.shrinkRetainingCapacity(kept);
    }
}
