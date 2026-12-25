//
//  RecordingExportOptions.swift
//  BetterShot
//
//  Export settings are asked for at the moment of export rather than parked
//  in a collapsed inspector section nobody opens. Mirrors the share flow in
//  CloudUploadOptions.swift: a button opens a small options popover, and
//  confirming remembers the choice as the default for next time.
//

import SwiftUI

/// Remembers the last-confirmed export settings so a recording that has never
/// been exported starts from what the user picked previously instead of the
/// factory defaults. Projects that already saved their own settings keep them.
enum RecordingExportPreferences {
    private static let settingsKey = "recordingExportDefaultSettings"

    static var lastSettings: VideoCompressionSettings {
        get {
            guard let data = UserDefaults.standard.data(forKey: settingsKey),
                  let decoded = try? JSONDecoder().decode(
                    VideoCompressionSettings.self,
                    from: data
                  ) else {
                return VideoCompressionSettings()
            }
            return decoded
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }
}

/// What the Export button writes. A GIF is no video container: it has options of its own.
enum RecordingExportFormat: String, CaseIterable {
    case mov = "MOV", mp4 = "MP4", gif = "GIF"

    var container: VideoExportContainer? { VideoExportContainer(rawValue: rawValue) }
}

/// The options form shown from the Export button: format, quality, codec,
/// resolution, and whether to keep audio, or the options of a GIF. Confirming
/// hands back the settings and remembers them.
struct RecordingExportOptionsPopover: View {
    let initialSettings: VideoCompressionSettings
    /// The size and length of the finished recording, for the estimate of a GIF.
    let canvasSize: CGSize
    let duration: TimeInterval
    let onConfirm: (VideoCompressionSettings) -> Void
    let onConfirmGIF: (RecordingGIFSettings) -> Void

