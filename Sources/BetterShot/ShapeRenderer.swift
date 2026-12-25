import AppKit
import CoreGraphics
import Foundation

/// A single drawable piece of a shape, in the shape's own local space.
///
/// Everything the canvas and the exporter draw comes through this list, which `AnnoDocument` caches
/// per shape. Rebuilding it per frame meant panning re-ran the whole freehand pipeline for strokes
/// whose pixels hadn't moved.
///
/// BetterShot's non-vector tools ride the same list: a redaction, a spotlight hole and a numbered
/// callout are `Content` cases rather than paths, so one draw loop covers every tool and they all
/// inherit the same transform, z-order and caching.
struct RenderElement {
    enum Content {
        /// A vector path: filled, stroked, or both.
        case path(CGPath)
        /// A rectangle of the underlying screenshot, blurred or pixelated in place.
        case redaction(RedactionProps)
        /// A hole punched in the spotlight dimming layer.
        case spotlight(CGSize)
        /// A numbered callout: filled disc, outline, and centred digits.
        case numbered(NumberedProps)
        /// Glyph outlines, already positioned in the shape's local space.
        case glyphs(CGPath)
        /// A picture with its own pixels.
        case picture(ImageProps)
    }

    var content: Content
    var fill: NSColor?
    var stroke: NSColor?
    var strokeWidth: Double = 1
    /// Fill rule for self-overlapping ink outlines and glyph counters.
    var usesEvenOddFill = false
    /// Dash pattern and phase for the stroke, empty for a solid line.
    var dashes: [CGFloat] = []
    var dashPhase: CGFloat = 0
    /// The size of the letters that throw a soft shadow, 0 for none.
    var softShadow: Double = 0

    var cgPath: CGPath? {
        switch content {
        case let .path(path), let .glyphs(path): path
        case .redaction, .spotlight, .numbered, .picture: nil
        }
    }

    /// Whether this element transforms the screenshot underneath it rather than painting over it.
    /// Those are drawn in a first pass, below the spotlight.
    var isRedaction: Bool {
        if case .redaction = content { return true }
        return false
    }

    var isSpotlight: Bool {
        if case .spotlight = content { return true }
        return false
    }
}

/// Turns shapes into render elements, in the shape's own local space.
enum AnnoShapeRenderer {
    static func elements(for shape: AnnoShape, in document: AnnoDocument) -> [RenderElement] {
        switch shape.kind {
        case let .geo(props):
            geoElements(props)
        case let .draw(props):
            drawElements(props)
        case .arrow:
            arrowElements(shape, in: document)
        case let .text(props):
            textElements(props)
        case let .redaction(props):
            [RenderElement(content: .redaction(props))]
        case let .highlight(props):
            [RenderElement(content: .spotlight(CGSize(width: props.w, height: props.h)))]
        case let .numbered(props):
            [RenderElement(content: .numbered(props))]
        case let .image(props):
            [RenderElement(content: .picture(props))]
        }
    }

    // MARK: - Text

    private static func textElements(_ props: TextProps) -> [RenderElement] {
        let style = props.style ?? .plain
        // A box already shows while its first letter is typed; without one there is nothing to draw.
        guard !props.text.isEmpty || style.hasBox else { return [] }
        let glyphs = TextMeasure.glyphPath(props)
        var elements: [RenderElement] = []
        switch style {
        case .plain, .shadow, .typewriter:
            break
        case .outline:
            // Stroked on both sides of the letters' edge; the fill then covers the inner half.
            elements.append(RenderElement(
                content: .glyphs(glyphs),
                stroke: props.swatch.contrastNSColor,
                strokeWidth: props.fontSize * 0.2
            ))
        case .box:
            elements.append(RenderElement(
                content: .path(boxPath(props, cornerRadius: 0.08)),
                fill: props.swatch.nsColor
            ))
        case .roundedBox:
            elements.append(RenderElement(
                content: .path(boxPath(props, cornerRadius: 0.4)),
                fill: props.swatch.nsColor
            ))
        case .outlinedBox:
            elements.append(RenderElement(
                content: .path(boxPath(props, cornerRadius: 0.2, border: 0.08)),
                fill: props.swatch.contrastNSColor,
                stroke: props.swatch.nsColor,
                strokeWidth: props.fontSize * 0.08
            ))
        }
        elements.append(RenderElement(
            content: .glyphs(glyphs),
            fill: props.textColor,
            stroke: nil,
            // Non-zero, not even-odd. OpenType contours are wound so that counters (the hole in an
            // "o") come out hollow under non-zero anyway, and even-odd additionally punches a hole
            // wherever two glyphs overlap - which at bold weights is most of a sentence.
            usesEvenOddFill: false,
            softShadow: style == .shadow ? props.fontSize : 0
        ))
        return elements
    }

