//! Minimal PNG codec built on the Zig standard library (zlib via std.compress.flate).
//!
//! Decoding supports every standard color type and bit depth, palettes, tRNS
//! transparency and Adam7 interlacing; other ancillary chunks (including color
//! profiles) are ignored. Unknown critical chunks, tRNS before PLTE and PLTE after
//! the first IDAT are refused, as the PNG specification requires. Encoding always writes non-interlaced RGBA8 with no
//! ancillary chunks, so the output is deterministic for a given input.
const std = @import("std");
const Allocator = std.mem.Allocator;
const flate = std.compress.flate;
const img = @import("image.zig");
const Image = img.Image;

pub const signature = [_]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };

const chunk_length_size = 4;
const chunk_type_size = 4;
const chunk_crc_size = 4;
const ihdr_length = 13;
const bits_per_byte = 8;
const sixteen_bit = 16;
const eight_bit = 8;
const palette_entry_size = 3;
const max_palette_entries = 256;
const filter_type_size = 1;
/// Bit 5 of the first type byte (its letter case) marks an ancillary chunk, one that a
/// decoder may skip when it does not know it.
const ancillary_bit: u8 = 0x20;
/// Refuse images whose decoded RGBA buffer would exceed this many pixels (16k x 16k).
pub const max_pixels: usize = img.max_pixels;

const ColorType = enum(u8) {
    grayscale = 0,
    truecolor = 2,
    indexed = 3,
    grayscale_alpha = 4,
    truecolor_alpha = 6,

    fn samples(self: ColorType) usize {
        return switch (self) {
            .grayscale, .indexed => 1,
            .grayscale_alpha => 2,
            .truecolor => 3,
            .truecolor_alpha => 4,
        };
    }
};

const Filter = enum(u8) { none = 0, sub = 1, up = 2, average = 3, paeth = 4 };
const filter_count = 5;

const interlace_none = 0;
const interlace_adam7 = 1;

const Pass = struct { x0: u32, y0: u32, dx: u32, dy: u32 };
const single_pass = [_]Pass{.{ .x0 = 0, .y0 = 0, .dx = 1, .dy = 1 }};
const adam7_passes = [_]Pass{
    .{ .x0 = 0, .y0 = 0, .dx = 8, .dy = 8 },
    .{ .x0 = 4, .y0 = 0, .dx = 8, .dy = 8 },
    .{ .x0 = 0, .y0 = 4, .dx = 4, .dy = 8 },
    .{ .x0 = 2, .y0 = 0, .dx = 4, .dy = 4 },
    .{ .x0 = 0, .y0 = 2, .dx = 2, .dy = 4 },
    .{ .x0 = 1, .y0 = 0, .dx = 2, .dy = 2 },
    .{ .x0 = 0, .y0 = 1, .dx = 1, .dy = 2 },
};

const Header = struct {
    width: u32,
    height: u32,
    bit_depth: u8,
    color_type: ColorType,
    interlace: u8,

    fn bitsPerPixel(self: Header) usize {
        return self.color_type.samples() * self.bit_depth;
    }

    /// Filter "bpp": bytes per complete pixel, rounded up to one byte.
    fn filterStride(self: Header) usize {
        return @max(1, self.bitsPerPixel() / bits_per_byte);
    }

    fn rowBytes(self: Header, width: u32) usize {
        return (@as(usize, width) * self.bitsPerPixel() + bits_per_byte - 1) / bits_per_byte;
    }
};

pub const DecodeError = error{
    InvalidSignature,
    InvalidChunk,
    ChecksumMismatch,
    MissingHeader,
    MissingImageData,
    MissingPalette,
    UnsupportedFormat,
    InvalidFilter,
    CorruptImageData,
    ImageTooLarge,
    EmptyImage,
    OutOfMemory,
};

fn readU32(bytes: []const u8) u32 {
    return std.mem.readInt(u32, bytes[0..4], .big);
}

