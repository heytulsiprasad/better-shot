import SwiftUI

@main
struct BetterShotApp: App {
    @NSApplicationDelegateAdaptor(BetterShotDelegate.self) var delegate
    @Environment(\.openWindow) var openWindow

    init() {
        if ProcessInfo.processInfo.environment["BETTERSHOT_TESTING"] != "1" {
            AfterCaptureActions.keepEarlierBehavior()
            let isNewInstall = OnboardingState.prepareForLaunch()
            AfterCaptureActions.prepareForLaunch(isNewInstall: isNewInstall)
            AppPreferences.storeHistoryLimit()
            ReleaseNotes.prepareForLaunch(current: ReleaseNotesWindowController.currentVersion)
        }
    }

    var body: some Scene {
        let _ = configureEditorPresentation()

        Settings {
            EmptyView()
        }
        .suppressedAtLaunch()
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsWindowController.shared.open() }
                    .keyboardShortcut(",")
            }
        }

        WindowGroup("BetterShot Annotate", id: "ANNOTATION_EDITOR", for: URL.self) { value in
            AnnotationEditorWindow(url: value)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1100, height: 760)

        WindowGroup("BetterShot Recording Editor", id: "VIDEO_EDITOR", for: URL.self) { value in
            RecordingStudioWindow(url: value)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1360, height: 860)
    }

    /// The menu bar popover, preview card, and settings history are
    /// AppKit-hosted and have no scene of their own, so they reach the
    /// editors through these closures.
    private func configureEditorPresentation() {
        PreviewPanelPresenter.shared.onAnnotate = { [openWindow] url in
            openWindow(id: "ANNOTATION_EDITOR", value: ScreenshotHistoryStore.shared.annotationEditorURL(for: url))
        }
        PreviewPanelPresenter.shared.onEditVideo = { [openWindow] url in
            openWindow(id: "VIDEO_EDITOR", value: ScreenshotHistoryStore.shared.editorURL(for: url))
        }
        RecordingProjectOpener.shared.openHandler = { [openWindow] directoryURL in
            openWindow(id: "VIDEO_EDITOR", value: directoryURL)
        }

        ScreenRecordingManager.shared.onFinishRecording = { session, displayID, output in
            let opensEditor = AppPreferences.openEditorAfterRecording
            Task { @MainActor in
                let historyURL = await ScreenshotHistoryStore.shared.importRecordingSession(session)
                RecordingProjectStore.shared.reload()
                if opensEditor {
                    PreviewPanelPresenter.shared.onEditVideo?(historyURL)
                }
                guard output == .gif else {
                    Self.deliverRecording(historyURL, showsCard: !opensEditor, displayID: displayID)
                    return
                }
                RecordingGIFConversion.start(session, on: ActiveDisplayResolver.screen(for: displayID)) { gif in
                    guard let gif else {
                        // The recording is in History. Nobody asked for a video file, so nothing is saved.
                        PreviewOverlay.shared.show(url: historyURL)
                        return
                    }
                    // A second try can succeed while the card of the video is still there.
                    PreviewOverlay.shared.remove(historyURL)
                    Self.deliverRecording(gif, showsCard: true, displayID: displayID)
                }
            }
        }
    }

    private static func deliverRecording(_ mediaURL: URL, showsCard: Bool, displayID: CGDirectDisplayID?) {
        if showsCard { PreviewOverlay.shared.show(url: mediaURL) }
        guard AfterCaptureActions.isEnabled(.save, for: .recording) else { return }
        Task { @MainActor in
            do {
                _ = try await RecordingDeliverable.saveToDefaultLocation(for: mediaURL)
                ToastWindow.shared.show(message: "Recording saved!", on: ActiveDisplayResolver.screen(for: displayID))
            } catch {
                ToastWindow.shared.show(
                    isError: true, title: "Couldn't save recording",
                    message: error.localizedDescription,
                    systemIcon: "exclamationmark.triangle",
                    on: ActiveDisplayResolver.screen(for: displayID)
                )
            }
        }
    }
}

private extension Scene {
    /// Keeps this scene closed at launch, which macOS 15 and later otherwise open; earlier systems never do.
    func suppressedAtLaunch() -> some Scene {
        guard #available(macOS 15, *) else {
            return SceneBuilder.buildOptional(SceneBuilder.buildLimitedAvailability(self))
        }
        return SceneBuilder.buildOptional(SceneBuilder.buildLimitedAvailability(defaultLaunchBehavior(.suppressed)))
    }
}
