//
//  RecordingLookControls.swift
//  BetterShot
//
//  Inspector rows for click marks, shortcut captions and the sound of a
//  recording.
//

import AppKit
import SwiftUI

extension PointerPressLook {
    var color: Color {
        get { Color(.sRGB, red: red, green: green, blue: blue) }
        set {
            guard let color = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            red = color.redComponent
            green = color.greenComponent
            blue = color.blueComponent
        }
    }
}

struct PointerPressLookControls: View {
    @Binding var look: PointerPressLook
    /// The style belongs to the mark around the pointer, not to the press itself.
    let showsStyle: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.rowSpacing) {
            if showsStyle {
                InspectorSegmented(
                    options: PointerPressLook.Style.allCases,
                    isSelected: { $0 == look.style },
                    onTap: { look.style = $0 },
                    label: { Text($0.title).font(.inspectorLabel) }
                )
            }
            MarkSizeRow(size: $look.size)
            InspectorRow("Color") {
                ColorPicker("Click color", selection: $look.color, supportsOpacity: false)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .help("Choose the color that marks clicks")
            }
            Toggle("Animate", isOn: $look.isAnimated)
                .help("Grows and fades the mark. When off, it stays still while the click is shown.")
        }
        .padding(.top, 2)
    }
}

struct KeystrokeCaptionLookControls: View {
    @Binding var look: KeystrokeCaptionLook

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.groupLabelSpacing) {
            InspectorGroupLabel("Style")
            InspectorSegmented(
                options: KeystrokeCaptionLook.Style.allCases,
                isSelected: { $0 == look.style },
                onTap: { look.style = $0 },
                label: { Text($0.title).font(.inspectorLabel) }
            )
        }
        MarkSizeRow(size: $look.size)
    }
}

private struct MarkSizeRow: View {
    @Binding var size: RecordingMarkSize

    var body: some View {
        InspectorRow("Size") {
            InspectorSegmented(
                options: RecordingMarkSize.allCases,
                isSelected: { $0 == size },
                onTap: { size = $0 },
                label: { Text($0.shortTitle).font(.inspectorLabel).accessibilityLabel($0.title) }
            )
        }
    }
}

struct RecordingAudioLevelControls: View {
    @Binding var levels: RecordingAudioLevels
    let sources: [RecordingAudioSource]
    let onVolumeEditingChanged: (Bool) -> Void

    private var hasBoth: Bool { Set(sources.map(\.role)).count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.rowSpacing) {
            if sources.contains(where: { $0.role == .microphone }) {
                row("Microphone", volume: $levels.microphoneVolume, isMuted: $levels.isMicrophoneMuted)
            }
            if sources.contains(where: { $0.role == .systemAudio }) {
                row("System audio", volume: $levels.systemVolume, isMuted: $levels.isSystemMuted)
            }
            if sources.contains(where: { $0.role == .microphone && $0.channels > 1 }) {
                Toggle("Mono", isOn: $levels.isMicrophoneMono)
                    .toggleStyle(.checkbox)
                    .font(.inspectorLabel)
                    .help("Plays a voice that was recorded on one side on both sides")
            }
        }
    }

    /// The only track of a recording needs no name and no mute: its volume goes down to 0 %.
    private func row(_ title: String, volume: Binding<Double>, isMuted: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if hasBoth {
                HStack(spacing: 0) {
                    InspectorGroupLabel(title)
                    Spacer(minLength: 0)
                    Button { isMuted.wrappedValue.toggle() } label: {
                        Image(systemName: isMuted.wrappedValue ? "speaker.slash.fill" : "speaker.wave.2")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isMuted.wrappedValue ? EditorChrome.accent : .secondary)
                            .frame(width: 24, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isMuted.wrappedValue ? "Unmute \(title.lowercased())" : "Mute \(title.lowercased())")
                    .accessibilityLabel("Mute \(title.lowercased())")
                    .accessibilityAddTraits(isMuted.wrappedValue ? .isSelected : [])
                }
            }
            InspectorSlider(
                "Volume",
                value: Binding(get: { CGFloat(volume.wrappedValue) }, set: { volume.wrappedValue = Double($0) }),
                range: CGFloat(RecordingAudioLevels.volumeRange.lowerBound)...CGFloat(RecordingAudioLevels.volumeRange.upperBound),
                format: .percent(),
                onEditingChanged: onVolumeEditingChanged
            )
            .disabled(isMuted.wrappedValue)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
