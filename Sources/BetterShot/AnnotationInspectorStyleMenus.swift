//
//  AnnotationInspectorStyleMenus.swift
//  BetterShot
//

import AppKit
import SwiftUI

/// A compact palette shared by annotation, text, and border controls.
/// All presets, the system color panel, and the eyedropper stay visible without scrolling.
struct AnnotationSwatchStrip: View {
    let selectedSwatch: AnnotationSwatch
    var palette: [AnnotationSwatch] = AnnotationSwatch.allCases
    /// Whether the colors that the user saved for the drawing tools follow below.
    var showsSavedColors = false
    let onSelect: (AnnotationSwatch) -> Void

    @AppStorage(AppPreferences.savedColorsKey) private var storedColors = Data()

    private static let swatchDiameter: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.rowSpacing) {
            grid {
                ForEach(palette) { swatch in
                    swatchButton(for: swatch)
                }
                customWell
                eyedropper
            }
            if showsSavedColors { savedColors }
        }
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: InspectorMetrics.rowSpacing), count: 6),
            alignment: .leading,
            spacing: InspectorMetrics.rowSpacing,
            content: content
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var savedColors: some View {
        let colors = AppPreferences.savedColors(in: storedColors)
        HStack {
            InspectorGroupLabel("Saved Colors")
            Spacer(minLength: 0)
            Button {
                AppPreferences.saveColor(selectedSwatch)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!AppPreferences.canSaveColor(selectedSwatch, to: colors))
            .help("Save the current color")
            .accessibilityLabel("Save the current color")
        }
        if !colors.isEmpty {
            grid {
                ForEach(colors) { swatch in
                    swatchButton(for: swatch)
                        .contextMenu {
                            Button("Remove Color") { AppPreferences.removeSavedColor(swatch) }
                        }
                }
            }
        }
    }

    private func swatchButton(for swatch: AnnotationSwatch) -> some View {
        Button {
            onSelect(swatch)
        } label: {
            swatchCircle(
                fill: AnyShapeStyle(swatch.color),
                isSelected: selectedSwatch == swatch
            )
        }
        .buttonStyle(.plain)
        .help(swatch.accessibilityTitle.localizedCapitalized)
        .accessibilityLabel(swatch.accessibilityTitle)
        .accessibilityAddTraits(selectedSwatch == swatch ? .isSelected : [])
    }

    private var customWell: some View {
        Button {
            AnnotationColorPanelBridge.shared.present(
                current: selectedSwatch.nsColor
            ) { color in
                onSelect(.custom(from: color))
            }
        } label: {
            swatchCircle(
                fill: isCustomSelected
                    ? AnyShapeStyle(selectedSwatch.color)
                    : AnyShapeStyle(AngularGradient(
                        colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                        center: .center
                      )),
                isSelected: isCustomSelected
            )
        }
        .buttonStyle(.plain)
        .help("Custom color")
        .accessibilityLabel("Custom color")
        .accessibilityValue(isCustomSelected ? selectedSwatch.accessibilityTitle : "")
        .accessibilityAddTraits(isCustomSelected ? .isSelected : [])
    }

    private var eyedropper: some View {
        Button {
            Task {
                guard let color = await NSColorSampler().sample() else { return }
                onSelect(.custom(from: color))
            }
        } label: {
            swatchCircle(fill: AnyShapeStyle(Color.primary.opacity(0.06)), isSelected: false)
                .overlay {
                    Image(systemName: "eyedropper")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
        }
        .buttonStyle(.plain)
        .help("Pick a color from the screen")
        .accessibilityLabel("Pick a color from the screen")
    }

    private func swatchCircle(fill: AnyShapeStyle, isSelected: Bool) -> some View {
        Circle()
            .fill(fill)
            .frame(width: Self.swatchDiameter, height: Self.swatchDiameter)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .padding(2.5)
            .overlay {
                if isSelected {
                    Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .contentShape(Circle().inset(by: -2))
    }

    private var isCustomSelected: Bool {
        !palette.contains(selectedSwatch)
    }
}

/// Stroke width as a segmented dot scale, using the same segmented control as
/// every other choice picker in the inspector.
struct AnnotationStrokePicker: View {
    let strokeWidth: CGFloat
    let onSelect: (CGFloat) -> Void

    private static let widths: [CGFloat] = [2, 4, 6, 8, 12]

    var body: some View {
        InspectorSegmented(
            options: Self.widths,
            // A width that comes back from a picture's own pixels is not exactly the same number.
            isSelected: { abs($0 - strokeWidth) < 0.01 },
            onTap: onSelect,
            label: { width in
                Circle()
                    .frame(width: dotDiameter(for: width), height: dotDiameter(for: width))
                    .help("\(Int(width)) px")
                    .accessibilityLabel("\(Int(width)) pixels")
            },
            height: InspectorMetrics.controlHeight
        )
    }

    private func dotDiameter(for width: CGFloat) -> CGFloat {
        min(width + 2, 13)
    }
}

/// Routes the shared `NSColorPanel` to whichever swatch strip opened it last.
/// The panel sends continuous `changeColor` actions while the user scrubs, so
/// annotations update live just like the old popover's embedded picker.
@MainActor
final class AnnotationColorPanelBridge: NSObject {
    static let shared = AnnotationColorPanelBridge()

    private var onChange: ((NSColor) -> Void)?

    func present(current: NSColor, onChange: @escaping (NSColor) -> Void) {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = current
        self.onChange = onChange
        panel.setTarget(self)
        panel.setAction(#selector(colorDidChange(_:)))
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func colorDidChange(_ sender: NSColorPanel) {
        onChange?(sender.color)
    }
}
