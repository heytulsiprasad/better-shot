import CoreGraphics
import Foundation

/// The inspector's controls for the drawing tools. Like the text controls, each of them sets what the
/// next object gets and changes whatever is selected.
extension AnnotationEditorModel {
    /// What the inspector shows: the style of the first selected object, or else the remembered one.
    var inspectedOptions: AnnotationToolOptions {
        var options = toolOptions
        if let shape = engine.selectedShapes.first {
            options.show(shape, strokeWidth: engine.sliderStrokeWidth(shape.strokeWidth))
        }
        return options
    }

    /// The highlighter and the blackout have a color of their own. All other tools share one.
    var inspectedSwatch: AnnotationSwatch {
        let options = inspectedOptions
        return switch inspectedTool {
        case .highlighter: options.markerSwatch
        case .blackout: options.blackoutSwatch
        default: engine.selectedShapes.first?.swatch ?? selectedSwatch
        }
    }

    /// Whether the heads and the bend of an arrow can be changed. A line gets them only once it is there.
    var isArrowStyleAvailable: Bool {
        engine.selectedShapes.first?.isArrow ?? (selectedTool == .arrow)
    }

    /// One undo step for a whole drag of a slider.
    func beginStyleDrag() {
        if !engine.selectedIds.isEmpty { engine.markUndo() }
    }

    /// The next object gets the style of the selected one, as with the color and the width.
    func rememberOptions(of shape: AnnoShape) {
        let before = toolOptions
        var options = before
        options.show(shape, strokeWidth: 0)
        // A highlight on text is as wide as its line, and an old redaction must not make new ones less safe.
        options.markerWidth = before.markerWidth
        options.isBlurRandom = before.isBlurRandom
        options.isPixelateRandom = before.isPixelateRandom
        // Bending one arrow by hand must not bend all the next ones.
        options.arrow.isCurved = before.arrow.isCurved && [.standard, .curved].contains(options.arrow.style)
        if shape.tool == .line {
            options.arrow = before.arrow
            options.arrow.dash = shape.arrowProps?.dash ?? .solid
        }
        if options != before { toolOptions = options }
    }

    private func setOption<Value>(
        _ option: WritableKeyPath<AnnotationToolOptions, Value>,
        to value: Value,
        marksUndo: Bool = true,
        apply: (inout AnnoShape) -> Void
    ) {
        toolOptions[keyPath: option] = value
        saveAnnotationPreset()
        engine.applyStyleToSelection(marksUndo: marksUndo, apply)
    }

    // MARK: - Every colored object

    func setOpacity(_ opacity: Double) {
        setOption(inspectedTool == .highlighter ? \.markerOpacity : \.opacity, to: opacity, marksUndo: false) { shape in
            if shape.tool.supportsColorStyle { shape.opacity = opacity }
        }
    }

    func setShadow(_ hasShadow: Bool) {
        setOption(\.hasShadow, to: hasShadow) { shape in
            if shape.tool.supportsColorStyle, !shape.isMarker { shape.shadow = hasShadow ? true : nil }
        }
    }

    // MARK: - Highlighter

    func setMarkerWidth(_ width: Double) {
        let pageWidth = engine.pageStrokeWidth(width)
        setOption(\.markerWidth, to: width, marksUndo: false) { shape in
            guard case var .draw(props) = shape.kind, props.marker == true else { return }
            props.strokeWidth = pageWidth
            shape.kind = .draw(props)
        }
    }

    // MARK: - Arrows and lines

    func setArrowStyle(_ style: ArrowStyle) {
        var look = toolOptions.arrow
        look.style = style
        setArrowOption(\.self, to: look) { $0.setStyle(style) }
    }

    func setArrowhead(_ head: Arrowhead, at terminal: ArrowTerminal) {
        if terminal == .start {
            setArrowOption(\.start, to: head) { $0.arrowheadStart = head }
        } else {
            setArrowOption(\.end, to: head) { $0.arrowheadEnd = head }
        }
    }

    func setDash(_ dash: DashStyle) {
        setArrowOption(\.dash, to: dash) { $0.dash = dash }
    }

