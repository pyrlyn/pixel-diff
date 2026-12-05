//! Color math: pixelmatch-style YIQ deltas and CIE76 deltaE in CIELAB.
const std = @import("std");
const img = @import("image.zig");
const Image = img.Image;
const Rgba = img.Rgba;

/// Largest possible YIQ delta between two colors (pixelmatch's normalization constant).
pub const max_yiq_delta: f64 = 35215.0;

const y_r = 0.29889531;
const y_g = 0.58662247;
const y_b = 0.11448223;
const i_r = 0.59597799;
const i_g = -0.27417610;
const i_b = -0.32180189;
const q_r = 0.21147017;
const q_g = -0.52261711;
const q_b = 0.31114694;
const weight_y = 0.5053;
const weight_i = 0.299;
const weight_q = 0.1957;

/// Translucent pixels are composited over a deterministic two-tone background
/// pattern so that differences hidden by alpha still register (as in pixelmatch).
const pattern_low = 48.0;
const pattern_span = 159.0;
const golden_ratio = 1.618033988749895;
const golden_ratio_squared = 2.618033988749895;
const max_channel_f: f64 = @floatFromInt(img.max_channel);

/// Signed perceptual delta between two pixels. The sign is negative when the
/// second color is lighter. With `y_only` only the luma difference is returned.
pub fn delta(a: Rgba, b: Rgba, pattern_seed: usize, y_only: bool) f64 {
    if (a.eql(b)) return 0;
    var dr: f64 = @as(f64, @floatFromInt(a.r)) - @as(f64, @floatFromInt(b.r));
    var dg: f64 = @as(f64, @floatFromInt(a.g)) - @as(f64, @floatFromInt(b.g));
    var db: f64 = @as(f64, @floatFromInt(a.b)) - @as(f64, @floatFromInt(b.b));
    if (a.a < img.opaque_alpha or b.a < img.opaque_alpha) {
        const seed: f64 = @floatFromInt(pattern_seed);
        const rb = pattern_low + pattern_span * @as(f64, @floatFromInt(pattern_seed % 2));
        const gb = pattern_low + pattern_span * @mod(@floor(seed / golden_ratio), 2);
        const bb = pattern_low + pattern_span * @mod(@floor(seed / golden_ratio_squared), 2);
        const a1: f64 = @floatFromInt(a.a);
        const a2: f64 = @floatFromInt(b.a);
        const da = a1 - a2;
        dr = (@as(f64, @floatFromInt(a.r)) * a1 - @as(f64, @floatFromInt(b.r)) * a2 - rb * da) / max_channel_f;
        dg = (@as(f64, @floatFromInt(a.g)) * a1 - @as(f64, @floatFromInt(b.g)) * a2 - gb * da) / max_channel_f;
        db = (@as(f64, @floatFromInt(a.b)) * a1 - @as(f64, @floatFromInt(b.b)) * a2 - bb * da) / max_channel_f;
    }
    const y = dr * y_r + dg * y_g + db * y_b;
    if (y_only) return y;
    const i = dr * i_r + dg * i_g + db * i_b;
    const q = dr * q_r + dg * q_g + db * q_b;
    const d = weight_y * y * y + weight_i * i * i + weight_q * q * q;
    return if (y > 0) -d else d;
}

/// Maximum squared delta that still counts as "same" for a 0..1 threshold.
pub fn maxDeltaFor(threshold: f64) f64 {
    return max_yiq_delta * threshold * threshold;
}

/// Grayscale luma (Rec. 601) of a pixel, 0..255.
pub fn luma(c: Rgba) f64 {
    return @as(f64, @floatFromInt(c.r)) * y_r + @as(f64, @floatFromInt(c.g)) * y_g + @as(f64, @floatFromInt(c.b)) * y_b;
}

// sRGB -> CIELAB (D65), used for deltaE reporting.
const srgb_linear_cutoff = 0.04045;
const srgb_linear_slope = 12.92;
const srgb_offset = 0.055;
const srgb_scale = 1.055;
const srgb_gamma = 2.4;
const d65_x = 0.95047;
const d65_y = 1.0;
const d65_z = 1.08883;
const lab_epsilon = 216.0 / 24389.0;
const lab_kappa = 24389.0 / 27.0;
const lab_l_scale = 116.0;
const lab_l_offset = 16.0;
const lab_a_scale = 500.0;
const lab_b_scale = 200.0;

/// Linear sRGB to CIE XYZ (D65) matrix.
const srgb_to_xyz = [3][3]f64{
    .{ 0.4124564, 0.3575761, 0.1804375 },
    .{ 0.2126729, 0.7151522, 0.0721750 },
    .{ 0.0193339, 0.1191920, 0.9503041 },
};

pub const Lab = struct { l: f64, a: f64, b: f64 };

fn linearize(channel: u8) f64 {
    const c = @as(f64, @floatFromInt(channel)) / max_channel_f;
    return if (c <= srgb_linear_cutoff) c / srgb_linear_slope else std.math.pow(f64, (c + srgb_offset) / srgb_scale, srgb_gamma);
}

fn labF(t: f64) f64 {
    return if (t > lab_epsilon) std.math.cbrt(t) else (lab_kappa * t + lab_l_offset) / lab_l_scale;
}

pub fn toLab(c: Rgba) Lab {
    const r = linearize(c.r);
    const g = linearize(c.g);
    const b = linearize(c.b);
    const x = (r * srgb_to_xyz[0][0] + g * srgb_to_xyz[0][1] + b * srgb_to_xyz[0][2]) / d65_x;
    const y = (r * srgb_to_xyz[1][0] + g * srgb_to_xyz[1][1] + b * srgb_to_xyz[1][2]) / d65_y;
    const z = (r * srgb_to_xyz[2][0] + g * srgb_to_xyz[2][1] + b * srgb_to_xyz[2][2]) / d65_z;
    const fx = labF(x);
    const fy = labF(y);
    const fz = labF(z);
    return .{ .l = lab_l_scale * fy - lab_l_offset, .a = lab_a_scale * (fx - fy), .b = lab_b_scale * (fy - fz) };
}

/// CIE76 color difference (Euclidean distance in CIELAB). Alpha is ignored.
pub fn deltaE(a: Rgba, b: Rgba) f64 {
    const la = toLab(a);
    const lb = toLab(b);
    return std.math.sqrt((la.l - lb.l) * (la.l - lb.l) + (la.a - lb.a) * (la.a - lb.a) + (la.b - lb.b) * (la.b - lb.b));
}

const testing = std.testing;

test "identical colors have zero delta" {
    const c: Rgba = .{ .r = 10, .g = 20, .b = 30, .a = 255 };
    try testing.expectEqual(@as(f64, 0), delta(c, c, 0, false));
    try testing.expectEqual(@as(f64, 0), deltaE(c, c));
}

test "black versus white is a pure luma delta" {
    const black: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    const white: Rgba = .{ .r = 255, .g = 255, .b = 255, .a = 255 };
    const d = delta(black, white, 0, false);
    try testing.expectApproxEqRel(weight_y * max_channel_f * max_channel_f, d, 1e-6);
    try testing.expect(d <= max_yiq_delta);
    try testing.expectApproxEqAbs(@as(f64, 100), deltaE(black, white), 1e-2);
}
