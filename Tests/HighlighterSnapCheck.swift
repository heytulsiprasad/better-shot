import CoreGraphics

@main
enum HighlighterSnapCheck {
    static func main() {
        typealias Line = HighlighterSnap.Line
        let first = Line(bounds: CGRect(x: 100, y: 40, width: 300, height: 24), words: [
            CGRect(x: 100, y: 42, width: 80, height: 20), CGRect(x: 192, y: 42, width: 60, height: 20),
            CGRect(x: 266, y: 42, width: 134, height: 20),
        ])
        let second = Line(bounds: CGRect(x: 100, y: 60, width: 200, height: 24), words: [])
        let lines = [first, second]

        precondition(HighlighterSnap.line(at: CGPoint(x: 120, y: 50), in: lines) == first)
        precondition(HighlighterSnap.line(at: CGPoint(x: 120, y: 61), in: lines) == first, "Overlapping lines: the nearest middle")
        precondition(HighlighterSnap.line(at: CGPoint(x: 120, y: 63), in: lines) == second)
        precondition(HighlighterSnap.line(at: CGPoint(x: 90, y: 50), in: lines) == nil, "Beside the text it draws freehand")
        precondition(HighlighterSnap.line(at: CGPoint(x: 120, y: 200), in: lines) == nil)
        precondition(HighlighterSnap.line(at: CGPoint(x: 120, y: 50), in: []) == nil)

        func band(_ start: CGFloat, _ end: CGFloat) -> CGRect { HighlighterSnap.band(on: first, from: start, to: end) }
        precondition(band(110, 110) == CGRect(x: 100, y: 40, width: 80, height: 24), "A click marks one word, as tall as the line")
        precondition(band(110, 200) == CGRect(x: 100, y: 40, width: 152, height: 24), "From the first to the last touched word")
        precondition(band(200, 110) == band(110, 200), "Backwards is the same")
        precondition(band(110, 260) == band(110, 200), "The gap after a word does not reach the next one")
        precondition(band(110, 9_000) == CGRect(x: 100, y: 40, width: 300, height: 24))
        precondition(band(183, 183) == band(110, 110) && band(189, 189).minX == 192, "A click in a gap marks the nearest word")
        precondition(HighlighterSnap.band(on: second, from: 120, to: 130) == second.bounds, "Without words it marks the line")
        print("HighlighterSnapCheck passed")
    }
}