    @State private var settings: VideoCompressionSettings
    @State private var format: RecordingExportFormat
    @State private var gif = AppPreferences.recordingGIF
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    init(
        initialSettings: VideoCompressionSettings,
        format: RecordingExportFormat? = nil,
        canvasSize: CGSize = .zero,
        duration: TimeInterval = 0,
        onConfirm: @escaping (VideoCompressionSettings) -> Void,
        onConfirmGIF: @escaping (RecordingGIFSettings) -> Void = { _ in }
    ) {
        self.initialSettings = initialSettings
        self.canvasSize = canvasSize
        self.duration = duration
        self.onConfirm = onConfirm
        self.onConfirmGIF = onConfirmGIF
        _settings = State(initialValue: initialSettings)
        _format = State(initialValue: format
            ?? RecordingExportFormat(rawValue: initialSettings.effectiveContainer.rawValue) ?? .mp4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.rowSpacing) {
            Text("Export Options")
                .font(.inspectorSectionHeader)
                .padding(.bottom, 2)

            // First, because it decides which options follow.
            segmented("Format", options: RecordingExportFormat.allCases, selection: $format)
            hint(formatHint)

            if format == .gif {
                RecordingGIFOptions(settings: $gif)
                gifEstimate
            } else {
                videoOptions
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Export", action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .tint(.accentColor)
            }
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(InspectorMetrics.horizontalPadding)
        // Matches the Studio inspector's ideal column width, so the controls
        // keep the exact proportions they had in the sidebar.
        .frame(width: 280)
        // Replaces the popover's vibrancy with the panel surface these
        // controls are drawn for; without it their low-opacity track and
        // selection fills composite over the desktop and disappear.
        .presentationBackground(InspectorControlPalette.panelBackground(for: colorScheme))
    }

    private func confirm() {
        dismiss()
        if let container = format.container {
            var confirmed = settings
            // The project's own nil means the default container, so an untouched
            // choice hands back the same settings.
            if container != settings.effectiveContainer { confirmed.container = container }
            RecordingExportPreferences.lastSettings = confirmed
            onConfirm(confirmed)
        } else {
            AppPreferences.recordingGIF = gif
            onConfirmGIF(gif)
        }
    }

    @ViewBuilder
    private var videoOptions: some View {
        segmented("Render Speed", options: VideoCompressionSpeed.allCases, selection: $settings.speed)
        Text("Fast uses lighter motion blur. Slow uses more blur samples during zooms.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        segmented("Frame Rate", options: VideoExportFrameRate.allCases, selection: Binding(
            get: { settings.effectiveFrameRate },
            set: { settings.frameRate = $0 }
        ))
        Text("30 fps renders fewer frames. 60 fps keeps cursor movement and zooms smoother.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        segmented("Quality", options: VideoCompressionQuality.allCases, selection: $settings.quality)
        segmented("Codec", options: VideoCompressionCodec.allCases, selection: $settings.codec)
        InspectorMenuRow("Resolution", options: VideoCompressionResolution.allCases,
                         selection: $settings.resolution) { $0.rawValue }

        HStack(spacing: 8) {
            Text("Include audio")
                .font(.inspectorLabel)
                .foregroundStyle(.primary.opacity(0.82))

            Spacer(minLength: 8)

            Toggle("Include audio", isOn: Binding(
                get: { !settings.removeAudio },
                set: { settings.removeAudio = !$0 }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var gifEstimate: some View {
        if canvasSize.width > 0, duration > 0 {
            let size = gif.canvasSize(for: canvasSize)
            let bytes = Int64(gif.estimatedBytes(for: canvasSize, duration: duration))
            // A line must not end between the number and its unit.
            let weight = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file).replacingOccurrences(of: " ", with: "\u{A0}")
            let length = duration.formatted(.number.precision(.fractionLength(0...1)))
            hint("\(Int(size.width)) × \(Int(size.height)) pixels, \(length) seconds. About \(weight), depending on how much moves.")
            if duration > RecordingGIFSettings.longDuration {
                Label("A GIF longer than \(Int(RecordingGIFSettings.longDuration)) seconds gets very large. A video stays small.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.inspectorLabel)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var formatHint: String {
        switch format {
        case .mov:
            "QuickTime format. Edited recordings still need rendering."
        case .mp4:
            "Plays on more platforms, including Windows, browsers, and Slack."
        case .gif:
            "Plays by itself almost everywhere. It has no sound and fewer colors."
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.inspectorLabel)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Segmented row matching the inspector's group-label-above-control
    /// rhythm, so the popover reads as the same control system as the panel.
    private func segmented<Option: Hashable & RawRepresentable>(
        _ title: String,
        options: [Option],
        selection: Binding<Option>
    ) -> some View where Option.RawValue == String {
        VStack(alignment: .leading, spacing: InspectorMetrics.groupLabelSpacing) {
            InspectorGroupLabel(title)
            InspectorSegmented(
                options: options,
                isSelected: { $0 == selection.wrappedValue },
                onTap: { selection.wrappedValue = $0 },
                label: { Text($0.rawValue).font(.inspectorLabel) }
            )
        }
    }
}

/// Frame rate, width and repetition of a GIF.
struct RecordingGIFOptions: View {
    @Binding var settings: RecordingGIFSettings

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.groupLabelSpacing) {
            InspectorGroupLabel("Frames per Second")
            InspectorSegmented(
                options: RecordingGIFSettings.frameRates,
                isSelected: { $0 == settings.frameRate },
                onTap: { settings.frameRate = $0 },
                label: { Text($0, format: .number).font(.inspectorLabel) }
            )
        }
        InspectorMenuRow("Width", options: RecordingGIFSettings.widths, selection: $settings.width,
                         label: RecordingGIFSettings.widthTitle)
        Toggle("Repeat forever", isOn: $settings.loops)
            .toggleStyle(.checkbox)
            .font(.inspectorLabel)
    }
}

/// A choice with more options than fit side by side.
private struct InspectorMenuRow<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    init(_ title: String, options: [Option], selection: Binding<Option>, label: @escaping (Option) -> String) {
        self.title = title
        self.options = options
        self._selection = selection
        self.label = label
    }

    var body: some View {
        HStack(spacing: 8) {
            InspectorGroupLabel(title)
            Spacer(minLength: 8)
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
    }
}

/// Wraps any trigger content in a button that opens the export options
/// popover before firing `onExport`. Drop-in replacement for a plain
/// `Button(action: model.export) { ... }` at an export call site.
struct RecordingExportButton<Label: View>: View {
    let currentSettings: VideoCompressionSettings
    let canvasSize: CGSize
    let duration: TimeInterval
    let onExport: (VideoCompressionSettings) -> Void
    let onExportGIF: (RecordingGIFSettings) -> Void
    var shortcutAction: ShortcutService.Action? = nil
    @ViewBuilder let label: () -> Label

    @State private var showingOptions = false

    var body: some View {
        Button {
            showingOptions = true
        } label: {
            label()
        }
        .background {
            if let shortcutAction {
                EditorShortcutHandler(scope: shortcutAction.scope) { action in
                    guard action == shortcutAction else { return false }
                    showingOptions = true
                    return true
                }
            }
        }
        .popover(isPresented: $showingOptions, arrowEdge: .bottom) {
            RecordingExportOptionsPopover(
                initialSettings: currentSettings,
                canvasSize: canvasSize,
                duration: duration,
                onConfirm: onExport,
                onConfirmGIF: onExportGIF
            )
        }
    }
}
