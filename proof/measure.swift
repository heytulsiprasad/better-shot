// How long the image editor's canvas changes take for a long scrolling capture, step by step.
//   measure <folder>
import AppKit
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let clock = ContinuousClock()
@discardableResult func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
    let start = clock.now
    let value = try work()
    print("\(name): \(start.duration(to: clock.now).formatted(.units(allowed: [.milliseconds], width: .narrow)))")
    return value
}
let space = CGColorSpace(name: CGColorSpace.displayP3)!
func canvas(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func write(_ image: CGImage, _ name: String, _ type: UTType, _ properties: [CFString: Any]? = nil) -> URL {
    let url = folder.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, properties as CFDictionary?)
    precondition(CGImageDestinationFinalize(destination))
    return url
}
func read(_ url: URL) -> CGImage {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    return CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, options)!, 0, options)!
}
func size(_ url: URL) -> String {
    "\(((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)! / 1_000_000) MB"
}

// A page of text with a photograph every now and then, as a scrolling capture has.
let page = canvas(1500, 20_000)
page.setFillColor(.white)
page.fill(CGRect(x: 0, y: 0, width: 1500, height: 20_000))
NSGraphicsContext.current = NSGraphicsContext(cgContext: page, flipped: false)
let words = "the quick brown fox jumps over a lazy dog while seven wizards pack my box with five dozen jugs".split(separator: " ")
for line in 0..<560 where line % 40 > 9 {
    let text = (0..<16).map { String(words[($0 * 7 + line * 3) % words.count]) }.joined(separator: " ")
    text.draw(at: NSPoint(x: 60, y: 19_950 - line * 35), withAttributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
}
var noise = SystemRandomNumberGenerator()
for photo in 0..<14 {
    var bytes = [UInt8](repeating: 255, count: 1380 * 340 * 4)
    for y in 0..<340 { for x in 0..<1380 {
        let at = (y * 1380 + x) * 4
        for channel in 0..<3 { bytes[at + channel] = UInt8(clamping: (x * (channel + 1)) / 9 + y / 3 + Int(noise.next() % 12)) }
    } }
    let picture = CGImage(width: 1380, height: 340, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1380 * 4, space: space,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(bytes) as CFData)!,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    page.draw(picture, in: CGRect(x: 60, y: 19_600 - photo * 1400, width: 1380, height: 340))
}
let capture = write(page.makeImage()!, "capture.png", .png)
print("the capture has \(size(capture))")

for (name, width, height, isResize) in [("resize to 80 %", 1200, 16_000, true), ("expand by 200 on the right", 1700, 20_000, false)] {
    print("--- \(name)")
    let context = canvas(width, height)
    let image = time("read the header") { read(capture) }
    context.setBlendMode(.copy)
    context.interpolationQuality = isResize ? .high : .none
    time("decode and draw") { context.draw(image, in: CGRect(x: 0, y: 0, width: isResize ? width : 1500, height: height)) }
    let result = context.makeImage()!
    for (label, type, properties) in [
        ("PNG as now", UTType.png, nil),
        ("PNG, no filter", .png, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: 0x08]]),
        ("PNG, sub filter", .png, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: 0x10]]),
        ("PNG, up filter", .png, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: 0x20]]),
        ("TIFF without compression", .tiff, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]]),
        ("TIFF with LZW", .tiff, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]]),
        ("BMP", .bmp, nil)
    ] as [(String, UTType, [CFString: Any]?)] {
        let url = time("  write \(label)") { write(result, "out.\(type.preferredFilenameExtension!)", type, properties) }
        let again = canvas(width, height)
        time("    \(size(url)), read and draw it") { again.draw(read(url), in: CGRect(x: 0, y: 0, width: width, height: height)) }
    }
}
