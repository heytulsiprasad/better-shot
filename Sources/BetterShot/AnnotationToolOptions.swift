import Foundation

enum ArrowStyle: String, CaseIterable, Identifiable {
    case standard
    case curved
    case double
    case tapered

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// How an arrow looks, apart from its color and width.
struct ArrowLook: Codable, Equatable {
    var start: Arrowhead = .none
    var end: Arrowhead = .arrow
    var dash: DashStyle = .solid
    var isCurved = false
    var isTapered = false

    var style: ArrowStyle {
        get {
            if isTapered { return .tapered }
            if start != .none, end != .none { return .double }
            return isCurved ? .curved : .standard
        }
        set {
            isTapered = newValue == .tapered
            isCurved = newValue == .curved
            if end == .none { end = .arrow }
            if newValue != .double { start = .none } else if start == .none { start = end }
        }
    }
}

extension ArrowProps {
    var look: ArrowLook {
        get {
            ArrowLook(
                start: arrowheadStart,
                end: arrowheadEnd,
                dash: dash,
                isCurved: !ArrowShared.isArrowStraight(self),
                isTapered: tapered == true
            )
        }
        set {
            if newValue.isCurved != look.isCurved { bend = newValue.isCurved ? curvedBend : 0 }
            arrowheadStart = newValue.start
            arrowheadEnd = newValue.end
            dash = newValue.dash
            tapered = newValue.isTapered ? true : nil
        }
    }

    /// Changes an arrow that is already there. Two heads and a tapered body work with a bend too, so
    /// only Standard straightens it.
    mutating func setStyle(_ style: ArrowStyle) {
        var changed = look
        let isBent = changed.isCurved
        changed.style = style
        if style != .standard, isBent { changed.isCurved = true }
        look = changed
    }

    /// What a curved arrow starts with. The bend is visible from the first few pixels on.
    var curvedBend: Double {
        let length = Vec.dist(start, end)
        return -Swift.max(length * 0.2, Swift.min(10, length / 2))
    }
}

/// What the drawing tools remember for the next object, besides the color, the width and the type.
struct AnnotationToolOptions: Codable, Equatable {
    var opacity: Double = 1
    var hasShadow = false

    var markerSwatch = AnnotationSwatch.markers[0]
    /// On the scale of the stroke width slider.
    var markerWidth: Double = 14
    var markerOpacity: Double = 1

    var arrow = ArrowLook()
    var textStyle = AnnoTextStyle.plain

    var counterStyle = CounterStyle.filled
    var counterUsesLetters = false
    var counterStart = 1
    /// Whether the next counter follows the highest one of the picture, or starts a series of its own.
    var counterContinues = true

    var isBlurSecure = false
    var isPixelateRandom = true
    var blackoutSwatch = AnnotationSwatch.black
}

// MARK: - New objects

extension AnnoEditor {
    /// A new object with the remembered opacity and shadow.
    func styled(_ shape: AnnoShape) -> AnnoShape {
        var shape = shape
        if shape.isMarker {
            shape.opacity = options.markerOpacity
        } else if shape.tool.supportsColorStyle {
            shape.opacity = options.opacity
            shape.shadow = options.hasShadow ? true : nil
        }
        return shape
    }

    /// A new redaction in the remembered style of its tool.
    func newRedaction(_ tool: AnnotationTool, width: Double, height: Double) -> RedactionProps {
        var props = RedactionProps()
        props.w = width
        props.h = height
        props.density = currentRedactionDensity
        switch tool {
        case .blackout:
            props.kind = .blackout
            props.swatch = options.blackoutSwatch
        case .blur:
            props.kind = .blur
            props.seed = options.isBlurSecure ? UUID() : nil
        default:
            props.kind = .pixelate
            props.seed = options.isPixelateRandom ? UUID() : nil
        }
        return props
    }
}

// MARK: - Counters

extension AnnoEditor {
    /// What the next counter shows. Numbers and letters are two sequences.
    var nextNumberedValue: Int {
        let values = document.shapes.compactMap { shape -> Int? in
            guard let props = shape.numberedProps, (props.usesLetters == true) == options.counterUsesLetters,
                  options.counterContinues || counterSeries.contains(shape.id) else { return nil }
            return props.value
        }
        return CounterNumbering.next(after: values, start: firstCounterValue(usesLetters: options.counterUsesLetters))
    }

    /// The counters whose value changes when the gaps close that deleted ones left.
    var renumberedCounters: [AnnoShapeID: Int] {
        var changes: [AnnoShapeID: Int] = [:]
        for usesLetters in [false, true] {
            let counters = document.shapes.filter { shape in
                shape.numberedProps.map { ($0.usesLetters == true) == usesLetters } ?? false
            }
            let values = counters.compactMap { $0.numberedProps?.value }
            let renumbered = CounterNumbering.renumbered(values, from: firstCounterValue(usesLetters: usesLetters))
            for (index, shape) in counters.enumerated() where values[index] != renumbered[index] {
                changes[shape.id] = renumbered[index]
            }
        }
        return changes
    }

    func renumberCounters() {
        let changes = renumberedCounters
        guard !changes.isEmpty else { return }
        markUndo()
        for (id, value) in changes {
            document.update(id) { shape in
                guard case var .numbered(props) = shape.kind else { return }
                props.value = value
                shape.kind = .numbered(props)
            }
        }
        notifyChanged()
    }

    /// Letters have no zero.
    private func firstCounterValue(usesLetters: Bool) -> Int {
        usesLetters ? Swift.max(1, options.counterStart) : options.counterStart
    }

    /// The end of a lone counter's pointer in page space. It has a handle of its own.
    var pointerTip: Vec? {
        guard selectedIds.count == 1, let shape = selectedShapes.first,
              let tip = shape.numberedProps?.tailTip else { return nil }
        return shape.pageTransform.applyToPoint(tip)
    }

    func dragPointerTip(id: AnnoShapeID, to pagePoint: Vec) {
        guard let shape = document.shape(id) else { return }
        let local = document.pointInShapeSpace(shape, pagePoint)
        document.update(id) { shape in
            guard case var .numbered(props) = shape.kind else { return }
            props.tail = Vec(local.x / props.diameter - 0.5, local.y / props.diameter - 0.5)
            shape.kind = .numbered(props)
        }
    }
}
