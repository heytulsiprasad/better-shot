import CoreGraphics
import Foundation

@main
enum CounterNumberingCheck {
    static func main() {
        precondition([0, 1, 12].map { CounterNumbering.label($0, usesLetters: false) } == ["0", "1", "12"])
        precondition([1, 2, 26, 27, 52, 53, 703].map { CounterNumbering.label($0, usesLetters: true) }
            == ["A", "B", "Z", "AA", "AZ", "BA", "AAA"])
        precondition(CounterNumbering.label(0, usesLetters: true) == "0", "There is no letter for zero")

        precondition(CounterNumbering.next(after: [], start: 0) == 0 && CounterNumbering.next(after: [], start: 5) == 5)
        precondition(CounterNumbering.next(after: [1, 7, 3], start: 1) == 8, "It continues from the highest")

        precondition(CounterNumbering.renumbered([1, 2, 4, 7], from: 1) == [1, 2, 3, 4])
        precondition(CounterNumbering.renumbered([9, 4, 4, 6], from: 0) == [2, 0, 0, 1], "Equal counters stay equal")
        precondition(CounterNumbering.renumbered([], from: 1).isEmpty)

        let tip = CGPoint(x: 0, y: 95)
        let pointer = CounterNumbering.pointer(radius: 50, tip: tip)
        func isNear(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 0.001 }
        precondition(isNear(pointer[0], tip) && pointer.dropFirst().allSatisfy { abs(hypot($0.x, $0.y) - 50) < 0.001 })
        precondition(!pointer.dropFirst().contains { $0.y > 45 }, "The tail replaces the disc's edge under it")
        precondition(isNear(CGPoint(x: -pointer[1].x, y: pointer[1].y), pointer[pointer.count - 1]), "The tail stands straight")

        let inside = CounterNumbering.pointer(radius: 50, tip: tip, inset: 4)
        precondition(inside[0].y < 95 - 4 && inside[0].y > 80 && abs(hypot(inside[1].x, inside[1].y) - 46) < 0.001)
        precondition(CounterNumbering.pointer(radius: 50, tip: CGPoint(x: 10, y: 0)).allSatisfy { abs(hypot($0.x, $0.y) - 50) < 0.001 },
                     "A tip inside of the disc leaves a plain disc")
        print("CounterNumberingCheck passed")
    }
}
