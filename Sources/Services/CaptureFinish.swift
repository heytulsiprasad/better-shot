import CoreGraphics
import Foundation
import ImageIO

/// The last step before a picture becomes a file. The card, the saved file, the clipboard, uploads, and every
/// export from the editor go through it, so they all show the same picture.
nonisolated struct CaptureFinish: Equatable, Sendable {
    /// Pixels that become one: 2 turns a Retina picture into its 1x size, and 1 keeps every pixel.
    var reduction = 1
    var convertsToSRGB = false
    var addsBorder = false

    var isActive: Bool { self != CaptureFinish() }

    /// A reduced picture has one pixel for each point again. Any other picture states no resolution.
    var dpi: Double? { reduction > 1 ? 72 : nil }

    /// 2 for a capture of a Retina display, as the file itself says. A resolution that is no whole multiple of
    /// 72, such as the 300 of a scan, does not come from a display.
    static func pixelsPerPoint(ofFileAt url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let dpi = ImageFileWriter.dpi(of: source) else { return 1 }
        let scale = (dpi / 72).rounded()
        return (2...3).contains(scale) && abs(dpi / 72 - scale) < 0.02 ? Int(scale) : 1
    }

    func apply(to image: CGImage) -> CGImage? {
        guard isActive else { return image }
        let width = max(1, Int((Double(image.width) / Double(reduction)).rounded()))
        let height = max(1, Int((Double(image.height) / Double(reduction)).rounded()))
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        func makeContext(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        let own = convertsToSRGB ? nil : image.colorSpace.flatMap { $0.model == .rgb ? makeContext($0) : nil }
        guard let context = own ?? makeContext(sRGB) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if addsBorder { Self.drawBorder(in: context) }
        return context.makeImage()
    }

    /// One pixel wide, inside the picture, and half as strong as the picture, so it shows on light and on dark.
    /// It follows the outline: a window keeps its round corners, and a soft shadow gets no line.
    private static func drawBorder(in context: CGContext) {
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let (width, height, row) = (context.width, context.height, context.bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = y * row + x * 4
                let alpha = Int(pixels[pixel + 3])
                guard alpha > 0 else { continue }
                let sides = min(x > 0 ? pixels[pixel - 1] : 0, x + 1 < width ? pixels[pixel + 7] : 0)
                let ends = min(y > 0 ? pixels[pixel + 3 - row] : 0, y + 1 < height ? pixels[pixel + 3 + row] : 0)
                let edge = alpha - Int(min(sides, ends))
                guard edge > 0 else { continue }
                for channel in pixel..<(pixel + 3) {
                    pixels[channel] = UInt8((Int(pixels[channel]) * (510 - edge) + alpha * edge / 2) / 510)
                }
            }
        }
    }
}

/// Changes to a capture itself, which the editor then gets as well. Each one gives nil when there is nothing
/// to change.
nonisolated enum CapturePixels {
    /// The capture without its top rows, which hold the menu bar or the strip beside a notch. `onlyIfBlack`
    /// leaves a strip alone that shows something.
    static func withoutTop(_ rows: Int, of image: CGImage, onlyIfBlack: Bool) -> CGImage? {
        guard rows > 0, rows < image.height else { return nil }
        let strip = CGRect(x: 0, y: 0, width: image.width, height: rows)
        if onlyIfBlack, image.cropping(to: strip).map(isBlack) != true { return nil }
        return image.cropping(to: CGRect(x: 0, y: rows, width: image.width, height: image.height - rows))
    }

    private static func isBlack(_ image: CGImage) -> Bool {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<image.height).allSatisfy { y in
            (0..<image.width).allSatisfy { pixels[y * context.bytesPerRow + $0] <= 2 }
        }
    }

    /// macOS draws a window's shadow lower than the window, so a capture has a wide bottom margin and a narrow
    /// top one. This widens the narrow margins with clear pixels, which puts the window in the middle.
    static func withEvenMargins(_ image: CGImage) -> CGImage? {
        let (width, height) = (image.width, image.height)
        func makeContext(width: Int, height: Int) -> CGContext? {
            let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
            return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let scan = makeContext(width: width, height: height) else { return nil }
        scan.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = scan.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // The shadow stays well below this, and a window's middle lies above it.
        func isWindow(_ x: Int, _ y: Int) -> Bool { pixels[y * scan.bytesPerRow + x * 4 + 3] > 191 }
        guard let left = (0..<width).first(where: { isWindow($0, height / 2) }),
              let right = (0..<width).last(where: { isWindow($0, height / 2) }),
              let top = (0..<height).first(where: { isWindow(width / 2, $0) }),
              let bottom = (0..<height).last(where: { isWindow(width / 2, $0) }) else { return nil }
        let margin = max(left, width - 1 - right, top, height - 1 - bottom)
        let size = (width: right - left + 1 + 2 * margin, height: bottom - top + 1 + 2 * margin)
        guard size != (width, height), let context = makeContext(width: size.width, height: size.height) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: margin - left, y: margin - (height - 1 - bottom), width: width, height: height))
        return context.makeImage()
    }
}