fn readU16(bytes: []const u8) u16 {
    return std.mem.readInt(u16, bytes[0..2], .big);
}

/// Decodes a PNG file into straight RGBA8.
pub fn decode(gpa: Allocator, data: []const u8) DecodeError!Image {
    if (data.len < signature.len or !std.mem.eql(u8, data[0..signature.len], &signature)) return error.InvalidSignature;
    var pos: usize = signature.len;
    var header: ?Header = null;
    var palette: [max_palette_entries]img.Rgba = undefined;
    var palette_len: usize = 0;
    var trns_key: ?[3]u16 = null;
    var seen_trns = false;
    var idat: std.ArrayList(u8) = .empty;
    defer idat.deinit(gpa);
    var seen_idat = false;
    var seen_end = false;

    while (!seen_end) {
        if (data.len - pos < chunk_length_size + chunk_type_size + chunk_crc_size) return error.InvalidChunk;
        const len = readU32(data[pos..]);
        const type_start = pos + chunk_length_size;
        const body_start = type_start + chunk_type_size;
        if (len > data.len - body_start - chunk_crc_size) return error.InvalidChunk;
        const body = data[body_start .. body_start + len];
        const kind = data[type_start..body_start];
        const crc_expected = readU32(data[body_start + len ..]);
        if (std.hash.Crc32.hash(data[type_start .. body_start + len]) != crc_expected) return error.ChecksumMismatch;
        pos = body_start + len + chunk_crc_size;

        if (std.mem.eql(u8, kind, "IHDR")) {
            if (len != ihdr_length) return error.InvalidChunk;
            const color_type = std.enums.fromInt(ColorType, body[9]) orelse return error.UnsupportedFormat;
            const h: Header = .{ .width = readU32(body[0..]), .height = readU32(body[4..]), .bit_depth = body[8], .color_type = color_type, .interlace = body[12] };
            if (body[10] != 0 or body[11] != 0) return error.UnsupportedFormat;
            if (h.interlace != interlace_none and h.interlace != interlace_adam7) return error.UnsupportedFormat;
            try validateDepth(h);
            if (h.width == 0 or h.height == 0) return error.EmptyImage;
            if (@as(u64, h.width) * h.height > max_pixels) return error.ImageTooLarge;
            header = h;
        } else if (std.mem.eql(u8, kind, "PLTE")) {
            if (len % palette_entry_size != 0 or len / palette_entry_size > max_palette_entries) return error.InvalidChunk;
            // PLTE must come before tRNS and the first IDAT.
            if (seen_trns or seen_idat) return error.InvalidChunk;
            palette_len = len / palette_entry_size;
            for (0..palette_len) |i| {
                const e = body[i * palette_entry_size ..];
                palette[i] = .{ .r = e[0], .g = e[1], .b = e[2], .a = img.opaque_alpha };
            }
        } else if (std.mem.eql(u8, kind, "tRNS")) {
            const h = header orelse return error.MissingHeader;
            seen_trns = true;
            switch (h.color_type) {
                .indexed => for (body, 0..) |a, i| {
                    if (i < palette_len) palette[i].a = a;
                },
                .grayscale => if (len >= 2) {
                    const g = readU16(body);
                    trns_key = .{ g, g, g };
                },
                .truecolor => if (len >= 6) {
                    trns_key = .{ readU16(body), readU16(body[2..]), readU16(body[4..]) };
                },
                else => {},
            }
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            seen_idat = true;
            try idat.appendSlice(gpa, body);
        } else if (std.mem.eql(u8, kind, "IEND")) {
            seen_end = true;
        } else if (kind[0] & ancillary_bit == 0) {
            return error.UnsupportedFormat;
        }
    }

    const h = header orelse return error.MissingHeader;
    if (idat.items.len == 0) return error.MissingImageData;
    if (h.color_type == .indexed and palette_len == 0) return error.MissingPalette;

    const passes: []const Pass = if (h.interlace == interlace_adam7) &adam7_passes else &single_pass;
    const raw = try inflate(gpa, idat.items, imageDataLength(h, passes));
    defer gpa.free(raw);

    var out = Image.init(gpa, h.width, h.height) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.EmptyImage => error.EmptyImage,
        else => error.ImageTooLarge,
    };
    errdefer out.deinit(gpa);

    var offset: usize = 0;
    for (passes) |p| {
        const pw, const ph = passSize(h, p) orelse continue;
        const row_len = h.rowBytes(pw);
        const pass_len = (row_len + filter_type_size) * ph;
        if (raw.len - offset < pass_len) return error.CorruptImageData;
        const pass_data = raw[offset .. offset + pass_len];
        offset += pass_len;
        try unfilter(pass_data, row_len, ph, h.filterStride());
        for (0..ph) |py| {
            const row = pass_data[py * (row_len + filter_type_size) + filter_type_size ..][0..row_len];
            for (0..pw) |px| {
                const c = readPixel(h, row, px, palette[0..palette_len], trns_key) orelse return error.CorruptImageData;
                out.set(p.x0 + px * p.dx, p.y0 + py * p.dy, c);
            }
        }
    }
    return out;
}