    private func setArrowOption<Value>(
        _ option: WritableKeyPath<ArrowLook, Value>, to value: Value, apply: (inout ArrowProps) -> Void
    ) {
        setOption((\AnnotationToolOptions.arrow).appending(path: option), to: value) { shape in
            guard case var .arrow(props) = shape.kind else { return }
            apply(&props)
            shape.kind = .arrow(props)
        }
    }

    // MARK: - Text

    func setTextStyle(_ style: AnnoTextStyle) {
        setOption(\.textStyle, to: style) { shape in
            guard case var .text(props) = shape.kind else { return }
            let before = TextMeasure.boxPadding(props).side
            props.style = style == .plain ? nil : style
            // The box grows around the letters, so they stay where they are and wrap as before.
            let growth = TextMeasure.boxPadding(props).side - before
            if !props.autoSize { props.w += growth * 2 }
            let origin = shape.pageTransform.applyToPoint(Vec(-growth, 0))
            shape.x = origin.x
            shape.y = origin.y
            shape.kind = .text(props)
        }
    }

    // MARK: - Counters

    func setCounterStyle(_ style: CounterStyle) {
        setCounterOption(\.counterStyle, to: style) { $0.style = style == .filled ? nil : style }
    }

    func setCounterUsesLetters(_ usesLetters: Bool) {
        if usesLetters != toolOptions.counterUsesLetters { engine.counterSeries = [] }
        setCounterOption(\.counterUsesLetters, to: usesLetters) { $0.usesLetters = usesLetters ? true : nil }
    }

    private func setCounterOption<Value>(
        _ option: WritableKeyPath<AnnotationToolOptions, Value>, to value: Value,
        apply: (inout NumberedProps) -> Void
    ) {
        setOption(option, to: value) { shape in
            guard case var .numbered(props) = shape.kind else { return }
            apply(&props)
            shape.kind = .numbered(props)
        }
    }

    /// Starts a new series, which only the next counters belong to.
    func setCounterStart(_ start: Int, continues: Bool) {
        engine.counterSeries = []
        toolOptions.counterStart = start
        toolOptions.counterContinues = continues
        saveAnnotationPreset()
    }

    /// What the next click with the counter tool puts down.
    var nextCounterLabel: String {
        CounterNumbering.label(engine.nextNumberedValue, usesLetters: toolOptions.counterUsesLetters)
    }

    var canRenumberCounters: Bool {
        _ = revision
        return !engine.renumberedCounters.isEmpty
    }

    // MARK: - Redactions

    func setRandomBlocks(_ isRandom: Bool, for kind: RedactionKind) {
        setOption(kind == .blur ? \.isBlurRandom : \.isPixelateRandom, to: isRandom) { shape in
            guard case var .redaction(props) = shape.kind, props.kind == kind else { return }
            props.seed = isRandom ? props.seed ?? UUID() : nil
            shape.kind = .redaction(props)
        }
    }
}

private extension AnnotationToolOptions {
    /// Takes over the style of an object, as far as it has one.
    /// - Parameter strokeWidth: the width of its line, on the scale of the inspector.
    mutating func show(_ shape: AnnoShape, strokeWidth: Double) {
        if shape.isMarker {
            markerOpacity = shape.opacity
        } else if shape.tool.supportsColorStyle {
            opacity = shape.opacity
            hasShadow = shape.shadow == true
        }
        switch shape.kind {
        case let .draw(props) where props.marker == true:
            markerSwatch = props.swatch
            markerWidth = strokeWidth
        case let .arrow(props):
            arrow = props.look
        case let .text(props):
            textStyle = props.style ?? .plain
        case let .numbered(props):
            counterStyle = props.style ?? .filled
            counterUsesLetters = props.usesLetters == true
        case let .redaction(props):
            switch props.kind {
            case .blur: isBlurRandom = props.seed != nil
            case .pixelate: isPixelateRandom = props.seed != nil
            case .blackout: blackoutSwatch = props.swatch ?? .black
            }
        default:
            break
        }
    }
}
