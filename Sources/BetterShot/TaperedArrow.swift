import CoreGraphics
import Foundation

/// The outline of a tapered arrow: thin at the tail, wide at the head, one closed shape.
nonisolated enum TaperedArrow {
    /// - Parameter line: the middle of the arrow, from the tail to the tip. Two points make a straight
    ///   arrow, more points a bent one.
    static func outline(along line: [CGPoint], strokeWidth: CGFloat) -> [CGPoint] {
        guard let tip = line.last, line.count > 1 else { return [] }
        var travelled: [CGFloat] = [0]
        for (from, to) in zip(line, line.dropFirst()) {
            travelled.append(travelled[travelled.count - 1] + hypot(to.x - from.x, to.y - from.y))
        }
        let length = travelled[travelled.count - 1]
        guard length > 0, strokeWidth > 0 else { return [] }

        // A short arrow shrinks as a whole, so its head never takes more than half of it.
        let unit = min(strokeWidth, length / 9)
        let neckDistance = length - unit * 4.5
        let neckIndex = travelled.firstIndex { $0 >= neckDistance } ?? line.count - 1
        let from = line[neckIndex - 1], to = line[neckIndex]
        let part = (neckDistance - travelled[neckIndex - 1]) / (travelled[neckIndex] - travelled[neckIndex - 1])
        let neck = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)

        var left: [CGPoint] = [], right: [CGPoint] = []
        func addSides(_ point: CGPoint, direction: CGPoint, halfWidth: CGFloat) {
            left.append(CGPoint(x: point.x + direction.y * halfWidth, y: point.y - direction.x * halfWidth))
            right.append(CGPoint(x: point.x - direction.y * halfWidth, y: point.y + direction.x * halfWidth))
        }
        for index in 0..<neckIndex {
            let previous = line[max(index - 1, 0)], next = index + 1 < neckIndex ? line[index + 1] : neck
            addSides(line[index], direction: unitVector(from: previous, to: next),
                     halfWidth: unit * (0.15 + 0.95 * travelled[index] / neckDistance))
        }
        let ahead = unitVector(from: neck, to: tip)
        addSides(neck, direction: ahead, halfWidth: unit * 1.1)
        // The barbs reach back a little past the neck.
        addSides(CGPoint(x: neck.x - ahead.x * unit * 0.7, y: neck.y - ahead.y * unit * 0.7),
                 direction: ahead, halfWidth: unit * 2.6)
        return left + [tip] + right.reversed()
    }

    private static func unitVector(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let length = hypot(end.x - start.x, end.y - start.y)
        return length > 0 ? CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length) : CGPoint(x: 1, y: 0)
    }
}
