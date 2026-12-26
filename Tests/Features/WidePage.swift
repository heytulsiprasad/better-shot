import AppKit

/// A wide table, drawn from made-up words.
@MainActor
func widePage(columnWidths widths: [CGFloat] = [110, 134, 96, 158, 121, 87, 143, 109, 171]) -> CGImage {
    let size = CGSize(width: 2000, height: 600)
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSColor(srgbRed: 0.98, green: 0.98, blue: 0.97, alpha: 1).setFill()
    CGRect(origin: .zero, size: size).fill()
    NSColor(srgbRed: 0.86, green: 0.9, blue: 0.95, alpha: 1).setFill()
    CGRect(x: 0, y: size.height - 40, width: size.width, height: 40).fill()
    let words = ["Amber", "Birch", "Cedar", "Delta", "Ember", "Fjord", "Grove", "Harbor", "Island", "Juniper", "Kelp", "Lagoon", "Maple"]
    var x: CGFloat = 0
    var column = 0
    while x < size.width {
        for row in 0..<16 {
            let y = size.height - 40 - CGFloat(row) * 36
            let text = row == 0 ? "\(words[column % words.count]) \(column)" : "\(words[(column * 5 + row * 7) % words.count]) \((column * 37 + row * 91) % 997)"
            let color = (column * 3 + row) % 7 == 0 ? NSColor(srgbRed: 0.72, green: 0.2, blue: 0.16, alpha: 1) : NSColor(srgbRed: 0.13, green: 0.15, blue: 0.2, alpha: 1)
            (text as NSString).draw(at: CGPoint(x: x + 10, y: y + 11), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: row == 0 ? .semibold : .regular), .foregroundColor: color,
            ])
            NSColor(srgbRed: 0.8, green: 0.82, blue: 0.85, alpha: 1).setFill()
            CGRect(x: x, y: y, width: widths[column % widths.count], height: 1).fill()
        }
        x += widths[column % widths.count]
        CGRect(x: x - 1, y: 0, width: 1, height: size.height).fill()
        column += 1
    }
    return context.makeImage()!
}
