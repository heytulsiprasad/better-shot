import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct RecordingGIFCheck {
    static func main() {
        checkDelays()
        checkSizes()
        checkChangedArea()
        checkFile()
        print("GIF delays add up to the recording, and the written file decodes picture by picture")
    }

    /// The frames of a GIF must last as long as the recording, at every frame rate.
    static func checkDelays() {
        for rate in RecordingGIFSettings.frameRates {
            for duration in [0.04, 1, 3.33, 61.27] {
                let count = max(1, Int((duration * Double(rate)).rounded()))
                var clock = RecordingGIFClock()
                var delays = (1...count).map { clock.delay(until: min(Double($0) / Double(rate), duration)) }
                delays.append(clock.delay(until: duration))
                precondition(delays.reduce(0, +) == Int((duration * 100).rounded()),
                             "\(rate) fps over \(duration) s lasts \(delays.reduce(0, +))/100 s")
                precondition(delays.dropLast(2).allSatisfy { abs(Double($0) - 100 / Double(rate)) < 1 },
                             "the rounding error is spread over the frames at \(rate) fps")
            }
        }
    }

    static func checkSizes() {
        let source = CGSize(width: 1_920, height: 1_080)
        let widths = RecordingGIFSettings.widths.map { RecordingGIFSettings(width: $0).canvasSize(for: source) }
        precondition(widths[0] == source, "the original width stays")
        precondition(widths[2] == CGSize(width: 960, height: 540), "a smaller width keeps the shape")
        let small = CGSize(width: 300, height: 200)
        precondition(RecordingGIFSettings(width: 480).canvasSize(for: small) == small, "a GIF is never enlarged")
        precondition(RecordingGIFSettings(width: 640).canvasSize(for: CGSize(width: 1_728, height: 1_117))
            == CGSize(width: 640, height: 414), "both sides are even")
        let short = RecordingGIFSettings().estimatedBytes(for: source, duration: 5)
        precondition(short > 0 && RecordingGIFSettings().estimatedBytes(for: source, duration: 10) == short * 2,
                     "the estimate grows with the length")
        precondition(RecordingGIFSettings(width: 0).estimatedBytes(for: source, duration: 5) > short,
                     "the estimate grows with the width")
    }

    static func checkChangedArea() {
        let width = 8, height = 4
        let before = [UInt8](repeating: 100, count: width * height * 4)
        var after = before
        precondition(area(before, after, width, height) == nil, "the same picture has no change")
        after[5] = 104
        precondition(area(before, after, width, height) == nil, "noise from decoding is no change")
        after[(1 * width + 2) * 4] = 200
        after[(2 * width + 5) * 4 + 1] = 0
        precondition(area(before, after, width, height) == CGRect(x: 2, y: 1, width: 4, height: 2),
                     "the area holds every changed pixel")
    }

    static func area(_ before: [UInt8], _ after: [UInt8], _ width: Int, _ height: Int) -> CGRect? {
        before.withUnsafeBytes { old in
            after.withUnsafeBytes { new in
                RecordingGIFFile.changedArea(
                    from: old.baseAddress!, oldRowBytes: width * 4,
                    to: new.baseAddress!, newRowBytes: width * 4,
                    width: width, height: height
                )
            }
        }
    }

    /// A red picture, then a green square on a part of it, decoded again by ImageIO.
    static func checkFile() {
        for loops in [true, false] {
            var file = RecordingGIFFile.header(width: 40, height: 20, loops: loops)
            file.append(RecordingGIFFile.control(delay: 7))
            file.append(RecordingGIFFile.image(from: gif(width: 40, height: 20, red: 1, green: 0), left: 0, top: 0)!)
            file.append(RecordingGIFFile.control(delay: 312))
            file.append(RecordingGIFFile.image(from: gif(width: 10, height: 10, red: 0, green: 1), left: 5, top: 4)!)
            file.append(RecordingGIFFile.trailer)

            let source = CGImageSourceCreateWithData(file as CFData, nil)!
            precondition(CGImageSourceGetCount(source) == 2, "the file holds two pictures")
            precondition(delay(of: 0, in: source) == 0.07 && delay(of: 1, in: source) == 3.12, "each picture keeps its delay")
            let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            precondition((gif?[kCGImagePropertyGIFLoopCount] as? Int == 0) == loops, "the loop choice is in the file")

            let second = CGImageSourceCreateImageAtIndex(source, 1, nil)!
            precondition(second.width == 40 && second.height == 20, "a partial picture is drawn on the whole canvas")
            precondition(color(of: second, x: 1, y: 1) == [255, 0, 0], "the rest of the first picture stays")
            precondition(color(of: second, x: 8, y: 8) == [0, 255, 0], "the second picture is at its place")
            precondition(color(of: second, x: 16, y: 8) == [255, 0, 0], "the second picture ends where it should")
        }
        precondition(RecordingGIFFile.image(from: Data("GIF89a".utf8), left: 0, top: 0) == nil, "a damaged file is refused")
    }

    static func delay(of index: Int, in source: CGImageSource) -> Double? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double).map { ($0 * 100).rounded() / 100 }
    }

    static func gif(width: Int, height: Int, red: CGFloat, green: CGFloat) -> Data {
        let context = context(width: width, height: height)
        context.setFillColor(CGColor(colorSpace: context.colorSpace!, components: [red, green, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func color(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        let context = context(width: image.width, height: image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = y * context.bytesPerRow + x * 4
        return (0..<3).map { pixels[offset + $0] }
    }

    static func context(width: Int, height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    }
}
