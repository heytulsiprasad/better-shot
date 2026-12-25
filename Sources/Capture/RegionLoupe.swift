import AppKit
import ScreenCaptureKit

/// The pixels around the pointer, enlarged, with the color and the place of the one in the middle.
struct RegionLoupe {
    /// Pixels across. Odd, so that one of them is in the middle.
    private static let count = 15
    private static let cell: CGFloat = 9
    private static let inset: CGFloat = 6
    private static let lineHeight: CGFloat = 15
    static let size = CGSize(width: CGFloat(count) * cell + 2 * inset, height: CGFloat(count) * cell + 2 * lineHeight + 3 * inset)

    let color: NSColor
    let position: String
    private let pixels: CGImage

    /// `picture` shows the whole display that `bounds` measures. Beyond its edge there is only black.
    init?(picture: CGImage, at point: CGPoint, in bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let x = min(max(Int(point.x * CGFloat(picture.width) / bounds.width), 0), picture.width - 1)
        let y = min(max(Int((bounds.height - point.y) * CGFloat(picture.height) / bounds.height), 0), picture.height - 1)
        let count = Self.count
        let wanted = CGRect(x: x - count / 2, y: y - count / 2, width: count, height: count)
        let present = wanted.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard let part = picture.cropping(to: present),
              let context = CGContext(data: nil, width: count, height: count, bitsPerComponent: 8, bytesPerRow: count * 4,
                                      space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(part, in: CGRect(x: present.minX - wanted.minX, y: wanted.maxY - present.maxY,
                                      width: present.width, height: present.height))
        guard let pixels = context.makeImage(), let data = context.data else { return nil }
        let middle = data.assumingMemoryBound(to: UInt8.self) + (count / 2) * (count * 4) + (count / 2) * 4
        color = NSColor(srgbRed: CGFloat(middle[0]) / 255, green: CGFloat(middle[1]) / 255, blue: CGFloat(middle[2]) / 255, alpha: 1)
        position = "\(x), \(y)"
        self.pixels = pixels
    }

    func draw(in frame: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let box = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.black.withAlphaComponent(0.9).setFill()
        box.fill()
        // On a dark screen, only this shows where the box ends, and in it the sample of a dark color.
        let edge = NSColor.white.withAlphaComponent(0.25)
        edge.setStroke()
        box.stroke()

        let side = CGFloat(Self.count) * Self.cell
        let grid = CGRect(x: frame.minX + Self.inset, y: frame.maxY - Self.inset - side, width: side, height: side)
        context.saveGState()
        context.interpolationQuality = .none
        context.draw(pixels, in: grid)
        context.restoreGState()

        let lines = NSBezierPath()
        lines.lineWidth = 0.5
        for index in 1..<Self.count {
            let offset = CGFloat(index) * Self.cell
            lines.move(to: NSPoint(x: grid.minX + offset, y: grid.minY))
            lines.line(to: NSPoint(x: grid.minX + offset, y: grid.maxY))
            lines.move(to: NSPoint(x: grid.minX, y: grid.minY + offset))
            lines.line(to: NSPoint(x: grid.maxX, y: grid.minY + offset))
        }
        NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 0.45).setStroke()
        lines.stroke()

        // White inside black stays visible on every color.
        let middle = CGRect(x: grid.midX - Self.cell / 2, y: grid.midY - Self.cell / 2, width: Self.cell, height: Self.cell)
        for (ring, inset) in [(NSColor.black, -1.5), (.white, -0.5)] {
            let mark = NSBezierPath(rect: middle.insetBy(dx: inset, dy: inset))
            mark.lineWidth = 1
            ring.setStroke()
            mark.stroke()
        }

        let text: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let swatch = CGRect(x: grid.minX, y: grid.minY - Self.inset - 11, width: 10, height: 10)
        color.setFill()
        swatch.fill()
        edge.setStroke()
        NSBezierPath(rect: swatch.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let hex = (try? ColorPickerOverlay.hexFromColor(color)) ?? ""
        (hex as NSString).draw(at: NSPoint(x: swatch.maxX + 5, y: grid.minY - Self.inset - Self.lineHeight + 1), withAttributes: text)
        (position as NSString).draw(at: NSPoint(x: grid.minX, y: frame.minY + Self.inset), withAttributes: text)
    }
}

/// One picture of each display for the magnifier, taken after the selector is up and without the selector in it.
enum RegionPictures {
    static func capture(without selectorIDs: Set<CGWindowID>) async throws -> [CGDirectDisplayID: CGImage] {
        // A window that was just ordered in can be missing from the list for a moment. A picture taken then
        // would show the dimmed selector, so rather no picture than that one.
        for _ in 0..<5 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let selector = content.windows.filter { selectorIDs.contains($0.windowID) }
            guard selector.count == selectorIDs.count else {
                try await Task.sleep(for: .milliseconds(50))
                continue
            }
            var pictures: [CGDirectDisplayID: CGImage] = [:]
            for display in content.displays {
                let filter = SCContentFilter(display: display, excludingWindows: selector)
                let configuration = SCStreamConfiguration()
                let scale = CGFloat(filter.pointPixelScale)
                configuration.width = Int((filter.contentRect.width * scale).rounded())
                configuration.height = Int((filter.contentRect.height * scale).rounded())
                configuration.showsCursor = false
                configuration.captureResolution = .best
                pictures[display.displayID] = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            }
            return pictures
        }
        return [:]
    }
}
