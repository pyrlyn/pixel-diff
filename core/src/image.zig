//! RGBA8 image buffer shared by every part of the core.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// Number of bytes per RGBA8 pixel.
pub const channels: usize = 4;
pub const red: usize = 0;
pub const green: usize = 1;
pub const blue: usize = 2;
pub const alpha: usize = 3;
pub const opaque_alpha: u8 = 255;
/// Largest image, comparison canvas or rendered composite the core creates (16k x 16k, 1 GiB
/// of RGBA). Every size computation downstream (u32 pixel indices, composite widths, Kotlin and
/// Java byte arrays) relies on staying below it.
pub const max_pixels: usize = 16384 * 16384;
pub const max_channel: u8 = 255;

/// A pixel as four 8-bit channels.
pub const Rgba = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8,

    pub fn eql(self: Rgba, other: Rgba) bool {
        return self.r == other.r and self.g == other.g and self.b == other.b and self.a == other.a;
    }

    /// Packs the pixel as 0xRRGGBBAA, which sorts colors deterministically.
    pub fn pack(self: Rgba) u32 {
        return (@as(u32, self.r) << 24) | (@as(u32, self.g) << 16) | (@as(u32, self.b) << 8) | self.a;
    }

    pub fn unpack(value: u32) Rgba {
        return .{
            .r = @truncate(value >> 24),
            .g = @truncate(value >> 16),
            .b = @truncate(value >> 8),
            .a = @truncate(value),
        };
    }
};

/// Straight (non-premultiplied) RGBA8 pixels in row-major order, sRGB assumed.
pub const Image = struct {
    width: u32,
    height: u32,
    pixels: []u8,

    pub fn init(gpa: Allocator, width: u32, height: u32) !Image {
        const len = try byteLength(width, height);
        const pixels = try gpa.alloc(u8, len);
        @memset(pixels, 0);
        return .{ .width = width, .height = height, .pixels = pixels };
    }

    /// Copies caller-owned RGBA8 bytes into a new image.
    pub fn fromRgba(gpa: Allocator, width: u32, height: u32, rgba: []const u8) !Image {
        const len = try byteLength(width, height);
        if (rgba.len != len) return error.InvalidPixelBuffer;
        return .{ .width = width, .height = height, .pixels = try gpa.dupe(u8, rgba) };
    }

    pub fn clone(self: Image, gpa: Allocator) !Image {
        return .{ .width = self.width, .height = self.height, .pixels = try gpa.dupe(u8, self.pixels) };
    }

    pub fn deinit(self: *Image, gpa: Allocator) void {
        gpa.free(self.pixels);
        self.* = undefined;
    }

    pub fn pixelCount(self: Image) usize {
        return @as(usize, self.width) * self.height;
    }

    pub fn index(self: Image, x: usize, y: usize) usize {
        return (y * self.width + x) * channels;
    }

    pub fn contains(self: Image, x: i64, y: i64) bool {
        return x >= 0 and y >= 0 and x < self.width and y < self.height;
    }

    pub fn get(self: Image, x: usize, y: usize) Rgba {
        const i = self.index(x, y);
        return .{ .r = self.pixels[i + red], .g = self.pixels[i + green], .b = self.pixels[i + blue], .a = self.pixels[i + alpha] };
    }

    pub fn set(self: Image, x: usize, y: usize, c: Rgba) void {
        const i = self.index(x, y);
        self.pixels[i + red] = c.r;
        self.pixels[i + green] = c.g;
        self.pixels[i + blue] = c.b;
        self.pixels[i + alpha] = c.a;
    }

    /// Source-over blend of `c` with coverage `amount` in [0, 1] onto an opaque destination.
    pub fn blend(self: Image, x: usize, y: usize, c: Rgba, amount: f32) void {
        const i = self.index(x, y);
        const a = amount * (@as(f32, @floatFromInt(c.a)) / @as(f32, @floatFromInt(max_channel)));
        inline for (.{ red, green, blue }, .{ c.r, c.g, c.b }) |channel, value| {
            const dst: f32 = @floatFromInt(self.pixels[i + channel]);
            const src: f32 = @floatFromInt(value);
            self.pixels[i + channel] = @intFromFloat(@round(dst + (src - dst) * a));
        }
        self.pixels[i + alpha] = opaque_alpha;
    }

    pub fn fill(self: Image, c: Rgba) void {
        var i: usize = 0;
        while (i < self.pixels.len) : (i += channels) {
            self.pixels[i + red] = c.r;
            self.pixels[i + green] = c.g;
            self.pixels[i + blue] = c.b;
            self.pixels[i + alpha] = c.a;
        }
    }
};

fn byteLength(width: u32, height: u32) !usize {
    if (width == 0 or height == 0) return error.EmptyImage;
    const count = std.math.mul(usize, width, height) catch return error.ImageTooLarge;
    if (count > max_pixels) return error.ImageTooLarge;
    return count * channels;
}

test "pack and unpack round-trip" {
    const c: Rgba = .{ .r = 1, .g = 2, .b = 3, .a = 4 };
    try std.testing.expect(Rgba.unpack(c.pack()).eql(c));
}
