// How often Vision and the pixel search find the true shift on the pages that the scenario captured in Safari.
import AppKit
@testable import BetterShot

@main
enum Shifts {
    static func main() {
        for (name, pinned, isWide) in [("wide-table", 60, true), ("tall-table", 44, false), ("article", 56, false)] {
            guard let data = FileManager.default.contents(atPath: "\(CommandLine.arguments[1])/\(name)-result.png"),
                  let picture = NSBitmapImageRep(data: data)?.cgImage, let turned = ScrollCaptureController.turned(picture),
                  let page = isWide ? turned : ScrollCaptureController.turned(turned) else { print(name, "has no result"); continue }
            let height = isWide ? 900 : 600
            // One screen of the page: the pinned rows, and below them the part that starts at `place`.
            func frame(at place: Int) -> CGImage {
                let context = CGContext(data: nil, width: page.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                context.draw(page.cropping(to: CGRect(x: 0, y: place, width: page.width, height: height))!, in: CGRect(x: 0, y: 0, width: page.width, height: height))
                context.draw(page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: pinned))!, in: CGRect(x: 0, y: height - pinned, width: page.width, height: pinned))
                return context.makeImage()!
            }
            var (total, first, later, search) = (0, 0, 0, 0)
            var wrong: [String] = []
            for shift in [70, 110, 150, 225, 300] {
                for place in stride(from: 0, to: min(page.height - height - shift, 3000), by: 290) {
                    let (old, new) = (frame(at: place), frame(at: place + shift))
                    total += 1
                    // The first join does not know the pinned rows. Later ones leave them out.
                    let vision = ScrollCaptureController.visionScrollOffset(previous: old, current: new, excludedTop: 0, excludedRight: 0)
                    if vision == shift { first += 1 } else { wrong.append("\(shift):\(vision.map(String.init) ?? "none")") }
                    if ScrollCaptureController.visionScrollOffset(previous: old, current: new, excludedTop: pinned, excludedRight: 0) == shift { later += 1 }
                    if ScrollFrameAnalyzer.rowShift(current: new, previous: old) == shift { search += 1 }
                }
            }
            print("\(name) \(page.width) x \(page.height): \(total) shifts. Vision right \(first), without the pinned rows \(later). Pixel search right \(search). Vision said \(wrong.prefix(12))")
        }
    }
}
