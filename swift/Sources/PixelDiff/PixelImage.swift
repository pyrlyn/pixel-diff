import CPixelDiff
import CoreGraphics
import Foundation
import ImageIO

/// An RGBA8 (straight alpha, sRGB) image owned by the Zig core.
public final class PixelImage: @unchecked Sendable {
    // Immutable after init; the core never mutates an image, so sharing is safe.
    let handle: OpaquePointer

    public let width: Int
    public let height: Int

    /// Checks a positive pixel rectangle without clipping or numeric truncation.
    public func contains(_ rect: PixelRect) -> Bool {
        guard let x = Int32(exactly: rect.x), let y = Int32(exactly: rect.y),
              let width = Int32(exactly: rect.width), let height = Int32(exactly: rect.height) else { return false }
        return pd_image_rect_fits(handle, pd_rect(x: x, y: y, width: width, height: height))
    }

    public static let bytesPerPixel = 4
    static let bitsPerComponent = 8
    static let maxChannel = 255

    private init(handle: OpaquePointer) {
        self.handle = handle
        width = Int(pd_image_width(handle))
        height = Int(pd_image_height(handle))
    }

    deinit { pd_image_free(handle) }

    /// Copies straight RGBA8 bytes (`width * height * 4`).
    public convenience init(rgba: [UInt8], width: Int, height: Int) throws {
        guard let coreWidth = UInt32(exactly: width), let coreHeight = UInt32(exactly: height) else {
            throw PixelDiffError.imageConversionFailed("image size \(width)x\(height) is out of range")
        }
        var out: OpaquePointer?
        let status = rgba.withUnsafeBufferPointer { buffer in
            pd_image_from_rgba(coreWidth, coreHeight, buffer.baseAddress, buffer.count, &out)
        }
        try Core.check(status)
        self.init(handle: out!)
    }

    /// Decodes PNG bytes with the core decoder (lossless; embedded color profiles are ignored).
    public convenience init(pngData: Data) throws {
        var out: OpaquePointer?
        let status = pngData.withUnsafeBytes { raw in
            pd_image_decode_png(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &out)
        }
        try Core.check(status)
        self.init(handle: out!)
    }

    /// Converts any CGImage to sRGB RGBA8 with straight alpha.
    ///
    /// Color-managed: Display P3 and other profiles are converted to sRGB by CoreGraphics.
    /// Opaque pixels are exact. Translucent pixels go through a premultiplied 8-bit context, so
    /// their color loses precision as alpha drops: at alpha 16 a channel moves by up to about 8
    /// steps, at alpha 1 only "zero or full" survives. Use `init(rgba:width:height:)` when exact
    /// translucent colors matter.
    public convenience init(cgImage: CGImage) throws {
        let rgba = try PixelImage.srgbPixels(of: cgImage)
        try self.init(rgba: rgba, width: cgImage.width, height: cgImage.height)
    }

    /// Loads a PNG (or any ImageIO format) file.
    ///
    /// PNGs without an embedded non-sRGB color profile use the lossless core decoder; images
    /// with another profile (for example Display P3) are converted to sRGB via CoreGraphics.
    public static func load(contentsOf url: URL) throws -> PixelImage {
        guard FileManager.default.fileExists(atPath: url.path) else { throw PixelDiffError.fileNotFound(url.path) }
        let data = try Data(contentsOf: url)
        return try load(data: data, name: url.lastPathComponent)
    }

    static func load(data: Data, name: String) throws -> PixelImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw PixelDiffError.imageConversionFailed("\(name) is not an image")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let profile = properties[kCGImagePropertyProfileName] as? String
        let isPNG = (CGImageSourceGetType(source) as String?) == "public.png"
        if isPNG, profile == nil || profile == srgbProfileName {
            return try PixelImage(pngData: data)
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PixelDiffError.imageConversionFailed("could not decode \(name)")
        }
        return try PixelImage(cgImage: image)
    }

    static let srgbProfileName = "sRGB IEC61966-2.1"

    /// Straight RGBA8 pixel bytes, row-major.
    public var rgba: [UInt8] {
        let count = width * height * Self.bytesPerPixel
        guard let pointer = pd_image_pixels(handle) else { return [] }
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }

    /// PNG compression effort; both are lossless and deterministic.
    public enum Compression: Sendable {
        /// Smaller files; used for baselines.
        case standard
        /// Faster; used for diff artifacts.
        case fast

        var raw: pd_png_compression { self == .fast ? PD_PNG_FAST : PD_PNG_DEFAULT }
    }

    /// Lossless PNG encoding by the core (no metadata, deterministic).
    public func pngData(compression: Compression = .standard) throws -> Data {
        var buffer = pd_buffer()
        try Core.check(pd_image_encode_png(handle, compression.raw, &buffer))
        return Core.take(&buffer)
    }

    /// A CGImage view of the pixels (sRGB, straight alpha).
    public func makeCGImage() -> CGImage? {
        let data = Data(rgba) as CFData
        guard let provider = CGDataProvider(data: data), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: Self.bitsPerComponent,
            bitsPerPixel: Self.bitsPerComponent * Self.bytesPerPixel,
            bytesPerRow: width * Self.bytesPerPixel,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    static func srgbPixels(of image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { throw PixelDiffError.imageConversionFailed("empty image") }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw PixelDiffError.imageConversionFailed("sRGB color space unavailable")
        }
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: bitsPerComponent,
                bytesPerRow: bytesPerRow, space: space, bitmapInfo: info
            ) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw PixelDiffError.imageConversionFailed("could not create an sRGB bitmap context") }
        unpremultiply(&pixels)
        return pixels
    }

    private static let alphaOffset = 3

    static func unpremultiply(_ pixels: inout [UInt8]) {
        pixels.withUnsafeMutableBufferPointer { buffer in
            var i = 0
            while i < buffer.count {
                let alpha = Int(buffer[i + alphaOffset])
                if alpha > 0, alpha < maxChannel {
                    for channel in 0..<alphaOffset {
                        let value = (Int(buffer[i + channel]) * maxChannel + alpha / 2) / alpha
                        buffer[i + channel] = UInt8(min(value, maxChannel))
                    }
                }
                i += bytesPerPixel
            }
        }
    }
}

enum Core {
    static func check(_ status: pd_status) throws {
        guard status != PD_OK else { return }
        let message = String(cString: pd_status_message(status))
        throw PixelDiffError.core(status: Int32(bitPattern: status.rawValue), message: message)
    }

    /// Copies a core-owned buffer into `Data` and frees it.
    static func take(_ buffer: inout pd_buffer) -> Data {
        defer { pd_buffer_free(&buffer) }
        guard let data = buffer.data, buffer.len > 0 else { return Data() }
        return Data(bytes: data, count: buffer.len)
    }

    static var version: String { String(cString: pd_version()) }
}
