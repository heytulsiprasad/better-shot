// How often Vision and the pixel search find the true shift on captured pages.
import AppKit
@testable import BetterShot

@main
enum Shifts {
    /// `sidebar` columns at the left stay where they are, like the list of chapters beside a manual.
    static let pages: [(name: String, file: String, pinned: Int, sidebar: Int, isWide: Bool, height: Int)] = [
        ("wide-table", "evidence/scrolling/wide-table-result.png", 60, 0, true, 900),
        ("tall-table", "proof/tall-table.png", 44, 0, false, 600),
        ("article", "evidence/scrolling/article-result.png", 56, 0, false, 600),
        ("article without a header", "evidence/scrolling/article-result.png", 0, 0, false, 600),
        ("article with a sidebar", "evidence/scrolling/article-result.png", 56, 320, false, 600),
        ("tall-table with a sidebar", "proof/tall-table.png", 0, 160, false, 600),
        ("plain sheet", "evidence/checks/scroll-sideways-result.png", 120, 0, true, 640),
        ("plain sheet without a header", "evidence/checks/scroll-sideways-result.png", 0, 0, true, 640),
    ]

    static func main() {
        for (name, file, pinned, sidebar, isWide, height) in pages {
            guard let data = FileManager.default.contents(atPath: file),
                  let picture = NSBitmapImageRep(data: data)?.cgImage, let turned = ScrollCaptureController.turned(picture),
                  let page = isWide ? turned : ScrollCaptureController.turned(turned) else { print(name, "has no result"); continue }
            // One screen of the page: the pinned rows, and below them the part that starts at `place`.
            func frame(at place: Int) -> CGImage {
                let context = CGContext(data: nil, width: page.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                func draw(_ part: CGRect, at x: Int, _ y: Int) {
                    context.draw(page.cropping(to: part)!, in: CGRect(x: CGFloat(x), y: CGFloat(y), width: part.width, height: part.height))
                }
                draw(CGRect(x: 0, y: place, width: page.width, height: height), at: 0, 0)
                if pinned > 0 { draw(CGRect(x: 0, y: 0, width: page.width, height: pinned), at: 0, height - pinned) }
                if sidebar > 0 { draw(CGRect(x: 0, y: 0, width: sidebar, height: height), at: 0, 0) }
                return context.makeImage()!
            }
            var (total, first, later, search) = (0, 0, 0, 0)
            var (wrong, wrongLater, wrongSearch): ([String], [String], [String]) = ([], [], [])
            for shift in [70, 110, 150, 225, 300, 400] {
                for place in stride(from: 0, to: min(page.height - height - shift, 3000), by: 145) {
                    let (old, new) = (frame(at: place), frame(at: place + shift))
                    total += 1
                    func note(_ answer: Int?, _ list: inout [String]) -> Int {
                        if answer != shift { list.append("\(shift):\(answer.map(String.init) ?? "none")") }
                        return answer == shift ? 1 : 0
                    }
                    // The first join of 0.5.9 does not know the pinned rows. Later ones leave them out.
                    first += note(ScrollCaptureController.visionScrollOffset(previous: old, current: new, excludedTop: 0, excludedRight: 0), &wrong)
                    later += note(ScrollCaptureController.visionScrollOffset(previous: old, current: new, excludedTop: pinned, excludedRight: 0), &wrongLater)
                    search += note(ScrollFrameAnalyzer.rowShift(current: new, previous: old), &wrongSearch)
                }
            }
            print("\(name) \(page.width) x \(page.height), \(total) shifts:\n  Vision with the pinned rows \(first) \(wrong.prefix(10))\n  Vision without them \(later) \(wrongLater.prefix(10))\n  pixel search \(search) \(wrongSearch.prefix(10))")
        }
    }
}
