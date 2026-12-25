import SwiftUI

/// Asks for a new size of the image.
struct AnnotationResizeSheet: View {
    private enum Field: Hashable {
        case width, height, scale
    }

    let onResize: (CGSize) -> Void
    private let current: CGSize
    @State private var draft: ImageResizeDraft
    /// What is being typed, which may not be a number yet.
    @State private var typed: (field: Field, text: String)?
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    /// - Parameter original: the size that counts as 100 %.
    init(original: CGSize, current: CGSize, onResize: @escaping (CGSize) -> Void) {
        self.current = current
        self.onResize = onResize
        _draft = State(initialValue: ImageResizeDraft(original: original, current: current))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Resize Image").font(.headline)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                row("Width", .width, unit: "pixels")
                row("Height", .height, unit: "pixels")
                row("Scale", .scale, unit: "percent")
            }

            Toggle("Keep proportions", isOn: $draft.keepsRatio)

            VStack(alignment: .leading, spacing: 4) {
                Text("New size: \(draft.width) × \(draft.height) pixels").monospacedDigit()
                if draft.isTooLarge {
                    Text("This is larger than BetterShot can edit.").foregroundStyle(.red)
                }
            }
            .font(.callout)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Resize") {
                    dismiss()
                    onResize(draft.size)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.isTooLarge || draft.size == current || typed.map { (Int($0.text) ?? 0) < 1 } == true)
            }
        }
        .padding(20)
        .frame(width: 300)
        .onAppear { focus = .width }
        .onChange(of: focus) { _, _ in typed = nil }
    }

    private func row(_ title: String, _ field: Field, unit: String) -> some View {
        GridRow {
            Text(title)
            TextField(title, text: text(of: field))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .focused($focus, equals: field)
                .accessibilityLabel("\(title) in \(unit)")
            Text(unit).foregroundStyle(.secondary)
        }
    }

    /// Follows every key, so the button never uses a size that is not the one in the fields.
    private func text(of field: Field) -> Binding<String> {
        let shown = typed.flatMap { $0.field == field ? $0.text : nil } ?? String(value(of: field))
        return Binding(get: { shown }, set: { text in
            guard text != shown else { return }
            typed = (field, text)
            guard let value = Int(text) else { return }
            switch field {
            case .width: draft.setWidth(value)
            case .height: draft.setHeight(value)
            case .scale: draft.setPercent(value)
            }
        })
    }

    private func value(of field: Field) -> Int {
        switch field {
        case .width: draft.width
        case .height: draft.height
        case .scale: draft.percent
        }
    }
}
