import AppKit
import SwiftUI

/// The options of the active tool, or of the selected objects.
struct AnnotationToolInspector: View {
    @Bindable var model: AnnotationEditorModel
    let onEditorAction: () -> Void

    var body: some View {
        let options = model.inspectedOptions
        if model.hasInspectorStyleControls, let tool = model.inspectedTool {
            InspectorSection(
                title: model.selectionCount > 1 ? "\(model.selectionCount) Objects" : tool.title,
                accessory: {
                    if tool == .numberedCircle { counterMenu }
                },
                content: {
                    VStack(alignment: .leading, spacing: InspectorMetrics.rowSpacing) {
                        if model.isColorStyleAvailable || tool == .blackout { colors(for: tool) }
                        if model.isStrokeStyleAvailable { strokeWidth }
                        if model.isRedactionStyleAvailable { strength }
                        switch tool {
                        case .highlighter: highlighterControls
                        case .line, .arrow: arrowControls(isTapered: tool == .arrow && options.arrow.isTapered)
                        case .text: textControls
                        case .numberedCircle: counterControls(options)
                        case .blur: blurControls(isSecure: options.isBlurSecure)
                        case .pixelate: pixelateControls(isRandom: options.isPixelateRandom)
                        default: EmptyView()
                        }
                        if model.isColorStyleAvailable { opacityAndShadow(of: tool) }
                    }
                }
            )
            InspectorSectionDivider()
        }
    }

    // MARK: - Every tool

    private func colors(for tool: AnnotationTool) -> some View {
        AnnotationSwatchStrip(
            selectedSwatch: model.inspectedSwatch,
            palette: tool == .highlighter ? AnnotationSwatch.markers : AnnotationSwatch.allCases,
            showsSavedColors: true
        ) { swatch in
            edit { model.setSwatch(swatch) }
        }
    }

    private var strokeWidth: some View {
        InspectorRow("Width") {
            AnnotationStrokePicker(strokeWidth: model.strokeWidth) { width in
                edit { model.setStrokeWidth(width) }
            }
        }
    }

    @ViewBuilder
    private func opacityAndShadow(of tool: AnnotationTool) -> some View {
        slider(
            "Opacity", tool == .highlighter ? \.markerOpacity : \.opacity, range: 0.1...1, format: .percent()
        ) { model.setOpacity($0) }
        if tool != .highlighter {
            switchRow("Shadow", \.hasShadow) { model.setShadow($0) }
        }
    }

    // MARK: - Highlighter

    @ViewBuilder
    private var highlighterControls: some View {
        slider("Width", \.markerWidth, range: 4...48, format: .integer) { model.setMarkerWidth($0) }
        caption("On text, a stroke marks the line from word to word. Hold ⌘ to draw freehand, or ⇧ for a straight line.")
    }

    // MARK: - Arrows and lines

    @ViewBuilder
    private func arrowControls(isTapered: Bool) -> some View {
        if model.isArrowStyleAvailable {
            segments(ArrowStyle.allCases, \.arrow.style, title: { $0.title }) { model.setArrowStyle($0) }
            InspectorRow("Ends") {
                HStack(spacing: 6) {
                    headMenu("Start of the arrow", \.arrow.start, at: .start)
                    headMenu("End of the arrow", \.arrow.end, at: .end)
                }
            }
            // A tapered arrow is one shape, which has its head built in.
            .disabled(isTapered)
        }
        InspectorRow("Line") {
            InspectorMenu(
                title: "Line style",
                options: [DashStyle.solid, .dashed, .dotted, .draw],
                selection: binding(\.arrow.dash) { model.setDash($0) },
                name: { $0.label },
                picture: { Self.dashPictures[$0] ?? NSImage() }
            )
        }
        .disabled(isTapered)
    }

    private func headMenu(
        _ title: String, _ option: KeyPath<AnnotationToolOptions, Arrowhead>, at terminal: ArrowTerminal
    ) -> some View {
        InspectorMenu(
            title: title,
            options: Arrowhead.allCases,
            selection: binding(option) { model.setArrowhead($0, at: terminal) },
            name: { $0.rawValue.capitalized },
            picture: { (terminal == .start ? Self.startPictures : Self.endPictures)[$0] ?? NSImage() }
        )
    }

    private static let startPictures = pictures(of: Arrowhead.allCases) { ArrowLook(start: $0, end: .none) }
    private static let endPictures = pictures(of: Arrowhead.allCases) { ArrowLook(end: $0) }
    private static let dashPictures = pictures(of: DashStyle.allCases) { ArrowLook(end: .none, dash: $0) }

    /// A short line in each look, from the renderer that draws the arrows on the picture.
    private static func pictures<Option: Hashable>(
        of options: [Option], look: (Option) -> ArrowLook
    ) -> [Option: NSImage] {
        let size = CGSize(width: 40, height: 14)
        return Dictionary(uniqueKeysWithValues: options.map { option in
            var props = ArrowProps()
            props.swatch = .black
            props.strokeWidth = 2
            props.end = Vec(Double(size.width) - 8, 0)
            props.look = look(option)
            let document = AnnoDocument()
            document.add(AnnoShape(id: AnnoShapeID("picture"), x: 4, y: Double(size.height) / 2, kind: .arrow(props)))

            let image = NSImage(size: size, flipped: true) { _ in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                AnnoShapeDrawing.draw(document, in: context, target: AnnoShapeDrawing.Target(
                    transform: .identity, pageSize: size, isFlippedContext: true
                ))
                return true
            }
            image.isTemplate = true
            return (option, image)
        })
    }

