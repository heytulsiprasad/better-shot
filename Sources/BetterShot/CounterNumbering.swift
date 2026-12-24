import CoreGraphics
import Foundation

/// What a counter shows, which value comes next, and the shape of a counter with a pointer.
nonisolated enum CounterNumbering {
    /// 1, 2, 3 or A, B, ... Z, AA. There is no letter below 1, so those values stay numbers.
    static func label(_ value: Int, usesLetters: Bool) -> String {
        guard usesLetters, value > 0 else { return String(value) }
        var rest = value, label = ""
        while rest > 0 {
            label = String(UnicodeScalar(UInt8(65 + (rest - 1) % 26))) + label
            rest = (rest - 1) / 26
        }
        return label
    }

    static func next(after values: [Int], start: Int) -> Int {
        values.max().map { $0 + 1 } ?? start
    }

    /// Closes the gaps that deleted counters left, from `start`. Equal values stay equal.
    static func renumbered(_ values: [Int], from start: Int) -> [Int] {
        let order = Set(values).sorted()
        return values.map { start + (order.firstIndex(of: $0) ?? 0) }
    }

    /// A disc around (0, 0) with a tail that ends at `tip`, as a closed outline. `inset` moves the whole
    /// outline inwards, for a line that has to stay inside of the shape.
    static func pointer(radius: CGFloat, tip: CGPoint, inset: CGFloat = 0) -> [CGPoint] {
        let steps = 90
        let distance = hypot(tip.x, tip.y), direction = atan2(tip.y, tip.x)
        // Inside of the disc there is no tail to draw. The sides of the tail may touch the disc, not cross it.
        let spread = distance > radius ? min(acos(radius / distance), 0.56) : 0
        let disc = (0...steps).map { step in
            let angle = direction + spread + (2 * .pi - 2 * spread) * CGFloat(step) / CGFloat(steps)
            return CGPoint(x: cos(angle) * (radius - inset), y: sin(angle) * (radius - inset))
        }
        guard spread > 0 else { return disc }
        let halfAngle = atan2(radius * sin(spread), distance - radius * cos(spread))
        let tipDistance = max(radius - inset, distance - inset / sin(halfAngle))
        return [CGPoint(x: cos(direction) * tipDistance, y: sin(direction) * tipDistance)] + disc
    }
}
