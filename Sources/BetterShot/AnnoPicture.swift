import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// The file of a picture that lies on the canvas as an object.
///
/// Shapes carry it by value, so undo, the clipboard, and a second window need no shared store; `Data`
/// shares its bytes. The hash stands for those bytes when shapes are compared or saved, which lets a
/// document keep equal pictures once.
nonisolated struct AnnoPicture: Codable, Equatable {
    /// A larger file is refused, because every saved copy of the document has to carry it.
    static let maximumFileSize = 200 * 1024 * 1024
    /// The longer edge a picture is decoded to on the canvas. Exports take every pixel they need.
    // ponytail: a picture zoomed past this looks softer on the canvas; decode visible tiles if that matters.
    static let maximumCanvasPixels: CGFloat = 4096

    let hash: String
    /// Empty only between reading a shape and giving it back its file (`withPictures(from:)`).
    let data: Data

    init(data: Data) {
        self.data = data
        hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a file that someone chose, dropped, or copied. Throws when it can't be used as a picture.
    init(contentsOf url: URL) throws {
        let url = url.resolvingSymlinksInPath()
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= Self.maximumFileSize else {
            throw AnnotationImageComposer.Failure.fileTooLarge
        }
        self.init(data: try Data(contentsOf: url))
        try check()
    }

    /// Throws when the file is no picture, or one that would take too much memory to draw.
    func check() throws {
        guard let size = pixelSize else { throw AnnotationImageComposer.Failure.unreadable }
        guard size.width * size.height <= AnnotationPictureLayout.maximumPixels else {
            throw AnnotationImageComposer.Failure.tooLarge
        }
    }

    init(from decoder: Decoder) throws {
        hash = try decoder.singleValueContainer().decode(String.self)
        data = Data()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hash)
    }

    static func == (lhs: AnnoPicture, rhs: AnnoPicture) -> Bool { lhs.hash == rhs.hash }

    // MARK: - Pixels

    /// The upright size in pixels, or nil when the file can't be read as a picture.
    var pixelSize: CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, Self.sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, Self.sourceOptions) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width >= 1, height >= 1 else { return nil }
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The upright picture with at least `pixels` along its longer edge, unless the file has fewer.
    /// Decoded sizes go up in powers of two, so moving, resizing, and zooming reuse them.
    func image(longEdge pixels: CGFloat) -> CGImage? {
        var size = 256
        while CGFloat(size) < pixels, size < 1 << 16 { size *= 2 }
        let key = "\(hash)-\(size)" as NSString
        if let image = Self.decoded.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithData(data as CFData, Self.sourceOptions),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: size
              ] as CFDictionary) else { return nil }
        Self.decoded.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    private static var sourceOptions: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    /// NSCache is thread-safe and lets go under memory pressure.
    nonisolated(unsafe) private static let decoded: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 256 * 1024 * 1024
        return cache
    }()
}
