//
//  RecordingGIFConversion.swift
//  BetterShot
//
//  Turns a finished recording into the GIF it was made for and shows how far
//  it is. The footage stays, so a canceled or failed GIF loses nothing.
//

import AppKit

@MainActor
final class RecordingGIFConversion {
    private let session: RecordingSession
    private let screen: NSScreen?
    private let completion: (URL?) -> Void
    private let toast = TransferToastPanel()
    private var task: Task<Void, Never>?
    private var hasReported = false
    /// One after another, because their cards share one place on the screen.
    private static var last: Task<Void, Never>?

    private init(session: RecordingSession, screen: NSScreen?, completion: @escaping (URL?) -> Void) {
        self.session = session
        self.screen = screen ?? NSScreen.main ?? NSScreen.screens.first
        self.completion = completion
    }

    /// Hands over the GIF, or nil when it was canceled or failed. After a failure the user can try
    /// again; a GIF that comes from that is handed over too.
    static func start(_ session: RecordingSession, on screen: NSScreen?, completion: @escaping (URL?) -> Void) {
        RecordingGIFConversion(session: session, screen: screen, completion: completion).run()
    }

    private func run() {
        let previous = Self.last
        task = Task {
            await previous?.value
            let dockProgressID = DockExportProgressCoordinator.shared.start()
            show(progress: 0)
            var gif: URL?
            do {
                gif = try await RecordingSessionRenderer.makeGIF(
                    for: session, settings: AppPreferences.recordingGIF
                ) { progress in
                    Task { @MainActor [weak self] in
                        // A last report can arrive after the end.
                        guard let self, self.task != nil else { return }
                        self.show(progress: progress)
                        DockExportProgressCoordinator.shared.update(dockProgressID, progress: progress)
                    }
                }
                toast.hide()
            } catch {
                if Task.isCancelled { toast.hide() } else { show(error) }
            }
            task = nil
            DockExportProgressCoordinator.shared.finish(dockProgressID)
            session.updateProjectMetadata { $0.awaitsGIF = nil }
            if gif != nil || !hasReported { completion(gif) }
            hasReported = true
        }
        Self.last = task
    }

    private func show(progress: Double) {
        show(TransferStatusCard(
            status: .working(stage: TransferStage(label: "Making the GIF", icon: "film.stack"), progress: progress),
            onCancel: { self.task?.cancel() }
        ))
    }

    private func show(_ error: Error) {
        show(TransferStatusCard(
            status: .failed(headline: "Couldn’t make the GIF",
                            message: "The video was kept. \(error.localizedDescription)", canRetry: true),
            onRetry: { self.run() },
            onDismiss: { self.toast.hide() }
        ))
    }

    private func show(_ card: TransferStatusCard) {
        guard let screen else { return }
        toast.show(card, on: screen)
    }
}
