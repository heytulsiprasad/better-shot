import AppKit

/// The highlighter has to find a line of text where it was drawn, and each of its words.
@main @MainActor
enum HighlighterTextCheck {
    static let words = ["Mark", "these", "words", "today."]
    static let font = NSFont.systemFont(ofSize: 40)
    /// The text starts here, measured from the top left corner.
    static let origin = CGPoint(x: 60, y: 120)
    static let size = NSSize(width: 800, height: 300)

    static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    static func main() async throws {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let text = words.joined(separator: " ") as NSString
        let height = text.size(withAttributes: [.font: font]).height
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        text.draw(at: NSPoint(x: origin.x, y: size.height - origin.y - height),
                  withAttributes: [.font: font, .foregroundColor: NSColor.black])
        NSGraphicsContext.current = nil

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("HighlighterTextCheck-\(UUID().uuidString).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        // The page is twice as large as the picture, as it is for a low-resolution preview.
        let page = CGSize(width: size.width * 2, height: size.height * 2)
        let lines = await HighlighterTextRecognizer.lines(at: url, size: page)
        precondition(lines.count == 1, "one line of text, got \(lines)")
        let line = lines[0]
        precondition(line.words.count == words.count, "a box for each word, got \(line.words)")
        precondition(line.bounds.midY > origin.y * 2 && line.bounds.midY < (origin.y + height) * 2, "wrong height: \(line.bounds)")

        // From the second to the third word.
        let start = (origin.x + width(of: "Mark ")) * 2, end = (origin.x + width(of: "Mark these words")) * 2
        let band = HighlighterSnap.band(on: line, from: start + 30, to: end - 30)
        precondition(abs(band.minX - start) < 24 && abs(band.maxX - end) < 24, "\(band) must run from \(start) to \(end)")

        let missing = await HighlighterTextRecognizer.lines(at: url.appendingPathExtension("missing"), size: page)
        precondition(missing.isEmpty, "a picture that can't be read has no lines")
        print("HighlighterTextCheck passed")
    }
}
