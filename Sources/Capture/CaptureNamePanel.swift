import AppKit
import SwiftUI

/// Asks what a capture is called, between the shot and its card. It never holds the next capture back:
/// that one answers for it with the name as it stands.
@MainActor
@Observable
final class CaptureNamePanel {
    static let shared = CaptureNamePanel()

    enum Answer: Equatable { case name(String), discard }

    /// What the text field holds: the name without its ending.
    var name = ""
    private(set) var suggestion = ""
    /// `@2x`, when the file name of this capture gets that, else nothing.
    private var suffix = ""
    private var pathExtension: String { URL(fileURLWithPath: suggestion).pathExtension }
    /// What follows the name in any case, such as `@2x.png`.
    var ending: String { "\(suffix).\(pathExtension)" }
    @ObservationIgnored private var picture: URL?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var continuation: CheckedContinuation<Answer, Never>?

    var isOpen: Bool { continuation != nil }

    /// `fileName` ends in `suffix` and its extension.
    func suggest(_ fileName: String, suffix: String = "") {
        suggestion = fileName
        self.suffix = suffix
        name = String(fileName.dropLast(ending.count))
    }

    func ask(for picture: URL, suggesting fileName: String, suffix: String, on screen: NSScreen? = nil) async -> Answer {
        guard !isOpen else { return .name(fileName) }
        suggest(fileName, suffix: suffix)
        self.picture = picture
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            present(on: screen ?? ActiveDisplayResolver.screenForScreenshotCapture() ?? NSScreen.main)
        }
    }

    /// A name with nothing usable in it, such as one of only dots, gives the suggested one.
    func save() {
        finish(.name(ScreenshotFileNaming.fileName(typed: name, extension: pathExtension, suffix: suffix) ?? suggestion))
    }

    func cancel() { finish(.name(suggestion)) }

    func discard() { finish(.discard) }

    /// Quitting leaves no time for the rest of the capture, so an unnamed one goes straight into History, or
    /// into the save folder when History cannot take it.
    func keepOnQuit() {
        guard isOpen, let picture, HistoryStore.shared.importCapture(from: picture, named: suggestion) == nil else { return }
        _ = try? ScreenshotFileActions.saveToDefaultLocation(from: picture, suggestedFileName: suggestion)
    }

    private func finish(_ answer: Answer) {
        guard let continuation else { return }
        self.continuation = nil
        picture = nil
        panel?.orderOut(nil)
        panel = nil
        continuation.resume(returning: answer)
    }

    private func present(on screen: NSScreen?) {
        let panel = ToastWindow.makePanel(hostingView: NSHostingView(rootView: CaptureNameView(prompt: self)))
        panel.identifier = NSUserInterfaceItemIdentifier("BetterShot.CaptureName")
        panel.title = "Name this screenshot"
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = true
        PreviewWindowCaptureExclusion.shared.register(window: panel)
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.midY + area.height / 8))
        }
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }
}

struct CaptureNameView: View {
    @Bindable var prompt: CaptureNamePanel
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Name this screenshot")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 6) {
                TextField("Name", text: $prompt.name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isNameFocused)
                    .onSubmit { prompt.save() }
                    .accessibilityLabel("Screenshot name")
                Text(prompt.ending)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Discard", role: .destructive, action: prompt.discard)
                    .keyboardShortcut("d")
                    .help("Move the screenshot to the Trash (\u{2318}D)")
                Spacer(minLength: 0)
                Button("Cancel", action: prompt.cancel)
                    .help("Keep the screenshot under the suggested name (Esc)")
                Button("Save", action: prompt.save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .help("Use this name (Return)")
            }
        }
        .padding(16)
        .frame(width: 380)
        .glassSurface(cornerRadius: 14, depth: .raised)
        .onEscapeKey {
            prompt.cancel()
            return true
        }
        .onAppear {
            Task { @MainActor in isNameFocused = true }
        }
    }
}