/// Bit depths the PNG specification allows for each color type (table 11.1); anything else is
/// rejected before row sizes are computed from it.
fn validateDepth(h: Header) DecodeError!void {
    const ok = switch (h.color_type) {
        .grayscale => h.bit_depth == 1 or h.bit_depth == 2 or h.bit_depth == 4 or h.bit_depth == eight_bit or h.bit_depth == sixteen_bit,
        .indexed => h.bit_depth == 1 or h.bit_depth == 2 or h.bit_depth == 4 or h.bit_depth == eight_bit,
        .truecolor, .grayscale_alpha, .truecolor_alpha => h.bit_depth == eight_bit or h.bit_depth == sixteen_bit,
    };
    if (!ok) return error.UnsupportedFormat;
}

/// Filtered scanline bytes the header declares, summed over all passes.
fn imageDataLength(h: Header, passes: []const Pass) usize {
    var total: usize = 0;
    for (passes) |p| {
        const pw, const ph = passSize(h, p) orelse continue;
        total += (h.rowBytes(pw) + filter_type_size) * ph;
    }
    return total;
}

/// Width and height of one interlace pass, or null when the pass is empty.
fn passSize(h: Header, p: Pass) ?[2]u32 {
    if (p.x0 >= h.width or p.y0 >= h.height) return null;
    return .{ (h.width - p.x0 + p.dx - 1) / p.dx, (h.height - p.y0 + p.dy - 1) / p.dy };
}

/// Inflates exactly `len` bytes. Data past the declared image size is never decompressed, so a
/// small IDAT that expands to gigabytes cannot exhaust memory.
fn inflate(gpa: Allocator, compressed: []const u8, len: usize) DecodeError![]u8 {
    var input: std.Io.Reader = .fixed(compressed);
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    var decompress: flate.Decompress = .init(&input, .zlib, window);
    const out = try gpa.alloc(u8, len);
    errdefer gpa.free(out);
    decompress.reader.readSliceAll(out) catch return error.CorruptImageData;
    return out;
}

