import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(libwebp)
import Accelerate
import libwebp
#endif

/// Writes one picture as a file, in every format that BetterShot offers. ImageIO does the work, except for
/// WebP: macOS reads WebP but cannot write it.
nonisolated enum ImageFileWriter {
    /// The format cannot hold this picture. Another format may.
    nonisolated struct FormatError: LocalizedError {
        let type: UTType

        var errorDescription: String? {
            let name = type.preferredFilenameExtension?.uppercased() ?? "this format"
            let limit = type == .webP ? " A WebP picture has at most 16383 pixels on each side." : ""
            return "The picture could not be written as \(name).\(limit) Choose another format in Settings \u{203A} General."
        }
    }

    private static let encoders = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    static func canWrite(_ type: UTType) -> Bool {
        #if canImport(libwebp)
        if type == .webP { return true }
        #endif
        return encoders.contains(type.identifier)
    }

    /// `quality` runs from 0 to 1 and does nothing to a PNG. `dpi` goes into the file when it is given.
    static func write(_ image: CGImage, to url: URL, as type: UTType, quality: Double, dpi: Double? = nil) throws {
        #if canImport(libwebp)
        if type == .webP { return try webPData(of: image, quality: quality).write(to: url) }
        #endif
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw FormatError(type: type)
        }
        var options: [CFString: Any] = [:]
        if type != .png { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if let dpi {
            options[kCGImagePropertyDPIWidth] = dpi
            options[kCGImagePropertyDPIHeight] = dpi
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FormatError(type: type) }
    }

    /// Pixels per inch as the file states them. macOS writes 144 into the captures of a Retina display.
    static func dpi(of source: CGImageSource) -> Double? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
    }

    #if canImport(libwebp)
    /// Always sRGB, because the file carries no profile and browsers then assume sRGB. Lossless at full quality.
    private static func webPData(of image: CGImage, quality: Double) throws -> Data {
        guard max(image.width, image.height) <= Int(WEBP_MAX_DIMENSION),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue))
        else { throw FormatError(type: .webP) }
        let pixels = try vImage_Buffer(cgImage: image, format: format)
        defer { pixels.free() }

        let bytes = pixels.data.assumingMemoryBound(to: UInt8.self)
        let (width, height, stride) = (Int32(image.width), Int32(image.height), Int32(pixels.rowBytes))
        var output: UnsafeMutablePointer<UInt8>?
        defer { WebPFree(output) }
        let count = quality >= 1
            ? WebPEncodeLosslessRGBA(bytes, width, height, stride, &output)
            : WebPEncodeRGBA(bytes, width, height, stride, Float(quality * 100), &output)
        guard count > 0, let output else { throw FormatError(type: .webP) }
        return Data(bytes: output, count: count)
    }
    #endif
}
