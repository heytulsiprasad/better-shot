// The page that the scenario draws on.
//   page make <file.png>         writes the page and puts it on the clipboard
//   page find <screenshot.png>   where the page is on the screen: x y of its top left corner, and its scale
import AppKit

let size = CGSize(width: 1480, height: 800)
// A square in each corner, in a color that nothing else on the screen has.
let mark: CGFloat = 8

func bitmap(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func make(_ url: URL) throws {
    let context = bitmap(Int(size.width), Int(size.height))
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    NSColor.white.setFill()
    CGRect(origin: .zero, size: size).fill()

    func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ color: NSColor = NSColor(white: 0.12, alpha: 1)) {
        NSString(string: string).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color])
    }
    func area(_ title: String, _ rect: CGRect) {
        NSColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
        text(title, rect.minX + 18, rect.minY + 12, .systemFont(ofSize: 15, weight: .semibold), .gray)
    }

    text("Quarterly report", 40, 26, .systemFont(ofSize: 32, weight: .bold))
    for (row, line) in [
        "Revenue grew by 18 percent in the third quarter.",
        "New customers came from the referral program.",
        "Support answered most questions within two hours.",
        "Next step: hire two people for the night shift.",
    ].enumerated() {
        text(line, 40, 92 + CGFloat(row) * 48, .systemFont(ofSize: 25))
    }
    for (row, title) in ["Smooth blur", "Secure blur", "Pixelate, random", "Pixelate, plain", "Black out"].enumerated() {
        let y = 316 + CGFloat(row) * 56
        text(title, 40, y + 5, .systemFont(ofSize: 17, weight: .medium), .gray)
        text("4000 1234 5678 9010", 220, y, .monospacedSystemFont(ofSize: 26, weight: .semibold))
    }
    NSGradient(colors: [.systemTeal, .systemIndigo, .systemPink])!
        .draw(in: NSBezierPath(roundedRect: CGRect(x: 40, y: 610, width: 640, height: 164), xRadius: 14, yRadius: 14), angle: 0)
    area("Arrows", CGRect(x: 730, y: 26, width: 710, height: 250))
    area("Text styles", CGRect(x: 730, y: 292, width: 710, height: 300))
    area("Counters", CGRect(x: 730, y: 610, width: 710, height: 164))

    NSColor(red: 1, green: 0, blue: 1, alpha: 1).setFill()
    for x in [0, size.width - mark] { for y in [0, size.height - mark] { CGRect(x: x, y: y, width: mark, height: mark).fill() } }

    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: url)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(png, forType: .png)
}

func find(in url: URL) {
    let image = NSBitmapImageRep(data: try! Data(contentsOf: url))!.cgImage!
    let context = bitmap(image.width, image.height)
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    func isMark(_ x: Int, _ y: Int) -> Bool {
        let pixel = (y * image.width + x) * 4
        return bytes[pixel] > 215 && bytes[pixel + 1] < 45 && bytes[pixel + 2] > 215
    }
    var left = Int.max, right = 0, top = Int.max, bottom = 0
    for y in 0..<image.height - 3 {
        // Four pixels in a square, so that a thin line in the same color is no mark.
        for x in 0..<image.width - 3 where isMark(x, y) && isMark(x + 3, y) && isMark(x, y + 3) && isMark(x + 3, y + 3) {
            left = min(left, x); right = max(right, x + 4); top = min(top, y); bottom = max(bottom, y + 4)
        }
    }
    guard right - left > 400 else { print("no page"); exit(1) }
    // The picture of the screen has more pixels than the screen has points on a Retina display.
    let points = CGFloat(image.width) / NSScreen.main!.frame.width
    print(CGFloat(left) / points, CGFloat(top) / points, CGFloat(right - left) / points / size.width)
}

let url = URL(fileURLWithPath: CommandLine.arguments[2])
if CommandLine.arguments[1] == "make" { try make(url) } else { find(in: url) }