    // MARK: - Text

    @ViewBuilder
    private var textControls: some View {
        InspectorRow("Style") {
            InspectorMenu(
                title: "Text style",
                options: AnnoTextStyle.allCases,
                selection: binding(\.textStyle) { model.setTextStyle($0) },
                name: { $0.title }
            )
        }
        if model.isTextStyleAvailable { AnnotationTextStyleControls(model: model) }
    }

    // MARK: - Counters

    @ViewBuilder
    private func counterControls(_ options: AnnotationToolOptions) -> some View {
        segments(CounterStyle.allCases, \.counterStyle, title: { $0.title }) { model.setCounterStyle($0) }
        segments([false, true], \.counterUsesLetters, title: { $0 ? "A  B  C" : "1  2  3" }) {
            model.setCounterUsesLetters($0)
        }
        // There is no letter for 0.
        let first = options.counterUsesLetters ? 1 : 0
        InspectorSlider(
            "Start at",
            value: Binding(
                get: { CGFloat(max(first, model.toolOptions.counterStart)) },
                set: { start in
                    edit { model.setCounterStart(Int(start.rounded()), continues: options.counterContinues) }
                }
            ),
            range: CGFloat(first)...99,
            format: options.counterUsesLetters ? Self.letters : .integer
        )
        switchRow("Continue from the highest", \.counterContinues) {
            model.setCounterStart(options.counterStart, continues: $0)
        }
        caption("Next: \(model.nextCounterLabel)")
    }

    private static let letters: InspectorValueFormat = {
        var format = InspectorValueFormat.integer
        format.namedValues = Dictionary(uniqueKeysWithValues: (1...99).map { value in
            (CGFloat(value), CounterNumbering.label(value, usesLetters: true))
        })
        return format
    }()

    private var counterMenu: some View {
        Menu {
            Button(ShortcutService.Action.imageRenumberCounters.title) {
                edit { model.engine.renumberCounters() }
            }
            .disabled(!model.canRenumberCounters)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Options for all counters")
        .accessibilityLabel("Options for all counters")
    }

    // MARK: - Redactions

    private var strength: some View {
        InspectorSlider(
            "Strength",
            value: Binding(
                get: { model.redactionDensity },
                set: { density in edit { model.setRedactionDensity(density) } }
            ),
            range: 0.15...1,
            format: .percent(),
            onEditingChanged: beginDrag
        )
    }

    @ViewBuilder
    private func blurControls(isSecure: Bool) -> some View {
        segments([false, true], \.isBlurSecure, title: { $0 ? "Secure" : "Smooth" }) {
            model.setRandomBlocks($0, for: .blur)
        }
        caption(isSecure
            ? "Random blocks under the blur: the original can't be calculated back. Only Black out keeps nothing of it."
            : "Somebody could calculate a smooth blur back. Use Secure for secrets.")
    }

    @ViewBuilder
    private func pixelateControls(isRandom: Bool) -> some View {
        switchRow("Random blocks", \.isPixelateRandom) { model.setRandomBlocks($0, for: .pixelate) }
        caption(isRandom
            ? "The blocks are changed at random: the original can't be calculated back. Only Black out keeps nothing of it."
            : "Somebody could guess the text under plain blocks. Use random blocks for secrets.")
    }

    // MARK: - Building blocks

    /// A change here takes the focus out of the inspector's text field, as everywhere in the editor.
    private func edit(_ change: () -> Void) {
        onEditorAction()
        change()
    }

    private func beginDrag(_ isEditing: Bool) {
        if isEditing { model.beginStyleDrag() }
    }

    private func binding<Value>(
        _ option: KeyPath<AnnotationToolOptions, Value>, set: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: { model.inspectedOptions[keyPath: option] }, set: { value in edit { set(value) } })
    }

    private func slider(
        _ title: String,
        _ option: KeyPath<AnnotationToolOptions, Double>,
        range: ClosedRange<CGFloat>,
        format: InspectorValueFormat,
        set: @escaping (Double) -> Void
    ) -> some View {
        InspectorSlider(
            title,
            value: Binding(
                get: { CGFloat(model.inspectedOptions[keyPath: option]) },
                set: { value in edit { set(Double(value)) } }
            ),
            range: range,
            format: format,
            onEditingChanged: beginDrag
        )
    }

    private func segments<Option: Hashable>(
        _ options: [Option],
        _ option: KeyPath<AnnotationToolOptions, Option>,
        title: @escaping (Option) -> String,
        select: @escaping (Option) -> Void
    ) -> some View {
        InspectorSegmented(
            options: options,
            isSelected: { $0 == model.inspectedOptions[keyPath: option] },
            onTap: { choice in edit { select(choice) } },
            label: { choice in
                Text(title(choice))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .help(title(choice))
            }
        )
    }

    private func switchRow(
        _ title: String, _ option: KeyPath<AnnotationToolOptions, Bool>, set: @escaping (Bool) -> Void
    ) -> some View {
        HStack {
            InspectorGroupLabel(title)
            Spacer(minLength: 0)
            Toggle(title, isOn: binding(option, set: set))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .help(title)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.inspectorLabel)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
