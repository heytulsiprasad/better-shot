import CoreGraphics
import Foundation

/// The highlighter. A stroke that begins on a line of text marks that line from word to word, any
/// other stroke is freehand. ⌘ draws freehand on text too, and ⇧ draws a straight line.
extension AnnoEditor {
    func beginHighlighting(_ pointer: PointerInfo) {
        markUndo()
        var props = DrawProps()
        props.marker = true
        props.swatch = options.markerSwatch
        let shape = styled(AnnoShape(x: pointer.pagePoint.x, y: pointer.pagePoint.y, kind: .draw(props)))
        document.add(shape)
        extendHighlight(
            id: shape.id,
            line: HighlighterSnap.line(at: pointer.pagePoint.cgPoint, in: textLines),
            trail: [pointer.pagePoint],
            pointer: pointer
        )
    }

    /// Every move builds the stroke again from the whole trail, so that a modifier key works at any
    /// moment of the stroke.
    func extendHighlight(id: AnnoShapeID, line: HighlighterSnap.Line?, trail: [Vec], pointer: PointerInfo) {
        var trail = trail
        if let last = trail.last, !Vec.distMin(last, pointer.pagePoint, 0.5) { trail.append(pointer.pagePoint) }
        setInteraction(.highlighting(id: id, line: line, trail: trail))

        var width = pageStrokeWidth(options.markerWidth)
        var points = trail
        if pointer.shift {
            points = [trail[0], axisSnapped(from: trail[0], to: trail[trail.count - 1])]
        } else if let line, !pointer.command {
            let band = HighlighterSnap.band(on: line, from: trail[0].x, to: trail[trail.count - 1].x)
            points = [Vec(band.minX, band.midY), Vec(band.maxX, band.midY)]
            width = band.height
        }
        if points.count == 2, Vec.distMin(points[0], points[1], 0.5) { points.removeLast() }

        document.update(id) { shape in
            guard case var .draw(props) = shape.kind else { return }
            shape.x = points[0].x
            shape.y = points[0].y
            props.points = points.map { Vec($0.x - points[0].x, $0.y - points[0].y, 0.5) }
            props.strokeWidth = width
            shape.kind = .draw(props)
        }
    }

    func endHighlighting(id: AnnoShapeID) {
        guard let points = document.shape(id)?.drawProps?.points else { return }
        guard points.count > 1 else { return document.delete([id]) }
        document.update(id) { shape in
            guard case var .draw(props) = shape.kind else { return }
            props.isComplete = true
            shape.kind = .draw(props)
        }
    }
}

extension DrawProps {
    /// What a highlighter stroke's width gets multiplied with, so that it fills a resized frame.
    func markerScale(sx: Double, sy: Double) -> Double {
        guard let first = points.first, let last = points.last, !Vec.equals(first, last) else {
            return (abs(sx) + abs(sy)) / 2
        }
        let direction = Vec.sub(last, first).uni
        return hypot(direction.x * sy, direction.y * sx)
    }
}