    /// The box behind a text, with its radius and border as parts of the font size. The border lies
    /// inside of the box.
    private static func boxPath(_ props: TextProps, cornerRadius: Double, border: Double = 0) -> CGPath {
        let inset = props.fontSize * border / 2
        let rect = CGRect(origin: .zero, size: TextMeasure.measure(props)).insetBy(dx: inset, dy: inset)
        let radius = Swift.min(props.fontSize * cornerRadius, rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // MARK: - Draw

    private static func drawElements(_ props: DrawProps) -> [RenderElement] {
        guard !props.points.isEmpty else { return [] }

        if props.marker == true {
            return [RenderElement(content: .path(markerPath(props)), fill: props.swatch.nsColor)]
        }

        let options = FreehandSettings.forDrawShape(
            isPen: props.isPen,
            isComplete: props.isComplete,
            strokeWidth: props.strokeWidth,
            forceComplete: false,
            forceSolid: false
        )
        let ink = SvgInk.render(props.points, options)
        return [RenderElement(
            content: .path(ink.path),
            fill: props.swatch.nsColor,
            stroke: nil,
            // The outline can double back on itself at tight corners; non-zero winding keeps those
            // overlaps solid instead of punching holes in the stroke.
            usesEvenOddFill: false
        )]
    }

    /// The area of a highlighter stroke. An `outset` makes it larger on every side.
    static func markerPath(_ props: DrawProps, outset: Double = 0) -> CGPath {
        guard let band = markerBand(props, outset: outset) else {
            return SvgInk.render(props.points, markerInk(props, outset: outset)).path
        }
        let path = CGMutablePath()
        path.addLines(between: band.map(\.cgPoint))
        path.closeSubpath()
        return path
    }

    /// The same area as a polygon, for hit tests and the selection frame.
    static func markerOutline(_ props: DrawProps) -> [Vec] {
        markerBand(props, outset: 0) ?? StrokeOutline.getStroke(props.points, markerInk(props, outset: 0))
    }

    /// A straight highlighter stroke has flat ends, so it covers a line of text as a rectangle.
    private static func markerBand(_ props: DrawProps, outset: Double) -> [Vec]? {
        guard props.points.count == 2 else { return nil }
        let along = Vec.sub(props.points[1], props.points[0]).uni
        let start = Vec.sub(props.points[0], Vec.mul(along, outset))
        let end = Vec.add(props.points[1], Vec.mul(along, outset))
        let side = Vec.mul(along.per, props.strokeWidth / 2 + outset)
        return [Vec.add(start, side), Vec.add(end, side), Vec.sub(end, side), Vec.sub(start, side)]
    }

    /// A marker is equally wide everywhere, whatever the speed or the pressure.
    private static func markerInk(_ props: DrawProps, outset: Double) -> StrokeOptions {
        FreehandSettings.forDrawShape(
            isPen: props.isPen,
            isComplete: props.isComplete,
            strokeWidth: props.strokeWidth + outset * 2,
            forceComplete: false,
            forceSolid: true
        )
    }

    // MARK: - Geo

    private static func geoElements(_ props: GeoProps) -> [RenderElement] {
        let path = GeoPaths.path(for: props)

        if props.fill != .none {
            return [RenderElement(
                content: .path(path.solidPath()),
                fill: props.swatch.nsColor,
                stroke: nil
            )]
        }
        return [strokeElement(
            path: path,
            dash: props.dash,
            strokeWidth: props.strokeWidth,
            color: props.swatch.nsColor,
            seed: ""
        )]
    }

    /// Stroke a path in whichever dash style is asked for.
    private static func strokeElement(
        path: PathBuilder,
        dash: DashStyle,
        strokeWidth: Double,
        color: NSColor,
        seed: String
    ) -> RenderElement {
        switch dash {
        case .draw:
            let opts = PathBuilder.DrawOptions(strokeWidth: strokeWidth, randomSeed: seed)
            return RenderElement(
                content: .path(path.drawPath(opts)),
                fill: nil,
                stroke: color,
                strokeWidth: strokeWidth
            )
        case .solid:
            return RenderElement(
                content: .path(path.solidPath()),
                fill: nil,
                stroke: color,
                strokeWidth: strokeWidth
            )
        case .dashed, .dotted:
            // Each segment carries its own pattern, so dashes meet cleanly at a rectangle's corners
            // instead of wrapping around them.
            let segments = path.dashedSegments(strokeWidth: strokeWidth, style: dash)
            let combined = CGMutablePath()
            for segment in segments { combined.addPath(segment.path) }
            let first = segments.first
            return RenderElement(
                content: .path(combined),
                fill: nil,
                stroke: color,
                strokeWidth: strokeWidth,
                dashes: first?.dashes ?? [],
                dashPhase: first?.phase ?? 0
            )
        }
    }

    // MARK: - Arrow

    private static func arrowElements(_ shape: AnnoShape, in document: AnnoDocument) -> [RenderElement] {
        guard let props = shape.arrowProps,
              let info = document.arrowInfo(shape.id),
              info.isValid else { return [] }

        if props.tapered == true {
            // The geometry of an arrow is the middle of its body, bent and bound as it is drawn.
            let outline = TaperedArrow.outline(
                along: document.geometry(shape).vertices.map(\.cgPoint),
                strokeWidth: props.strokeWidth
            )
            guard !outline.isEmpty else { return [] }
            let path = CGMutablePath()
            path.addLines(between: outline)
            path.closeSubpath()
            return [RenderElement(
                content: .path(path),
                fill: props.swatch.nsColor,
                // A thin line in the same color rounds the corners.
                stroke: props.swatch.nsColor,
                strokeWidth: props.strokeWidth * 0.3
            )]
        }

        var elements: [RenderElement] = []
        elements.append(strokeElement(
            path: ArrowPath.body(info),
            dash: props.dash,
            strokeWidth: props.strokeWidth,
            color: props.swatch.nsColor,
            seed: shape.id.raw
        ))

        for side in [ArrowTerminal.start, ArrowTerminal.end] {
            guard let head = Arrowheads.path(info, side, props.strokeWidth) else { continue }
            elements.append(RenderElement(
                content: .path(head.path.solidPath()),
                fill: head.isFilled ? props.swatch.nsColor : nil,
                stroke: props.swatch.nsColor,
                strokeWidth: props.strokeWidth
            ))
        }

        return elements
    }
}
