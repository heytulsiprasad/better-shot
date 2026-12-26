//
//  ScreenRecordingManager.swift
//  BetterShot
//
//  Created by Codex on 01/05/26.
//
//  Recording engine invariants:
//  - A recording that has started is never silently discarded. Stream errors
//    (display reconfig, sleep, window closed, GPU reset) finalize and KEEP
//    the footage captured so far.
//  - The writer produces fragmented QuickTime movies, so even a hard crash
//    leaves a playable file up to the last fragment.
//  - Writer failures (disk full, encoder death) are detected on the write
//    path and surface immediately instead of impersonating a live recording.
//

import AppKit
import AVFoundation
@preconcurrency import CoreMedia
import Observation
import ScreenCaptureKit

enum ScreenRecordingState: Equatable {
    case idle
    case starting
    case recording
    case paused
    case finishing
}

enum ScreenRecordingSourceMode: String, CaseIterable, Identifiable {
    case fullscreen
    case window
    case area

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fullscreen:
            "Full Screen"
        case .window:
            "Window"
        case .area:
            "Area"
        }
    }

    var systemImage: String {
        switch self {
        case .fullscreen:
            "display"
        case .window:
            "macwindow"
        case .area:
            "rectangle.dashed"
        }
    }
}

struct ScreenRecordingSource {
    enum Kind {
        case fullscreen(SCDisplay)
        case window(SCWindow)
        case area(display: SCDisplay, rect: CGRect)
    }

    let kind: Kind

    var displayID: CGDirectDisplayID? {
        switch kind {
        case .fullscreen(let display):
            display.displayID
        case .window:
            nil
        case .area(let display, _):
            display.displayID
        }
    }

    /// What the file name can say about it: the recorded window, or else the one in front.
    var subject: ScreenshotFileNaming.Subject {
        guard case .window(let window) = kind else { return CaptureOrchestrator.subjectInFront() }
        return .init(app: window.owningApplication?.applicationName ?? "", window: window.title ?? "")
    }
}

private enum ScreenRecordingFinishAction: Equatable {
    case preview
    case discard
    case restart
    case terminate
}

/// What gets captured besides screen pixels, resolved from preferences at start.
nonisolated struct ScreenRecordingCaptureOptions: Sendable {
    var capturesSystemAudio = false
    var microphoneDeviceID: String?
    var cameraDeviceID: String?

    /// ScreenCaptureKit records microphones from macOS 15; there is no other narration capture path.
    static var supportsMicrophone: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    @MainActor
    static func fromPreferences() -> ScreenRecordingCaptureOptions {
        var options = ScreenRecordingCaptureOptions()
        options.capturesSystemAudio = BetterShotPreferences.recordingSystemAudio
        let micID = BetterShotPreferences.recordingMicrophoneDeviceID
        options.microphoneDeviceID = micID.isEmpty ? nil : micID
        let cameraID = BetterShotPreferences.recordingCameraDeviceID
        options.cameraDeviceID = cameraID.isEmpty ? nil : cameraID
        return options
    }
}

@MainActor
@Observable
final class ScreenRecordingManager {
    static let shared = ScreenRecordingManager()

    var state: ScreenRecordingState = .idle
    var elapsedTime: TimeInterval = 0
    var errorMessage: String?
    var onFinishRecording: ((RecordingSession, CGDirectDisplayID?, RecordingOutput) -> Void)?

    private let capture = ScreenRecordingCapture()
    private let writer = ScreenRecordingWriter()
    private let pointerActivityRecorder = PointerActivityRecorder()
    private let keystrokeRecorder = RecordingKeystrokeRecorder()
    private var displayID: CGDirectDisplayID?
    private var session: RecordingSession?
    private var manifest = CaptureManifest()
    private var startedAt: Date?
    private var pausedAt: Date?
    private var accumulatedPauseDuration: TimeInterval = 0
    private var timer: Timer?
    private var finishAction: ScreenRecordingFinishAction = .preview
    private var isStopping = false
    private var currentSource: ScreenRecordingSource?
    /// The windows of the clean desktop that the stream records.
    private var coverIDs: Set<CGWindowID> = []
    private var output = RecordingOutput.video
    private var activityToken: NSObjectProtocol?
    private var terminationCompletion: ((RecordingSession?) -> Void)?

    var isActive: Bool {
        state != .idle
    }

