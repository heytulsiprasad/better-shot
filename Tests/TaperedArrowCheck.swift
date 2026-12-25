import CoreGraphics
import Foundation

@main
enum TaperedArrowCheck {
    /// Twice the signed area. Where an outline crosses itself, it loses area.
    static func area(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
    }

    static func main() {
        let straight = TaperedArrow.outline(along: [CGPoint(x: 0, y: 0), CGPoint(x: 400, y: 0)], strokeWidth: 10)
        precondition(straight.count == 7 && straight[3] == CGPoint(x: 400, y: 0), "Tail, neck, barb, tip, and back")
        for (one, other) in zip(straight, straight.reversed()) {
            precondition(abs(one.x - other.x) < 0.001 && abs(one.y + other.y) < 0.001, "Both sides mirror each other")
        }
        let widths = straight.prefix(3).map { abs($0.y) * 2 }
        precondition(widths[0] < 10 && widths[0] < widths[1] && widths[1] < widths[2], "Thin at the tail, wide at the head")

        let short = TaperedArrow.outline(along: [CGPoint(x: 5, y: 5), CGPoint(x: 5, y: 35)], strokeWidth: 10)
        precondition(short.allSatisfy { $0.y >= 4.9 && $0.y <= 35.1 && abs($0.x - 5) <= 15 }, "A short arrow shrinks as a whole")
        precondition(short[1].y < 21 && short[1].y > 19, "The head takes half of it at most")

        let arc = (0...24).map { step -> CGPoint in
            let angle = CGFloat.pi * CGFloat(step) / 24
            return CGPoint(x: 200 - cos(angle) * 200, y: -sin(angle) * 200)
        }
        let bent = TaperedArrow.outline(along: arc, strokeWidth: 12)
        precondition(bent.contains(arc[24]) && !bent.contains { $0.x.isNaN || $0.y.isNaN })
        let otherWay = TaperedArrow.outline(along: arc.map { CGPoint(x: $0.x, y: -$0.y) }, strokeWidth: 12)
        precondition(abs(area(bent) - area(otherWay)) < 1 && abs(area(bent)) > 20_000, "Bent either way it is the same plain shape")

        precondition(TaperedArrow.outline(along: [CGPoint(x: 3, y: 3)], strokeWidth: 10).isEmpty)
        precondition(TaperedArrow.outline(along: [CGPoint(x: 3, y: 3), CGPoint(x: 3, y: 3)], strokeWidth: 10).isEmpty)
        print("TaperedArrowCheck passed")
    }
}
