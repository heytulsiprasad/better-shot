import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes a new picture out of pictures that lie on a canvas. The sources stay as they are.
nonisolated enum AnnotationImageComposer {
    struct Layer {
        let image: CGImage
        /// Where the image lies on the canvas, in pixels from the top left.
        let rect: CGRect
    }

    enum Failure: LocalizedError {
        case tooLarge, fileTooLarge, unreadable, notWritten

        var errorDescription: String? {
            switch self {
            case .tooLarge: "The picture has more pixels than BetterShot can edit."
            case .fileTooLarge: "The picture’s file is larger than \(AnnoPicture.maximumFileSize >> 20) MB."
            case .unreadable: "The file can’t be read as a picture."
            case .notWritten: "The new picture can’t be saved. Check the free space on your Mac and try again."
            }
        }
    }

    static func image(at url: URL) throws -> CGImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options) else { throw Failure.unreadable }
        return image
    }

    /// Draws the layers on a canvas of `size`, with the colours and the depth of the first one. What they
    /// leave free gets `fill` or stays transparent. The new picture has as many pixels to a point as
    /// `capture` says it has.
    static func compose(
        _ layers: [Layer], on size: CGSize, fill: CGColor? = nil, keepingResolutionOf capture: URL? = nil
    ) throws -> URL {
        guard let first = layers.first, size.width >= 1, size.height >= 1,
              size.width * size.height <= AnnotationPictureLayout.maximumPixels,
              let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height),
                bitsPerComponent: first.image.bitsPerComponent > 8 ? 16 : 8, bytesPerRow: 0,
                space: AnnotationRenderer.exportColorSpace(for: first.image),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { throw Failure.tooLarge }

        if let fill {
            context.setFillColor(fill)
            context.fill(CGRect(origin: .zero, size: size))
        }
        // A picture replaces what is under it, so its own transparent parts stay transparent.
        context.setBlendMode(.copy)
        for layer in layers {
            let isPixelExact = layer.rect.size == CGSize(width: layer.image.width, height: layer.image.height)
            context.interpolationQuality = isPixelExact ? .none : .high
            context.draw(layer.image, in: CGRect(
                x: layer.rect.minX, y: size.height - layer.rect.maxY,
                width: layer.rect.width, height: layer.rect.height
            ))
        }

        let url = ScreenshotFileNaming.scratchURL("Canvas", extension: "png")
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil
              ) else { throw Failure.notWritten }
        CGImageDestinationAddImage(destination, image, capture.flatMap(resolution(of:)))
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw Failure.notWritten
        }
        return url
    }

    /// The picture at another size. It states no resolution, because its pixels were chosen as they are.
    static func resized(_ url: URL, to size: CGSize) throws -> URL {
        try compose([Layer(image: image(at: url), rect: CGRect(origin: .zero, size: size))], on: size)
    }

    private static func resolution(of url: URL) -> CFDictionary? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        return properties.filter { [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight].contains($0.key) } as CFDictionary
    }
}