fn paeth(a: u8, b: u8, c: u8) u8 {
    const p: i16 = @as(i16, a) + b - c;
    const pa = @abs(p - a);
    const pb = @abs(p - b);
    const pc = @abs(p - c);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

fn unfilter(data: []u8, row_len: usize, rows: usize, bpp: usize) DecodeError!void {
    const stride = row_len + filter_type_size;
    for (0..rows) |y| {
        const filter = std.enums.fromInt(Filter, data[y * stride]) orelse return error.InvalidFilter;
        const row = data[y * stride + filter_type_size ..][0..row_len];
        const prev: ?[]const u8 = if (y == 0) null else data[(y - 1) * stride + filter_type_size ..][0..row_len];
        for (0..row_len) |i| {
            const left: u8 = if (i >= bpp) row[i - bpp] else 0;
            const up: u8 = if (prev) |pr| pr[i] else 0;
            const up_left: u8 = if (prev != null and i >= bpp) prev.?[i - bpp] else 0;
            row[i] = switch (filter) {
                .none => row[i],
                .sub => row[i] +% left,
                .up => row[i] +% up,
                .average => row[i] +% @as(u8, @intCast((@as(u16, left) + up) / 2)),
                .paeth => row[i] +% paeth(left, up, up_left),
            };
        }
    }
}

fn sample(row: []const u8, bit_depth: u8, index: usize) u16 {
    return switch (bit_depth) {
        sixteen_bit => readU16(row[index * 2 ..]),
        eight_bit => row[index],
        else => blk: {
            const bit = index * bit_depth;
            const byte = row[bit / bits_per_byte];
            const shift: u3 = @intCast(bits_per_byte - bit_depth - bit % bits_per_byte);
            const mask: u8 = @intCast((@as(u16, 1) << @intCast(bit_depth)) - 1);
            break :blk (byte >> shift) & mask;
        },
    };
}

fn to8(value: u16, bit_depth: u8) u8 {
    return switch (bit_depth) {
        sixteen_bit => @intCast(value >> eight_bit),
        eight_bit => @intCast(value),
        else => @intCast(value * img.max_channel / ((@as(u16, 1) << @intCast(bit_depth)) - 1)),
    };
}

fn readPixel(h: Header, row: []const u8, x: usize, palette: []const img.Rgba, trns: ?[3]u16) ?img.Rgba {
    const n = h.color_type.samples();
    const d = h.bit_depth;
    switch (h.color_type) {
        .indexed => {
            const i = sample(row, d, x);
            if (i >= palette.len) return null;
            return palette[i];
        },
        .grayscale => {
            const g = sample(row, d, x);
            const v = to8(g, d);
            const a: u8 = if (trns) |k| (if (k[0] == g) 0 else img.opaque_alpha) else img.opaque_alpha;
            return .{ .r = v, .g = v, .b = v, .a = a };
        },
        .grayscale_alpha => {
            const v = to8(sample(row, d, x * n), d);
            return .{ .r = v, .g = v, .b = v, .a = to8(sample(row, d, x * n + 1), d) };
        },
        .truecolor => {
            const r = sample(row, d, x * n);
            const g = sample(row, d, x * n + 1);
            const b = sample(row, d, x * n + 2);
            const transparent = if (trns) |k| k[0] == r and k[1] == g and k[2] == b else false;
            return .{ .r = to8(r, d), .g = to8(g, d), .b = to8(b, d), .a = if (transparent) 0 else img.opaque_alpha };
        },
        .truecolor_alpha => return .{
            .r = to8(sample(row, d, x * n), d),
            .g = to8(sample(row, d, x * n + 1), d),
            .b = to8(sample(row, d, x * n + 2), d),
            .a = to8(sample(row, d, x * n + 3), d),
        },
    }
}

/// Compression effort used by `encode`.
pub const Level = enum {
    /// Fast, still lossless; used for large diff composites.
    fast,
    /// zlib level 6 equivalent.
    default,

    fn options(self: Level) flate.Compress.Options {
        return switch (self) {
            .fast => flate.Compress.Options.fastest,
            .default => flate.Compress.Options.default,
        };
    }
};

const rgba8_color_type: u8 = @backingInt(ColorType.truecolor_alpha);
const rgba8_bpp = img.channels;
const output_buffer_slack = 64;

/// Encodes an RGBA8 image as PNG. The caller owns the returned bytes.
pub fn encode(gpa: Allocator, image: Image, level: Level) ![]u8 {
    const row_len = @as(usize, image.width) * img.channels;
    const filtered = try gpa.alloc(u8, (row_len + filter_type_size) * image.height);
    defer gpa.free(filtered);
    const scratch = try gpa.alloc(u8, row_len * filter_count);
    defer gpa.free(scratch);

    for (0..image.height) |y| {
        const row = image.pixels[y * row_len ..][0..row_len];
        const out_row = filtered[y * (row_len + filter_type_size) ..][0 .. row_len + filter_type_size];
        const dst = out_row[filter_type_size..];
        if (y > 0) {
            const prev = image.pixels[(y - 1) * row_len ..][0..row_len];
            // Screenshots repeat rows a lot: a row equal to the previous one is all zeros under
            // "up", which no other filter can beat, so skip the search.
            if (std.mem.eql(u8, row, prev)) {
                out_row[0] = @backingInt(Filter.up);
                @memset(dst, 0);
                continue;
            }
        }
        const prev: ?[]const u8 = if (y == 0) null else image.pixels[(y - 1) * row_len ..][0..row_len];
        var best: usize = 0;
        var best_cost: u64 = std.math.maxInt(u64);
        inline for (comptime std.enums.values(Filter), 0..) |f, i| {
            const cost = filterRow(f, row, prev, scratch[i * row_len ..][0..row_len]);
            if (cost < best_cost) {
                best_cost = cost;
                best = i;
            }
        }
        out_row[0] = @intCast(best);
        @memcpy(dst, scratch[best * row_len ..][0..row_len]);
    }

    var compressed: std.Io.Writer.Allocating = try .initCapacity(gpa, filtered.len / 2 + output_buffer_slack);
    defer compressed.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    var compress: flate.Compress = try .init(&compressed.writer, window, .zlib, level.options());
    try compress.writer.writeAll(filtered);
    try compress.finish();

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const w = &out.writer;
    try w.writeAll(&signature);
    var ihdr: [ihdr_length]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], image.width, .big);
    std.mem.writeInt(u32, ihdr[4..8], image.height, .big);
    ihdr[8] = eight_bit;
    ihdr[9] = rgba8_color_type;
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = interlace_none;
    try writeChunk(w, "IHDR", &ihdr);
    try writeChunk(w, "IDAT", compressed.written());
    try writeChunk(w, "IEND", "");
    return out.toOwnedSlice();
}

