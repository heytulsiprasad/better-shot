import CoreGraphics
import Foundation

/// Puts a highlighter stroke on a line of text: straight, as tall as the line, and from the first to
/// the last word that the pointer touched.
nonisolated enum HighlighterSnap {
    /// A recognized line of text, in page units.
    struct Line: Equatable, Sendable {
        var bounds: CGRect
        var words: [CGRect]
    }

    /// The line under a point. Neighbouring boxes can overlap, so the one with the nearest middle wins.
    static func line(at point: CGPoint, in lines: [Line]) -> Line? {
        lines.filter { $0.bounds.contains(point) }
            .min { abs($0.bounds.midY - point.y) < abs($1.bounds.midY - point.y) }
    }

    /// The part of a line to mark after the pointer went from one x position to another.
    static func band(on line: Line, from start: CGFloat, to end: CGFloat) -> CGRect {
        let low = min(start, end), high = max(start, end)
        var touched = line.words.filter { $0.maxX >= low && $0.minX <= high }
        // A click in a gap still marks something: the word next to it.
        if touched.isEmpty, let nearest = line.words.min(by: { distance(from: low, to: $0) < distance(from: low, to: $1) }) {
            touched = [nearest]
        }
        let minX = touched.map(\.minX).min() ?? line.bounds.minX
        let maxX = touched.map(\.maxX).max() ?? line.bounds.maxX
        return CGRect(x: minX, y: line.bounds.minY, width: maxX - minX, height: line.bounds.height)
    }

    private static func distance(from x: CGFloat, to word: CGRect) -> CGFloat {
        max(word.minX - x, x - word.maxX, 0)
    }
}