    var formattedElapsedTime: String {
        let totalSeconds = max(0, Int(elapsedTime.rounded(.down)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private init() {}

    func startRecording(source: ScreenRecordingSource, output: RecordingOutput = AppPreferences.recordingOutput) {
        guard state == .idle else { return }
        guard Self.ensureScreenCapturePermission() else { return }

        let targetDisplayID = source.displayID ?? ActiveDisplayResolver.activeDisplayID(preferPointer: true) ?? CGMainDisplayID()
        state = .starting
        errorMessage = nil
        displayID = targetDisplayID
        currentSource = source
        self.output = output
        finishAction = .preview
        isStopping = false

        PreviewWindowPlacement.shared.setTargetDisplayID(targetDisplayID)
        RecordingControlPresenter.shared.show(displayID: targetDisplayID)
        if case .area(let display, let rect) = source.kind {
            RecordingAreaHighlightPresenter.shared.show(display: display, rect: rect)
        }

        Task {
            do {
                let requestedOptions = ScreenRecordingCaptureOptions.fromPreferences()
                let (options, inputWarnings) = await Self.resolveCaptureOptions(requestedOptions)
                guard state == .starting, !isStopping else { return }

                if !inputWarnings.isEmpty {
                    Self.presentInputWarnings(inputWarnings)
                }

                // The teleprompter session starts before the capture wires
                // its callbacks so the microphone tee below can capture the
                // engine once, without a main-actor hop per audio buffer.
                TeleprompterController.shared.beginRecordingSession(
                    displayID: targetDisplayID,
                    microphoneActive: options.microphoneDeviceID != nil
                )

                let session = try RecordingSessionStore.createSession()
                // Own the session as soon as it exists. Any failure after this
                // point must be able to remove or recover the directory.
                self.session = session
                // The recording is named now, once; every Save and Export reuses it.
                _ = RecordingDeliverable.fileName(for: session, extension: VideoExportContainer.default.fileExtension, subject: source.subject)
                // The cover has to be among the windows that the filter is built from.
                if AppPreferences.hideDesktopIconsWhileRecording, source.displayID != nil, isStarting(session: session) {
                    await DesktopCover.shared.show(for: .recording)
                }
                let content = try await ScreenRecordingCapture.availableContent(
                    includesOffscreen: AppPreferences.hideNotificationsWhileRecording)
                guard isStarting(session: session) else { return }
                coverIDs = DesktopCover.shared.windowIDs
                let target = try Self.captureTarget(for: source, content: content, options: options)

                try writer.setupWriter(
                    outputURL: session.screenURL,
                    videoWidth: target.width,
                    videoHeight: target.height,
                    includesSystemAudio: options.capturesSystemAudio,
                    includesMicrophone: options.microphoneDeviceID != nil
                )

                capture.onVideoFrame = { [writer, pointerActivityRecorder] sampleBuffer in
                    pointerActivityRecorder.recordFrameGeometry(sampleBuffer)
                    writer.writeVideoSample(sampleBuffer)
                }
                let teleprompterEngine = TeleprompterController.shared.activeEngine
                let microphoneLevel = MicrophoneLevelReader()
                capture.onAudioSample = { [writer] sampleBuffer, kind in
                    if kind == .microphone {
                        teleprompterEngine?.ingest(sampleBuffer)
                        microphoneLevel.read(sampleBuffer)
                    }
                    writer.writeAudioSample(sampleBuffer, kind: kind)
                }
                capture.onError = { [weak self] error in
                    Task { @MainActor in
                        self?.handleCaptureError(error)
                    }
                }
                writer.onFailure = { [weak self] error in
                    Task { @MainActor in
                        self?.handleWriterFailure(error)
                    }
                }

                var cameraStarted = false
                if let cameraID = options.cameraDeviceID {
                    cameraStarted = await CameraRecordingManager.shared.start(
                        outputURL: session.cameraURL,
                        deviceID: cameraID,
                        displayID: targetDisplayID
                    )
                    guard isStarting(session: session) else { return }
                    if !cameraStarted {
                        Self.presentInputWarnings([
                            "The selected camera could not start. The screen and selected audio will still be recorded."
                        ])
                    }
                }

                // Input logging starts before the stream so the first frame's
                // ScreenCaptureKit geometry and the first pointer event share
                // one host-clock timeline. Pre-frame events are discarded when
                // the writer's first presentation timestamp becomes known.
                pointerActivityRecorder.start(
                    mapping: target.inputMapping,
                    tracksDynamicGeometry: target.tracksDynamicGeometry
                )
                if AppPreferences.recordingCaptureKeystrokes {
                    keystrokeRecorder.start()
                }

                // Camera setup and every permission prompt complete before the
                // screen stream begins, so setup UI is never baked into video.
                try await capture.startCapture(filter: target.filter, configuration: target.configuration)
                guard isStarting(session: session) else { return }

                manifest = CaptureManifest()
                manifest.pixelWidth = target.width
                manifest.pixelHeight = target.height
                manifest.pixelScale = target.pointPixelScale
                manifest.sourceDisplayID = target.displayID
                manifest.pointerSynthesized = true
                manifest.pressEffectsBaked = false
                // Press feedback is a Studio-side choice now; the manifest
                // keeps the field so older builds still render the effects.
                manifest.pressEffectsEnabled = true
                manifest.includesSystemAudio = options.capturesSystemAudio
                manifest.includesMicrophone = options.microphoneDeviceID != nil
                if !cameraStarted {
                    manifest.cameraLeadIn = nil
                }

                startedAt = Date()
                pausedAt = nil
                accumulatedPauseDuration = 0
                elapsedTime = 0
                state = .recording
                beginActivity()
                startTimer()
                if let microphoneID = options.microphoneDeviceID {
                    MicrophoneMeter.shared.follow(microphoneLevel, of: microphoneID)
                }
                DesktopCover.shared.onChange = { [weak self] in await self?.recordNewCovers() }
                await recordNewCovers()
            } catch {
                await finishFailedStart(error: error)
            }
        }
    }

    /// Another display, or "Hide Desktop Icons" during the recording, brings covers that the stream does not know.
    /// It would leave them out with the other BetterShot windows and show the icons behind them.
    private func recordNewCovers() async {
        guard state == .recording || state == .paused, coverIDs != DesktopCover.shared.windowIDs,
              let displayID = currentSource?.displayID else { return }
        coverIDs = DesktopCover.shared.windowIDs
        do {
            let content = try await ScreenRecordingCapture.availableContent(
                includesOffscreen: AppPreferences.hideNotificationsWhileRecording)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return }
            try await capture.updateFilter(ScreenRecordingCapture.displayFilter(
                display: display, content: content, exclusions: Self.exclusions()))
        } catch {
            NSLog("[BetterShot] The recording cannot show the clean desktop: \(error)")
        }
    }

    func stopRecording() {
        guard state == .recording || state == .paused else { return }
        finishAction = .preview
        stopCaptureAndFinish()
    }

    func pauseRecording() {
        guard state == .recording else { return }

        writer.pause()
        pointerActivityRecorder.pause()
        keystrokeRecorder.pause()
        CameraRecordingManager.shared.pause()
        TeleprompterController.shared.setPaused(true)
        pausedAt = Date()
        state = .paused
        updateElapsedTime()
    }

    func resumeRecording() {
        guard state == .paused else { return }

        if let pausedAt {
            accumulatedPauseDuration += Date().timeIntervalSince(pausedAt)
        }

        self.pausedAt = nil
        writer.resume()
        pointerActivityRecorder.resume()
        keystrokeRecorder.resume()
        CameraRecordingManager.shared.resume()
        TeleprompterController.shared.setPaused(false)
        state = .recording
        updateElapsedTime()
    }

    func restartRecording() {
        guard state == .recording || state == .paused else { return }
        finishAction = .restart
        stopCaptureAndFinish()
    }

    func deleteRecording() {
        guard state != .idle else {
            RecordingControlPresenter.shared.hide()
            RecordingAreaHighlightPresenter.shared.hide()
            return
        }

        finishAction = .discard
        stopCaptureAndFinish()
    }

    /// Finishes the active writer before AppKit allows the process to exit.
    /// The completion receives the preserved session so the app delegate can
    /// import it into history before replying to the termination request.
    func finishForTermination(completion: @escaping (RecordingSession?) -> Void) {
        guard state != .idle else {
            completion(nil)
            return
        }

        terminationCompletion = completion
        finishAction = .terminate
        stopCaptureAndFinish()
    }

    private func stopCaptureAndFinish() {
        guard !isStopping else { return }

        let end = ScreenRecordingWriter.now
        isStopping = true
        state = .finishing
        timer?.invalidate()
        pointerActivityRecorder.stop()
        keystrokeRecorder.stop()

        Task {
            do {
                try await capture.stopCapture()
            } catch {
                print("Screen recording capture stop failed: \(error)")
            }

            let cameraResult = await CameraRecordingManager.shared.stop()
            let result = await writer.finishWriting(at: end)
            finalizeSession(result: result, cameraResult: cameraResult)
        }
    }

    private func finalizeSession(result: ScreenRecordingWriterResult, cameraResult: CameraRecordingResult?) {
        let action = finishAction
        let output = output
        let restartSource = currentSource
        let restartDisplayID = displayID
        let session = session
        let terminationCompletion = terminationCompletion
        var metadataWarnings: [String] = []

        if let session, result.fileIsUsable {
            manifest.duration = result.duration
            if let cameraResult, let sessionStart = result.sessionStartUptime {
                manifest.cameraLeadIn = cameraResult.firstFrameUptime - sessionStart
                manifest.cameraWidth = cameraResult.pixelWidth
                manifest.cameraHeight = cameraResult.pixelHeight
            }
            if let sessionStart = result.sessionStartUptime {
                var capture = pointerActivityRecorder.finish(sessionStartUptime: sessionStart, duration: result.duration)
                if AppPreferences.recordingCaptureKeystrokes {
                    capture.keystrokes = keystrokeRecorder.finish(
                        sessionStartUptime: sessionStart,
                        duration: result.duration
                    )
                }
                do {
                    try session.writePointerCapture(capture)
                } catch {
                    NSLog("[BetterShot] Failed to save recording input timeline: \(error)")
                    metadataWarnings.append(
                        "The screen footage was saved, but its cursor and click data could not be saved."
                    )
                }
            } else {
                metadataWarnings.append(
                    "The screen footage was saved, but its cursor timeline could not be aligned to the video."
                )
            }
            do {
                try session.writeCaptureManifest(manifest)
            } catch {
                NSLog("[BetterShot] Failed to save recording manifest: \(error)")
                metadataWarnings.append(
                    "The screen footage was saved, but some Studio metadata could not be saved."
                )
            }
        }

        cleanupAfterRecording()

        guard let session, result.fileIsUsable else {
            if let session {
                RecordingSessionStore.deleteSession(session)
            }
            errorMessage = result.error.map { "Recording failed: \($0.localizedDescription)" }
                ?? "Failed to finish recording."
            RecordingControlPresenter.shared.hide()
            RecordingAreaHighlightPresenter.shared.hide()
            if action == .terminate {
                terminationCompletion?(nil)
            } else if let errorMessage {
                Self.presentRecordingResultAlert(message: errorMessage, footageWasSaved: false)
            }
            return
        }

        if !metadataWarnings.isEmpty {
            let warning = metadataWarnings.joined(separator: "\n\n")
            errorMessage = [errorMessage, warning]
                .compactMap { $0 }
                .joined(separator: "\n\n")
        }

        if let error = result.error {
            // The writer hit trouble mid-flight but the fragmented file is
            // playable up to that point - deliver it instead of losing it.
            let warning = "Recording ended early (\(error.localizedDescription)). Everything captured so far was saved."
            errorMessage = [errorMessage, warning]
                .compactMap { $0 }
                .joined(separator: "\n\n")
        }

        if output == .gif, action == .preview || action == .terminate {
            session.updateProjectMetadata { $0.awaitsGIF = true }
        }

        switch action {
        case .preview:
            RecordingControlPresenter.shared.hide()
            RecordingAreaHighlightPresenter.shared.hide()
            if let errorMessage {
                Self.presentRecordingResultAlert(message: errorMessage, footageWasSaved: true)
            }
            onFinishRecording?(session, restartDisplayID, output)
        case .discard:
            RecordingSessionStore.deleteSession(session)
            RecordingControlPresenter.shared.hide()
            RecordingAreaHighlightPresenter.shared.hide()
        case .restart:
            RecordingSessionStore.deleteSession(session)
            if let restartSource {
                startRecording(source: restartSource, output: output)
            }
        case .terminate:
            RecordingControlPresenter.shared.hide()
            RecordingAreaHighlightPresenter.shared.hide()
            terminationCompletion?(session)
        }
    }

    /// The stream died underneath us (display reconfiguration, sleep, the
    /// captured window closing, permission revocation...). Whatever the
    /// cause, the footage already on disk is the user's work: finalize and
    /// keep it. Discarding here is how recordings used to vanish.
    private func handleCaptureError(_ error: Error) {
        guard state == .recording || state == .paused || state == .starting else { return }

        if state == .starting {
            errorMessage = "Screen recording failed to start: \(error.localizedDescription)"
            finishAction = .discard
        } else {
            errorMessage = "Recording stopped (\(error.localizedDescription)). Everything captured so far was saved."
            finishAction = .preview
        }
        stopCaptureAndFinish()
    }

    private func handleWriterFailure(_ error: Error) {
        guard state == .recording || state == .paused else { return }

        errorMessage = "Recording stopped (\(error.localizedDescription)). Everything captured so far was saved."
        finishAction = .preview
        terminationCompletion = nil
        stopCaptureAndFinish()
    }

    private func finishFailedStart(error: Error) async {
        guard !isStopping else { return }
        isStopping = true
        try? await capture.stopCapture()
        await writer.cancel()
        await CameraRecordingManager.shared.cancel()
        pointerActivityRecorder.stop()
        if let session {
            RecordingSessionStore.deleteSession(session)
        }
        cleanupAfterRecording()
        errorMessage = "Failed to start screen recording: \(error.localizedDescription)"
        RecordingControlPresenter.shared.hide()
        RecordingAreaHighlightPresenter.shared.hide()
        Self.presentStartFailureAlert(error: error)
    }

    private func isStarting(session: RecordingSession) -> Bool {
        state == .starting && !isStopping && self.session == session
    }

    /// Resolves stale devices and TCC before creating writers or starting any
    /// stream. Optional inputs downgrade visibly instead of poisoning the
    /// irreplaceable screen recording when access is denied.
    private static func resolveCaptureOptions(
        _ requested: ScreenRecordingCaptureOptions
    ) async -> (ScreenRecordingCaptureOptions, [String]) {
        var resolved = requested
        var warnings: [String] = []

        if let microphoneID = requested.microphoneDeviceID {
            if !ScreenRecordingCaptureOptions.supportsMicrophone {
                resolved.microphoneDeviceID = nil
                BetterShotPreferences.recordingMicrophoneDeviceID = ""
                warnings.append("Microphone recording requires macOS 15 or later, so this recording will not include narration.")
            } else if RecordingDeviceCatalog.microphone(withID: microphoneID) == nil {
                resolved.microphoneDeviceID = nil
                BetterShotPreferences.recordingMicrophoneDeviceID = ""
                warnings.append("The selected microphone is no longer available, so it was turned off.")
            } else if !(await RecordingInputAuthorization.requestAccess(for: .microphone)) {
                resolved.microphoneDeviceID = nil
                BetterShotPreferences.recordingMicrophoneDeviceID = ""
                warnings.append("Microphone access is not allowed, so this recording will not include narration.")
            }
        }

        if let cameraID = requested.cameraDeviceID {
            if RecordingDeviceCatalog.camera(withID: cameraID) == nil {
                resolved.cameraDeviceID = nil
                BetterShotPreferences.recordingCameraDeviceID = ""
                warnings.append("The selected camera is no longer available, so it was turned off.")
            } else if !(await RecordingInputAuthorization.requestAccess(for: .camera)) {
                resolved.cameraDeviceID = nil
                BetterShotPreferences.recordingCameraDeviceID = ""
                warnings.append("Camera access is not allowed, so this recording will not include a camera bubble.")
            }
        }

        return (resolved, warnings)
    }

    private static func presentInputWarnings(_ warnings: [String]) {
        guard !warnings.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some recording inputs are unavailable"
        alert.informativeText = warnings.joined(separator: "\n\n")
        alert.addButton(withTitle: "Continue")
        alert.runModal()
    }

    private static func presentRecordingResultAlert(message: String, footageWasSaved: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = footageWasSaved ? .informational : .critical
        alert.messageText = footageWasSaved
            ? "The recording ended early, but your footage was saved"
            : "The recording could not be saved"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Screen-recording TCC must be granted before SCStream will start; a
    /// missing grant otherwise fails with a silent -3801. Trigger the system
    /// prompt on first use and route the user to System Settings after that
    /// (macOS only shows the prompt once per app).
    private static func ensureScreenCapturePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        if CGRequestScreenCaptureAccess() {
            return true
        }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Screen Recording permission needed"
        alert.informativeText = """
        BetterShot can't record until it's allowed under Privacy & Security > \
        Screen & System Audio Recording. After turning it on, quit and reopen \
        BetterShot - macOS applies the permission on relaunch.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        return false
    }

    /// A recording that never started produced no file, so silence here reads
    /// as "the button does nothing" - say what went wrong instead.
    private static func presentStartFailureAlert(error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't start the recording"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Keeps App Nap, automatic termination, and idle sleep from stalling or
    /// killing a long recording running from an accessory (menu bar) app. The
    /// display stays awake too: a talk without a touch on the mouse would
    /// otherwise end in a black picture.
    private func beginActivity() {
        endActivity()
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
            reason: "Screen recording in progress"
        )
    }

    private func endActivity() {
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
        }
        activityToken = nil
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            Task { @MainActor in
                ScreenRecordingManager.shared.updateElapsedTime()
            }
        }
    }

    private func updateElapsedTime() {
        guard let startedAt else {
            elapsedTime = 0
            return
        }

        let pauseDuration: TimeInterval
        if state == .paused, let pausedAt {
            pauseDuration = accumulatedPauseDuration + Date().timeIntervalSince(pausedAt)
        } else {
            pauseDuration = accumulatedPauseDuration
        }

        elapsedTime = max(0, Date().timeIntervalSince(startedAt) - pauseDuration)
    }

    private func cleanupAfterRecording() {
        timer?.invalidate()
        timer = nil
        capture.onVideoFrame = nil
        capture.onAudioSample = nil
        capture.onError = nil
        writer.onFailure = nil
        pointerActivityRecorder.stop()
        keystrokeRecorder.stop()
        TeleprompterController.shared.endRecordingSession()
        MicrophoneMeter.shared.stop()
        DesktopCover.shared.onChange = nil
        DesktopCover.shared.hide(for: .recording)
        endActivity()
        session = nil
        displayID = nil
        currentSource = nil
        startedAt = nil
        pausedAt = nil
        accumulatedPauseDuration = 0
        finishAction = .preview
        isStopping = false
        state = .idle
    }

    private static func captureTarget(
        for source: ScreenRecordingSource,
        content: SCShareableContent,
        options: ScreenRecordingCaptureOptions
    ) throws -> ScreenRecordingCaptureTarget {
        let filter: SCContentFilter
        let sourceSize: CGSize
        var sourceRect: CGRect?
        let captureRect: CGRect
        let displayID: CGDirectDisplayID?
        let tracksDynamicGeometry: Bool
        let exclusions = exclusions()

        switch source.kind {
        case .fullscreen(let display):
            let freshDisplay = content.displays.first(where: { $0.displayID == display.displayID }) ?? display
            filter = ScreenRecordingCapture.displayFilter(
                display: freshDisplay, content: content, exclusions: exclusions)
            sourceSize = CGSize(width: freshDisplay.width, height: freshDisplay.height)
            // Input mapping rects are always Quartz top-left, the space
            // SCDisplay.frame, SCWindow.frame, and CGEvent locations already
            // share. Only the area selection, which arrives from AppKit, is
            // converted - and exactly once, here rather than at normalization.
            let bounds = CGDisplayBounds(freshDisplay.displayID)
            captureRect = bounds.isEmpty ? freshDisplay.frame : bounds
            displayID = freshDisplay.displayID
            tracksDynamicGeometry = false
        case .window(let window):
            let freshWindow = content.windows.first(where: { $0.windowID == window.windowID }) ?? window
            filter = SCContentFilter(desktopIndependentWindow: freshWindow)
            sourceSize = freshWindow.frame.size
            // Already Quartz top-left. Per-frame `screenRect` supersedes this
            // as soon as the first frame lands; it only covers events that
            // beat the stream's first frame.
            captureRect = freshWindow.frame
            displayID = nil
            tracksDynamicGeometry = true
        case .area(let display, let rect):
            let freshDisplay = content.displays.first(where: { $0.displayID == display.displayID }) ?? display
            filter = ScreenRecordingCapture.displayFilter(
                display: freshDisplay, content: content, exclusions: exclusions)
            let mappedSourceRect = Self.sourceRect(
                forAppKitSelectionRect: rect,
                screenFrame: ActiveDisplayResolver.screen(for: freshDisplay.displayID)?.frame,
                contentRect: filter.contentRect
            )
            sourceRect = mappedSourceRect
            sourceSize = mappedSourceRect.size
            captureRect = Self.quartzRect(fromAppKitRect: rect)
            displayID = freshDisplay.displayID
            tracksDynamicGeometry = false
        }

        let scaleFactor = max(1, CGFloat(filter.pointPixelScale))
        let width = max(2, Int((sourceSize.width * scaleFactor).rounded(.toNearestOrAwayFromZero)))
        let height = max(2, Int((sourceSize.height * scaleFactor).rounded(.toNearestOrAwayFromZero)))
        let configuration = ScreenRecordingCapture.buildConfiguration(
            width: width,
            height: height,
            sourceRect: sourceRect,
            options: options
        )
        let inputMapping = RecordingInputMapping(
            captureRect: captureRect,
            pixelWidth: width,
            pixelHeight: height
        )
        return ScreenRecordingCaptureTarget(
            filter: filter,
            configuration: configuration,
            width: width,
            height: height,
            displayID: displayID,
            pointPixelScale: Double(scaleFactor),
            tracksDynamicGeometry: tracksDynamicGeometry,
            inputMapping: inputMapping
        )
    }

    private static func exclusions() -> RecordingExclusions {
        RecordingExclusions(
            ownAppID: PreviewWindowCaptureExclusion.includesAppWindowsInCaptures ? nil : Bundle.main.bundleIdentifier,
            hidesNotifications: AppPreferences.hideNotificationsWhileRecording,
            coverIDs: DesktopCover.shared.windowIDs,
            hiddenIDs: RecordingAreaHighlightPresenter.shared.windowIDs
        )
    }

    /// AppKit's global space has its origin at the main display's bottom-left
    /// with Y growing upward; Quartz's has it at the top-left growing downward.
    /// Flipping about the main display's height converts between them, and
    /// stays correct for displays placed above or beside the main one.
    private static func quartzRect(fromAppKitRect rect: CGRect) -> CGRect {
        let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        return CGRect(
            x: rect.minX,
            y: mainDisplayHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private static func sourceRect(
        forAppKitSelectionRect selectionRect: CGRect,
        screenFrame: CGRect?,
        contentRect: CGRect
    ) -> CGRect {
        guard let screenFrame,
              screenFrame.width > 0,
              screenFrame.height > 0,
              contentRect.width > 0,
              contentRect.height > 0 else {
            return clamped(selectionRect, to: contentRect)
        }

        let minLocalX = min(max(selectionRect.minX - screenFrame.minX, 0), screenFrame.width)
        let maxLocalX = min(max(selectionRect.maxX - screenFrame.minX, 0), screenFrame.width)
        let minLocalY = min(max(selectionRect.minY - screenFrame.minY, 0), screenFrame.height)
        let maxLocalY = min(max(selectionRect.maxY - screenFrame.minY, 0), screenFrame.height)

        let scaleX = contentRect.width / screenFrame.width
        let scaleY = contentRect.height / screenFrame.height
        let sourceX = contentRect.minX + minLocalX * scaleX
        let sourceY = contentRect.minY + (screenFrame.height - maxLocalY) * scaleY
        let sourceWidth = max(1, (maxLocalX - minLocalX) * scaleX)
        let sourceHeight = max(1, (maxLocalY - minLocalY) * scaleY)

        return clamped(
            CGRect(x: sourceX, y: sourceY, width: sourceWidth, height: sourceHeight),
            to: contentRect
        )
    }

    private static func clamped(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else {
            return .zero
        }

        let width = min(max(rect.width, 1), bounds.width)
        let height = min(max(rect.height, 1), bounds.height)
        let minX = min(max(rect.minX, bounds.minX), bounds.maxX - width)
        let minY = min(max(rect.minY, bounds.minY), bounds.maxY - height)
        let maxX = minX + width
        let maxY = minY + height

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

private struct ScreenRecordingCaptureTarget {
    let filter: SCContentFilter
    let configuration: SCStreamConfiguration
    let width: Int
    let height: Int
    let displayID: CGDirectDisplayID?
    let pointPixelScale: Double
    let tracksDynamicGeometry: Bool
    let inputMapping: RecordingInputMapping
}

nonisolated enum ScreenRecordingAudioKind: Sendable {
    case system
    case microphone
}

nonisolated final class ScreenRecordingCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private var streamHasAudio = false
    private var streamHasMicrophone = false
    private let videoQueue = DispatchQueue(label: "com.bettershot.screen-recording.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.bettershot.screen-recording.audio", qos: .userInteractive)

    var onVideoFrame: ((CMSampleBuffer) -> Void)?
    var onAudioSample: ((CMSampleBuffer, ScreenRecordingAudioKind) -> Void)?
    var onError: ((Error) -> Void)?

    /// An app with nothing on the screen, such as Notification Center before its first banner, is
    /// listed only with `includesOffscreen`.
    static func availableContent(includesOffscreen: Bool = false) async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: !includesOffscreen)
    }

    func startCapture(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        streamHasAudio = configuration.capturesAudio
        streamHasMicrophone = false
        if streamHasAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        if #available(macOS 15.0, *), configuration.captureMicrophone {
            streamHasMicrophone = true
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream
    }

    func updateFilter(_ filter: SCContentFilter) async throws {
        try await stream?.updateContentFilter(filter)
    }

    func stopCapture() async throws {
        guard let stream else { return }
        self.stream = nil
        defer {
            try? stream.removeStreamOutput(self, type: .screen)
            if streamHasAudio {
                try? stream.removeStreamOutput(self, type: .audio)
            }
            if #available(macOS 15.0, *), streamHasMicrophone {
                try? stream.removeStreamOutput(self, type: .microphone)
            }
        }
        try await stream.stopCapture()
    }

    static func displayFilter(
        display: SCDisplay,
        content: SCShareableContent,
        exclusions: RecordingExclusions
    ) -> SCContentFilter {
        let excludedApps = content.applications.filter { exclusions.excludes(appID: $0.bundleIdentifier) }
        let excludedAppIDs = Set(excludedApps.map(\.bundleIdentifier))
        return SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: content.windows.filter {
                exclusions.isException(
                    windowID: $0.windowID, appID: $0.owningApplication?.bundleIdentifier,
                    layer: $0.windowLayer, excludedAppIDs: excludedAppIDs)
            }
        )
    }

    static func buildConfiguration(
        width: Int,
        height: Int,
        sourceRect: CGRect?,
        options: ScreenRecordingCaptureOptions
    ) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        if let sourceRect {
            configuration.sourceRect = sourceRect
        }
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.queueDepth = 4   // the writer keeps the last picture
        // The OS cursor stays out of the pixels; its position is logged to
        // input.json and Studio/exports draw a synthetic, smoothed pointer
        // instead (see RecordingPointerTimeline).
        configuration.showsCursor = false
        configuration.capturesAudio = options.capturesSystemAudio
        if options.capturesSystemAudio {
            configuration.excludesCurrentProcessAudio = true
        }
        if #available(macOS 15.0, *) {
            configuration.showMouseClicks = false
            configuration.captureMicrophone = options.microphoneDeviceID != nil
            if let microphoneDeviceID = options.microphoneDeviceID {
                configuration.microphoneCaptureDeviceID = microphoneDeviceID
            }
        }
        return configuration
    }

    nonisolated func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        switch type {
        case .screen:
            if let status = Self.frameStatus(for: sampleBuffer),
               status == .blank || status == .suspended || status == .stopped {
                return
            }
            onVideoFrame?(sampleBuffer)
        case .audio:
            onAudioSample?(sampleBuffer, .system)
        case .microphone:
            onAudioSample?(sampleBuffer, .microphone)
        @unknown default:
            break
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }

    private static func frameStatus(for sampleBuffer: CMSampleBuffer) -> SCFrameStatus? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
              let rawValue = attachments.first?[SCStreamFrameInfo.status] as? Int else {
            return nil
        }

        return SCFrameStatus(rawValue: rawValue)
    }
}

nonisolated struct ScreenRecordingWriterResult: Sendable {
    let url: URL?
    let error: Error?
    /// Host-clock seconds of the first written video frame.
    let sessionStartUptime: TimeInterval?
    /// Duration of the written movie in seconds (pause time excluded).
    var duration: TimeInterval

    /// Whether there is a playable file worth keeping. Thanks to movie
    /// fragments, a writer that failed mid-recording still leaves usable
    /// footage as long as at least one frame was written.
    var fileIsUsable: Bool {
        url != nil && sessionStartUptime != nil && duration > 0.1
    }
}

nonisolated final class ScreenRecordingWriter: @unchecked Sendable {
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var microphoneInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let writingQueue = DispatchQueue(label: "com.bettershot.screen-recording.writer", qos: .userInitiated)
    private var outputURL: URL?
    private var isSessionStarted = false
    private var sessionStartTime: CMTime?
    /// ScreenCaptureKit sends a picture only when the screen changes. Until the next one, or the end, this one stays.
    private var lastPicture: CVPixelBuffer?
    private var isPictureWaiting = false
    private var pausedAt: CMTime?
    private var resumedAt: CMTime = .zero
    private var totalPauseDuration: CMTime = .zero
    private var latestAdjustedTime: CMTime?
    private var failureError: Error?
    private var didReportFailure = false

    var onFailure: ((Error) -> Void)?

    /// The clock that the samples come with.
    static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func setupWriter(
        outputURL: URL,
        videoWidth: Int,
        videoHeight: Int,
        includesSystemAudio: Bool,
        includesMicrophone: Bool
    ) throws {
        try? FileManager.default.removeItem(at: outputURL)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        // Fragmented movie: a crash or hard failure mid-recording still
        // leaves a file playable up to the last fragment.
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)

        let bitRate = max(20_000_000, videoWidth * videoHeight * 4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: videoWidth,
            AVVideoHeightKey: videoHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalKey: 60
            ] as [String: Any]
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true
        writer.add(input)

        var systemAudioInput: AVAssetWriterInput?
        if includesSystemAudio {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings(channels: 2))
            audioInput.expectsMediaDataInRealTime = true
            writer.add(audioInput)
            systemAudioInput = audioInput
        }

        var microphoneInput: AVAssetWriterInput?
        if includesMicrophone {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings(channels: 1))
            audioInput.expectsMediaDataInRealTime = true
            writer.add(audioInput)
            microphoneInput = audioInput
        }

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: videoWidth,
                kCVPixelBufferHeightKey as String: videoHeight
            ]
        )

        guard writer.startWriting() else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }

        writingQueue.sync {
            assetWriter = writer
            videoInput = input
            self.systemAudioInput = systemAudioInput
            self.microphoneInput = microphoneInput
            pixelBufferAdaptor = adaptor
            self.outputURL = outputURL
            isSessionStarted = false
            sessionStartTime = nil
            lastPicture = nil
            isPictureWaiting = false
            pausedAt = nil
            resumedAt = .zero
            totalPauseDuration = .zero
            latestAdjustedTime = nil
            failureError = nil
            didReportFailure = false
        }
    }

    private static func audioSettings(channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels > 1 ? 192_000 : 96_000
        ]
    }

    func pause(at time: CMTime = ScreenRecordingWriter.now) {
        writingQueue.async { [weak self] in
            guard let self, pausedAt == nil else { return }

            appendLastPicture(at: time)
            pausedAt = time
        }
    }

    func resume(at time: CMTime = ScreenRecordingWriter.now) {
        writingQueue.async { [weak self] in
            guard let self, let pausedAt else { return }

            if let sessionStartTime {
                totalPauseDuration = totalPauseDuration + time - max(pausedAt, sessionStartTime)
            }
            self.pausedAt = nil
            resumedAt = time
            // What changed during the pause may not change again.
            appendLastPicture(at: time)
        }
    }

    func writeVideoSample(_ sampleBuffer: CMSampleBuffer) {
        let sendableSampleBuffer = SendableSampleBuffer(sampleBuffer)
        // Apply backpressure at the ScreenCaptureKit callback boundary. An
        // unbounded async hop retains full-resolution IOSurfaces when the
        // encoder falls behind and can terminate a long 4K recording through
        // memory pressure. SCStream's small queue can intentionally drop a
        // frame instead; losing a frame is preferable to losing the session.
        writingQueue.sync { [weak self, sendableSampleBuffer] in
            autoreleasepool {
                guard let self, self.assetWriter != nil else { return }

                let sampleBuffer = sendableSampleBuffer.sampleBuffer
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    // Nothing changed on the screen, so there is time for a picture that the encoder refused.
                    self.repeatLastPicture(at: Self.now)
                    return
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

                if !self.isSessionStarted {
                    self.sessionStartTime = time
                    self.assetWriter?.startSession(atSourceTime: .zero)
                    self.isSessionStarted = true
                }

                self.lastPicture = pixelBuffer
                if self.pausedAt == nil { self.appendLastPicture(at: time) }
            }
        }
    }

    private func appendLastPicture(at time: CMTime) {
        guard let lastPicture, let videoInput, let pixelBufferAdaptor, checkWriterHealth() else { return }
        isPictureWaiting = !videoInput.isReadyForMoreMediaData
        guard !isPictureWaiting else { return }

        // The last picture of a pause can arrive after it, and two pictures never share one time. The first one opens the
        // film, also when the encoder has refused it for a while.
        let adjustedPTS = latestAdjustedTime.map { max(adjustedTime(time), $0 + CMTime(value: 1, timescale: 600)) } ?? .zero
        if pixelBufferAdaptor.append(lastPicture, withPresentationTime: adjustedPTS) {
            latestAdjustedTime = adjustedPTS
        } else {
            _ = checkWriterHealth()
        }
    }

    /// A part of the movie is complete only when the picture after it comes. So a still screen gives its picture again
    /// each second. Without it, a crash or a full disk takes everything since the last change, with all the sound.
    private func repeatLastPicture(at time: CMTime) {
        guard pausedAt == nil else { return }
        let isOld = latestAdjustedTime.map { adjustedTime(time) - $0 > CMTime(value: 1, timescale: 1) } ?? false
        if isPictureWaiting || isOld { appendLastPicture(at: time) }
    }

    func writeAudioSample(_ sampleBuffer: CMSampleBuffer, kind: ScreenRecordingAudioKind) {
        let sendableSampleBuffer = SendableSampleBuffer(sampleBuffer)
        writingQueue.sync { [weak self, sendableSampleBuffer] in
            autoreleasepool {
                guard let self else { return }

                let input: AVAssetWriterInput?
                switch kind {
                case .system:
                    input = self.systemAudioInput
                case .microphone:
                    input = self.microphoneInput
                }
                // Audio before the first video frame has no timeline home yet.
                guard let input, self.isSessionStarted else { return }

                let sampleBuffer = sendableSampleBuffer.sampleBuffer
                let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                let adjustedPTS = self.adjustedTime(time)
                // Sound arrives late, so the end of the last word can come after the pause began.
                let isBeforePause = self.pausedAt.map { time + CMSampleBufferGetDuration(sampleBuffer) <= $0 } ?? true
                guard isBeforePause, time >= self.resumedAt, adjustedPTS >= .zero,
                      self.checkWriterHealth(),
                      input.isReadyForMoreMediaData,
                      let retimed = Self.retime(sampleBuffer, to: adjustedPTS) else {
                    return
                }
                self.repeatLastPicture(at: time)
                if !input.append(retimed) {
                    _ = self.checkWriterHealth()
                }
            }
        }
    }

    /// Returns false - and reports the failure exactly once - when the
    /// asset writer has silently entered the failed state (disk full,
    /// encoder error, non-monotonic timestamps).
    private func checkWriterHealth() -> Bool {
        guard let assetWriter else { return false }
        guard assetWriter.status == .failed else { return true }

        if failureError == nil {
            failureError = assetWriter.error ?? CocoaError(.fileWriteUnknown)
        }
        if !didReportFailure, let failureError {
            didReportFailure = true
            onFailure?(failureError)
        }
        return false
    }

    func finishWriting(at end: CMTime) async -> ScreenRecordingWriterResult {
        var result = await close(at: end)
        // After a failure, such as a full disk, only the file knows how much of the recording it has.
        if result.error != nil, let url = result.url {
            result.duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        }
        return result
    }

    private func close(at end: CMTime) async -> ScreenRecordingWriterResult {
        await withCheckedContinuation { continuation in
            writingQueue.async { [weak self] in
                guard let self, let assetWriter else {
                    continuation.resume(returning: ScreenRecordingWriterResult(
                        url: self?.outputURL,
                        error: nil,
                        sessionStartUptime: nil,
                        duration: 0
                    ))
                    return
                }

                let url = self.outputURL
                let sessionStartUptime = self.sessionStartTime?.seconds
                var filmEnd = self.latestAdjustedTime
                if assetWriter.status == .writing {
                    // Without this, a recording ends when the screen last changed. A pause has its last picture already.
                    if self.pausedAt == nil { self.appendLastPicture(at: end) }
                    // Also when the encoder took no picture any more: the sound goes on until here.
                    filmEnd = self.latestAdjustedTime.map { max($0, self.adjustedTime(self.pausedAt ?? end)) }
                }
                let duration = filmEnd?.seconds ?? 0
                let priorError = self.failureError

                guard assetWriter.status == .writing else {
                    // Already failed: finishWriting would throw an exception;
                    // the fragmented file on disk is what we have.
                    self.cleanup()
                    continuation.resume(returning: ScreenRecordingWriterResult(
                        url: url,
                        error: priorError ?? assetWriter.error,
                        sessionStartUptime: sessionStartUptime,
                        duration: duration
                    ))
                    return
                }

                if let filmEnd { assetWriter.endSession(atSourceTime: filmEnd) }
                self.videoInput?.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.microphoneInput?.markAsFinished()
                assetWriter.finishWriting {
                    let error = priorError ?? (assetWriter.status == .completed ? nil : assetWriter.error)
                    self.cleanup()
                    continuation.resume(returning: ScreenRecordingWriterResult(
                        url: url,
                        error: error,
                        sessionStartUptime: sessionStartUptime,
                        duration: duration
                    ))
                }
            }
        }
    }

    func cancel() async {
        await withCheckedContinuation { continuation in
            writingQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }

                if let assetWriter, assetWriter.status == .writing {
                    assetWriter.cancelWriting()
                }
                if let outputURL {
                    try? FileManager.default.removeItem(at: outputURL)
                }
                cleanup()
                continuation.resume()
            }
        }
    }

    private func adjustedTime(_ originalTime: CMTime) -> CMTime {
        var adjusted = originalTime
        if let sessionStartTime {
            adjusted = CMTimeSubtract(adjusted, sessionStartTime)
        }
        if totalPauseDuration > .zero {
            adjusted = CMTimeSubtract(adjusted, totalPauseDuration)
        }
        return adjusted
    }

    private static func retime(_ sampleBuffer: CMSampleBuffer, to newPTS: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(sampleBuffer),
            presentationTimeStamp: newPTS,
            decodeTimeStamp: .invalid
        )
        var newBuffer: CMSampleBuffer?

        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &newBuffer
        )
        return status == noErr ? newBuffer : nil
    }

    private func cleanup() {
        assetWriter = nil
        videoInput = nil
        systemAudioInput = nil
        microphoneInput = nil
        pixelBufferAdaptor = nil
        outputURL = nil
        isSessionStarted = false
        sessionStartTime = nil
        lastPicture = nil
        isPictureWaiting = false
        pausedAt = nil
        resumedAt = .zero
        totalPauseDuration = .zero
        latestAdjustedTime = nil
        failureError = nil
        didReportFailure = false
    }
}

nonisolated private struct SendableSampleBuffer: @unchecked Sendable {
    let sampleBuffer: CMSampleBuffer

    init(_ sampleBuffer: CMSampleBuffer) {
        self.sampleBuffer = sampleBuffer
    }
}