/// Writes one filtered row and returns the "minimum sum of absolute differences" heuristic cost.
/// `filter` is comptime so each variant compiles to its own branch-free loop.
fn filterRow(comptime filter: Filter, row: []const u8, prev: ?[]const u8, dst: []u8) u64 {
    var cost: u64 = 0;
    for (row, 0..) |v, i| {
        const has_left = i >= rgba8_bpp;
        const left: u8 = if (has_left) row[i - rgba8_bpp] else 0;
        const up: u8 = if (prev) |p| p[i] else 0;
        const up_left: u8 = if (has_left) (if (prev) |p| p[i - rgba8_bpp] else 0) else 0;
        const out: u8 = switch (filter) {
            .none => v,
            .sub => v -% left,
            .up => v -% up,
            .average => v -% @as(u8, @intCast((@as(u16, left) + up) / 2)),
            .paeth => v -% paeth(left, up, up_left),
        };
        dst[i] = out;
        const signed: i8 = @bitCast(out);
        cost += @abs(signed);
    }
    return cost;
}

fn writeChunk(w: *std.Io.Writer, kind: *const [chunk_type_size]u8, body: []const u8) !void {
    try w.writeInt(u32, @intCast(body.len), .big);
    try w.writeAll(kind);
    try w.writeAll(body);
    var crc = std.hash.Crc32.init();
    crc.update(kind);
    crc.update(body);
    try w.writeInt(u32, crc.final(), .big);
}

const testing = std.testing;

