import CoreGraphics
import Foundation
import ImageIO

/// What Settings can ask of every picture that leaves BetterShot, and the two changes to a capture itself.
@main
enum CaptureFinishCheck {
    static func main() throws {
        try checkScaleComesFromTheFile()
        checkReduction()
        checkColors()
        checkBorder()
        checkMenuBarStrip()
        checkEvenMargins()
        print("capture finish: 1x size from the file's own resolution, sRGB, border, menu bar strip, even margins")
    }

    private static func checkScaleComesFromTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CaptureFinishCheck-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        precondition(CaptureFinish.pixelsPerPoint(ofFileAt: url) == 1, "a missing file")
        let scales: [(dpi: Double?, scale: Int)] = [(nil, 1), (72, 1), (96, 1), (143.99, 2), (144, 2), (216, 3), (300, 1)]
        for (dpi, scale) in scales {
            try ImageFileWriter.write(picture(8, 6) { _ in }, to: url, as: .png, quality: 1, dpi: dpi)
            let found = CaptureFinish.pixelsPerPoint(ofFileAt: url)
            precondition(found == scale, "\(dpi ?? 0) dpi must mean \(scale), not \(found)")
        }
    }

    private static func checkReduction() {
        // One-pixel stripes on the left tell averaging from dropping every other pixel.
        let image = picture(41, 31) { context in
            context.setFillColor(gray(1))
            context.fill(CGRect(x: 0, y: 0, width: 41, height: 31))
            context.setFillColor(gray(0))
            for x in stride(from: 0, to: 20, by: 2) { context.fill(CGRect(x: x, y: 0, width: 1, height: 31)) }
        }
        precondition(CaptureFinish().apply(to: image) === image, "Without a change the picture is the same one")
        precondition(!CaptureFinish().isActive && CaptureFinish().dpi == nil)

        let finish = CaptureFinish(reduction: 2)
        let half = finish.apply(to: image)!
        precondition(finish.dpi == 72 && half.width == 21 && half.height == 16, "Odd sizes round up")
        precondition((90...165).contains(pixel(half, 5, 8)[0]), "Halving must mix neighbors, got \(pixel(half, 5, 8))")
        precondition(pixel(half, 16, 8)[0] > 250, "A plain area stays as it is, got \(pixel(half, 16, 8))")
    }

    private static func checkColors() {
        let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!, sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let color = CGColor(colorSpace: displayP3, components: [0.7, 0.4, 0.3, 1])!
        let image = picture(6, 6, displayP3) { context in
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 6, height: 6))
        }
        let converted = CaptureFinish(convertsToSRGB: true).apply(to: image)!
        precondition(converted.colorSpace?.name == CGColorSpace.sRGB)
        let expected = color.converted(to: sRGB, intent: .defaultIntent, options: nil)!.components!.map { Int(($0 * 255).rounded()) }
        precondition(zip(pixel(converted, 3, 3), expected).allSatisfy { abs($0 - $1) <= 2 },
                     "The colors must look the same, expected \(expected), got \(pixel(converted, 3, 3))")
        precondition(CaptureFinish(reduction: 2).apply(to: image)!.colorSpace?.name == CGColorSpace.displayP3,
                     "Without the setting a picture keeps its own color space")
    }

    private static func checkBorder() {
        let border = CaptureFinish(addsBorder: true)
        for (ground, line) in [(CGFloat(0), 64), (1, 191)] {
            let bordered = border.apply(to: picture(9, 7) { context in
                context.setFillColor(gray(ground))
                context.fill(CGRect(x: 0, y: 0, width: 9, height: 7))
            })!
            for (x, y) in [(0, 0), (4, 0), (8, 3), (4, 6)] {
                let edge = pixel(bordered, x, y)
                precondition(abs(edge[0] - line) <= 2 && edge[3] == 255, "The line must show on \(ground), got \(edge)")
            }
            precondition(pixel(bordered, 1, 1)[0] == Int(ground * 255), "The line is one pixel wide")
        }

        // A window in its shadow: the line follows the window, and the shadow gets none.
        let window = picture(20, 20) { context in
            context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0, 0, 0, 0.2])!)
            context.fill(CGRect(x: 2, y: 2, width: 16, height: 16))
            context.setBlendMode(.copy)
            context.setFillColor(gray(1))
            context.fill(CGRect(x: 6, y: 6, width: 8, height: 8))
        }
        let framed = border.apply(to: window)!
        precondition(pixel(framed, 0, 0) == [0, 0, 0, 0], "Clear pixels stay clear")
        precondition(pixel(framed, 4, 10) == pixel(window, 4, 10), "A shadow gets no line inside")
        precondition(pixel(framed, 6, 10)[0] < 220 && pixel(framed, 7, 10)[0] == 255,
                     "The line runs along the window, got \(pixel(framed, 6, 10)) and \(pixel(framed, 7, 10))")
    }

    private static func checkMenuBarStrip() {
        func screen(strip: CGFloat) -> CGImage {
            picture(20, 16) { context in
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 16))
                context.setFillColor(gray(strip))
                context.fill(CGRect(x: 0, y: 12, width: 20, height: 4))
            }
        }
        let trimmed = CapturePixels.withoutTop(4, of: screen(strip: 1), onlyIfBlack: false)!
        precondition(trimmed.width == 20 && trimmed.height == 12 && pixel(trimmed, 0, 0) == [0, 0, 255, 255],
                     "The menu bar goes, and the row below it stays")
        precondition(CapturePixels.withoutTop(4, of: screen(strip: 1), onlyIfBlack: true) == nil,
                     "A strip that shows something stays")
        precondition(CapturePixels.withoutTop(4, of: screen(strip: 0), onlyIfBlack: true)?.height == 12)
        precondition(CapturePixels.withoutTop(0, of: screen(strip: 0), onlyIfBlack: true) == nil)
        precondition(CapturePixels.withoutTop(16, of: screen(strip: 0), onlyIfBlack: true) == nil, "Never the whole picture")
    }

    private static func checkEvenMargins() {
        // macOS puts more shadow below a window than above it: 12 left and right, 6 above, 24 below.
        let capture = picture(100, 80) { context in
            context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
            context.fill(CGRect(x: 12, y: 24, width: 76, height: 50))
        }
        let even = CapturePixels.withEvenMargins(capture)!
        precondition(even.width == 76 + 48 && even.height == 50 + 48, "got \(even.width) x \(even.height)")
        for (x, y, isWindow) in [(24, 24, true), (99, 73, true), (23, 40, false), (100, 40, false), (50, 23, false), (50, 74, false)] {
            precondition(pixel(even, x, y) == (isWindow ? [0, 255, 0, 255] : [0, 0, 0, 0]),
                         "The window must lie in the middle with sharp edges, got \(pixel(even, x, y)) at \(x), \(y)")
        }
        precondition(CapturePixels.withEvenMargins(even) == nil, "Even margins need no change")
        let plain = picture(10, 10) { context in
            context.setFillColor(gray(1))
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        precondition(CapturePixels.withEvenMargins(plain) == nil, "Neither does a window without a shadow")
        precondition(CapturePixels.withEvenMargins(picture(10, 10) { _ in }) == nil, "Nor a picture without a window")
    }

    // MARK: - Pictures

    private static func gray(_ level: CGFloat) -> CGColor { CGColor(srgbRed: level, green: level, blue: level, alpha: 1) }

    private static func picture(_ width: Int, _ height: Int, _ space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
                                draw: (CGContext) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(context)
        return context.makeImage()!
    }

    /// Red, green, blue, and alpha as stored, counted from the upper left corner.
    private static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        defer { withExtendedLifetime(context) {} }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self) + y * context.bytesPerRow + x * 4
        return (0..<4).map { Int(bytes[$0]) }
    }
}