test "encode then decode is lossless" {
    const gpa = testing.allocator;
    var image = try Image.init(gpa, 7, 5);
    defer image.deinit(gpa);
    for (image.pixels, 0..) |*p, i| p.* = @truncate(i *% 37);
    for ([_]Level{ .fast, .default }) |level| {
        const bytes = try encode(gpa, image, level);
        defer gpa.free(bytes);
        var back = try decode(gpa, bytes);
        defer back.deinit(gpa);
        try testing.expectEqual(image.width, back.width);
        try testing.expectEqual(image.height, back.height);
        try testing.expectEqualSlices(u8, image.pixels, back.pixels);
    }
}

test "repeated rows round-trip through the up-filter fast path" {
    const gpa = testing.allocator;
    const side = 9;
    const stripe_row = 4;
    var image = try Image.init(gpa, side, side);
    defer image.deinit(gpa);
    image.fill(.{ .r = 200, .g = 100, .b = 50, .a = 255 });
    for (0..side) |x| image.set(x, stripe_row, .{ .r = @intCast(x), .g = 0, .b = 0, .a = 128 });
    for ([_]Level{ .fast, .default }) |level| {
        const bytes = try encode(gpa, image, level);
        defer gpa.free(bytes);
        var back = try decode(gpa, bytes);
        defer back.deinit(gpa);
        try testing.expectEqualSlices(u8, image.pixels, back.pixels);
    }
}

test "encoding is deterministic" {
    const gpa = testing.allocator;
    var image = try Image.init(gpa, 16, 16);
    defer image.deinit(gpa);
    image.fill(.{ .r = 10, .g = 20, .b = 30, .a = 255 });
    const a = try encode(gpa, image, .default);
    defer gpa.free(a);
    const b = try encode(gpa, image, .default);
    defer gpa.free(b);
    try testing.expectEqualSlices(u8, a, b);
}

test "rejects bad signature and corrupt data" {
    const gpa = testing.allocator;
    try testing.expectError(error.InvalidSignature, decode(gpa, "not a png"));
    var image = try Image.init(gpa, 2, 2);
    defer image.deinit(gpa);
    const bytes = try encode(gpa, image, .default);
    defer gpa.free(bytes);
    bytes[bytes.len - 20] ^= 0xFF;
    try testing.expectError(error.ChecksumMismatch, decode(gpa, bytes));
}

/// Builds a PNG from raw (already filtered) scanlines with the given header fields.
fn buildPng(gpa: Allocator, width: u32, height: u32, depth: u8, color: ColorType, interlace: u8, scanlines: []const u8, plte: ?[]const u8) ![]u8 {
    var compressed: std.Io.Writer.Allocating = try .initCapacity(gpa, output_buffer_slack);
    defer compressed.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    var compress: flate.Compress = try .init(&compressed.writer, window, .zlib, flate.Compress.Options.default);
    try compress.writer.writeAll(scanlines);
    try compress.finish();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try out.writer.writeAll(&signature);
    var ihdr: [ihdr_length]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], height, .big);
    ihdr[8] = depth;
    ihdr[9] = @backingInt(color);
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = interlace;
    try writeChunk(&out.writer, "IHDR", &ihdr);
    if (plte) |p| try writeChunk(&out.writer, "PLTE", p);
    try writeChunk(&out.writer, "IDAT", compressed.written());
    try writeChunk(&out.writer, "IEND", "");
    return out.toOwnedSlice();
}

test "image data beyond the declared size is not inflated" {
    const gpa = testing.allocator;
    // A 1x1 grayscale image needs two bytes of scanline data; this IDAT inflates to 16 MiB.
    const oversized_len = 1 << 24;
    const scanlines = try gpa.alloc(u8, oversized_len);
    defer gpa.free(scanlines);
    @memset(scanlines, 0);
    const bytes = try buildPng(gpa, 1, 1, eight_bit, .grayscale, interlace_none, scanlines, null);
    defer gpa.free(bytes);
    // Room for the inflate window, the IDAT copy and the image, but not for the excess data.
    const budget = 1 << 20;
    const arena = try gpa.alloc(u8, budget);
    defer gpa.free(arena);
    var fixed: std.heap.FixedBufferAllocator = .init(arena);
    var image = try decode(fixed.allocator(), bytes);
    defer image.deinit(fixed.allocator());
    try testing.expectEqual(@as(u8, 0), image.get(0, 0).r);
}

test "decodes 1-bit palette images" {
    const gpa = testing.allocator;
    // Two rows of 3 pixels: indices 1,0,1 and 0,1,0.
    const scan = [_]u8{ 0, 0b1010_0000, 0, 0b0100_0000 };
    const plte = [_]u8{ 0, 0, 0, 255, 255, 255 };
    const bytes = try buildPng(gpa, 3, 2, 1, .indexed, interlace_none, &scan, &plte);
    defer gpa.free(bytes);
    var image = try decode(gpa, bytes);
    defer image.deinit(gpa);
    try testing.expectEqual(@as(u8, 255), image.get(0, 0).r);
    try testing.expectEqual(@as(u8, 0), image.get(1, 0).r);
    try testing.expectEqual(@as(u8, 255), image.get(1, 1).g);
}

test "decodes 16-bit grayscale with Adam7 interlacing" {
    const gpa = testing.allocator;
    // A 1x1 interlaced image only has data in pass 1.
    const scan = [_]u8{ 0, 0xAB, 0xCD };
    const bytes = try buildPng(gpa, 1, 1, 16, .grayscale, interlace_adam7, &scan, null);
    defer gpa.free(bytes);
    var image = try decode(gpa, bytes);
    defer image.deinit(gpa);
    try testing.expectEqual(@as(u8, 0xAB), image.get(0, 0).r);
    try testing.expectEqual(@as(u8, 255), image.get(0, 0).a);
}

test "decodes Adam7 interlaced RGB matching the non-interlaced image" {
    const gpa = testing.allocator;
    const width = 3;
    const height = 3;
    // Non-interlaced scanlines with filter none: pixel value = (x + y * width) * 10.
    var plain: [height * (1 + width * 3)]u8 = undefined;
    for (0..height) |y| {
        plain[y * (1 + width * 3)] = 0;
        for (0..width) |x| {
            for (0..3) |c| plain[y * (1 + width * 3) + 1 + x * 3 + c] = @intCast((x + y * width) * 10 + c);
        }
    }
    // Adam7 for 3x3: pass1 (0,0); pass4 (2,0); pass5 (0,2),(2,2); pass6 (1,0),(1,2); pass7 row1: (0,1),(1,1),(2,1).
    var inter: std.ArrayList(u8) = .empty;
    defer inter.deinit(gpa);
    const order = [_][]const [2]usize{
        &.{.{ 0, 0 }},
        &.{.{ 2, 0 }},
        &.{ .{ 0, 2 }, .{ 2, 2 } },
        &.{.{ 1, 0 }},
        &.{.{ 1, 2 }},
        &.{ .{ 0, 1 }, .{ 1, 1 }, .{ 2, 1 } },
    };
    for (order) |row| {
        try inter.append(gpa, 0);
        for (row) |xy| for (0..3) |c| try inter.append(gpa, @intCast((xy[0] + xy[1] * width) * 10 + c));
    }
    const a = try buildPng(gpa, width, height, 8, .truecolor, interlace_none, &plain, null);
    defer gpa.free(a);
    const b = try buildPng(gpa, width, height, 8, .truecolor, interlace_adam7, inter.items, null);
    defer gpa.free(b);
    var ia = try decode(gpa, a);
    defer ia.deinit(gpa);
    var ib = try decode(gpa, b);
    defer ib.deinit(gpa);
    try testing.expectEqualSlices(u8, ia.pixels, ib.pixels);
}

const TestChunk = struct { kind: *const [chunk_type_size]u8, body: []const u8 };

/// Copies `png` with `extra` inserted before its first chunk of type `before`.
fn insertChunks(gpa: Allocator, png: []const u8, before: []const u8, extra: []const TestChunk) ![]u8 {
    var pos: usize = signature.len;
    while (!std.mem.eql(u8, png[pos + chunk_length_size ..][0..chunk_type_size], before)) {
        pos += chunk_length_size + chunk_type_size + readU32(png[pos..]) + chunk_crc_size;
    }
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try out.writer.writeAll(png[0..pos]);
    for (extra) |chunk| try writeChunk(&out.writer, chunk.kind, chunk.body);
    try out.writer.writeAll(png[pos..]);
    return out.toOwnedSlice();
}

/// Decodes `png` with `extra` inserted before the first chunk of type `before`.
fn decodeWith(gpa: Allocator, png: []const u8, before: []const u8, extra: []const TestChunk) !Image {
    const bytes = try insertChunks(gpa, png, before, extra);
    defer gpa.free(bytes);
    return decode(gpa, bytes);
}

test "unknown critical chunks are refused and unknown ancillary chunks are skipped" {
    const gpa = testing.allocator;
    const scan = [_]u8{ 0, 0x42 };
    const plain = try buildPng(gpa, 1, 1, eight_bit, .grayscale, interlace_none, &scan, null);
    defer gpa.free(plain);
    for ([_][]const u8{ "IHDR", "IDAT", "IEND" }) |before| {
        // Only the case of the first letter makes a chunk critical.
        try testing.expectError(error.UnsupportedFormat, decodeWith(gpa, plain, before, &.{.{ .kind = "CgBI", .body = "abcd" }}));
        try testing.expectError(error.UnsupportedFormat, decodeWith(gpa, plain, before, &.{.{ .kind = "Zzzz", .body = "" }}));
        var image = try decodeWith(gpa, plain, before, &.{ .{ .kind = "zZZZ", .body = "abcd" }, .{ .kind = "tEXt", .body = "k\x00v" } });
        defer image.deinit(gpa);
        try testing.expectEqual(img.Rgba{ .r = 0x42, .g = 0x42, .b = 0x42, .a = img.opaque_alpha }, image.get(0, 0));
    }
}

test "the palette comes before transparency and image data" {
    const gpa = testing.allocator;
    const scan = [_]u8{ 0, 0 };
    const palette = [_]u8{ 1, 2, 3 };
    const plte: TestChunk = .{ .kind = "PLTE", .body = &palette };
    const trns: TestChunk = .{ .kind = "tRNS", .body = &.{7} };
    const indexed = try buildPng(gpa, 1, 1, eight_bit, .indexed, interlace_none, &scan, null);
    defer gpa.free(indexed);

    var image = try decodeWith(gpa, indexed, "IDAT", &.{ plte, trns });
    defer image.deinit(gpa);
    try testing.expectEqual(img.Rgba{ .r = 1, .g = 2, .b = 3, .a = 7 }, image.get(0, 0));
    try testing.expectError(error.InvalidChunk, decodeWith(gpa, indexed, "IDAT", &.{ trns, plte }));
    try testing.expectError(error.InvalidChunk, decodeWith(gpa, indexed, "IEND", &.{plte}));

    // A truecolor image may carry a suggested palette; the same order applies.
    const rgb = try buildPng(gpa, 1, 1, eight_bit, .truecolor, interlace_none, &.{ 0, 1, 2, 3 }, null);
    defer gpa.free(rgb);
    const key: TestChunk = .{ .kind = "tRNS", .body = &.{ 0, 1, 0, 2, 0, 3 } };
    var keyed = try decodeWith(gpa, rgb, "IDAT", &.{ plte, key });
    defer keyed.deinit(gpa);
    try testing.expectEqual(@as(u8, 0), keyed.get(0, 0).a);
    try testing.expectError(error.InvalidChunk, decodeWith(gpa, rgb, "IDAT", &.{ key, plte }));
    try testing.expectError(error.InvalidChunk, decodeWith(gpa, rgb, "IEND", &.{plte}));
}
