import ScreenCaptureKit
import AVFoundation
import AppKit

@MainActor
@Observable
final class ScreenRecordingManager: NSObject {
    static let shared = ScreenRecordingManager()

    enum State: Equatable {
        case idle
        case preparing
        case recording
        case paused
        case stopping
    }

    private(set) var state: State = .idle
    private(set) var elapsedSeconds: Int = 0

    private var stream: SCStream?
    private var session: RecordingSession?
    private var outputURL: URL?
    private var timer: Timer?
    nonisolated(unsafe) private var _streamSession: RecordingSession?

    private let videoQueue = DispatchQueue(label: "com.bettershot.recording.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.bettershot.recording.audio", qos: .userInteractive)

    private override init() { super.init() }

    var isRecording: Bool { state == .recording || state == .paused }

    // MARK: - Start

    func startRecording(on screen: NSScreen? = nil) async throws -> Bool {
        return try await startFullScreenRecording(on: screen)
    }

    func startFullScreenRecording(on screen: NSScreen? = nil) async throws -> Bool {
        guard state == .idle else { return false }
        state = .preparing

        let captureAudio = AppPreferences.recordingCaptureAudio
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let target = screen ?? NSScreen.underCursor
        guard let display = Self.display(for: target?.displayID, in: content) else {
            state = .idle
            return false
        }

        let ownBundleID = Bundle.main.bundleIdentifier ?? ""
        let excludedApps = content.applications.filter { $0.bundleIdentifier == ownBundleID }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        // Record at the display's own backing scale. Hardcoding 2x upsamples 1x
        // external monitors to double their native resolution for no added detail.
        let scale = target?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        return try await beginCapture(
            filter: filter,
            width: Int(CGFloat(display.width) * scale),
            height: Int(CGFloat(display.height) * scale),
            captureAudio: captureAudio
        )
    }

    /// Resolves the `SCDisplay` for a display ID, falling back to the first shareable
    /// display when the ID is unknown or that display has been disconnected.
    private static func display(for displayID: CGDirectDisplayID?, in content: SCShareableContent) -> SCDisplay? {
        if let displayID,
           let match = content.displays.first(where: { $0.displayID == displayID }) {
            return match
        }
        return content.displays.first
    }

    func startAreaRecording() async throws -> Bool {
        guard state == .idle else { return false }

        let overlay = RegionSelectionOverlay()
        guard let selection = await overlay.selectRegion() else { return false }

        state = .preparing
        let captureAudio = AppPreferences.recordingCaptureAudio
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = Self.display(for: selection.displayID, in: content) else {
            state = .idle
            return false
        }

        let ownBundleID = Bundle.main.bundleIdentifier ?? ""
        let excludedApps = content.applications.filter { $0.bundleIdentifier == ownBundleID }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let contentRect = try await filter.contentRect
        let pointPixelScale = try await filter.pointPixelScale

        // `selection.pointsRect` is in global CoreGraphics points (top-left origin).
        // Rebase it onto the selected display using that display's CG bounds — the
        // previous code mixed in AppKit screen frames, which only agreed with CG
        // coordinates on the main display.
        let displayBounds = CGDisplayBounds(display.displayID)
        let local = selection.pointsRect
            .offsetBy(dx: -displayBounds.minX, dy: -displayBounds.minY)
            .intersection(CGRect(origin: .zero, size: displayBounds.size))

        guard !local.isNull, local.width >= 1, local.height >= 1 else {
            state = .idle
            return false
        }

        let scaleX = contentRect.width / displayBounds.width
        let scaleY = contentRect.height / displayBounds.height

        let mappedSourceRect = CGRect(
            x: contentRect.minX + local.minX * scaleX,
            y: contentRect.minY + local.minY * scaleY,
            width: local.width * scaleX,
            height: local.height * scaleY
        )

        let scale = CGFloat(pointPixelScale)
        let captureWidth = Int(mappedSourceRect.width * scale)
        let captureHeight = Int(mappedSourceRect.height * scale)

        return try await beginCapture(
            filter: filter,
            width: captureWidth,
            height: captureHeight,
            captureAudio: captureAudio,
            sourceRect: mappedSourceRect
        )
    }

    private func beginCapture(
        filter: SCContentFilter,
        width: Int,
        height: Int,
        captureAudio: Bool,
        sourceRect: CGRect? = nil
    ) async throws -> Bool {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height

        if let sourceRect {
            config.sourceRect = sourceRect
        }
        let fps = AppPreferences.recordingFPS
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 5
        config.showsCursor = AppPreferences.recordingShowCursor

        if captureAudio {
            config.capturesAudio = true
            config.sampleRate = 48000
            config.channelCount = 2
        }

        let dir = AppPreferences.saveDirectory
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let path = "\(dir)/bettershot_\(stamp).mp4"
        let url = URL(fileURLWithPath: path)
        outputURL = url

        let recordingSession = try RecordingSession(
            outputURL: url,
            width: width,
            height: height,
            fps: fps,
            includeAudio: captureAudio
        )

        guard recordingSession.startWriting() else {
            state = .idle
            return false
        }

        self.session = recordingSession
        self._streamSession = recordingSession

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if captureAudio {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }

        self.stream = scStream

        try await scStream.startCapture()
        recordingSession.isCapturing = true

        state = .recording
        elapsedSeconds = 0
        startTimer()

        return true
    }

    // MARK: - Stop

    func stopRecording() async -> URL? {
        guard isRecording, state != .stopping else { return nil }
        state = .stopping
        stopTimer()

        session?.isCapturing = false

        if let stream {
            try? stream.removeStreamOutput(self, type: .screen)
            try? stream.removeStreamOutput(self, type: .audio)
            try? await stream.stopCapture()
        }
        stream = nil

        session?.finishInputs()
        await session?.finishWriting()
        session = nil
        _streamSession = nil

        state = .idle
        elapsedSeconds = 0

        let url = outputURL
        outputURL = nil
        return url
    }

    // MARK: - Pause / Resume

    func pauseRecording() {
        guard state == .recording else { return }
        session?.isCapturing = false
        state = .paused
        stopTimer()
    }

    func resumeRecording() {
        guard state == .paused else { return }
        session?.isCapturing = true
        state = .recording
        startTimer()
    }

    func togglePause() {
        if state == .recording { pauseRecording() }
        else if state == .paused { resumeRecording() }
    }

    // MARK: - Cancel

    func cancelRecording() async {
        guard (isRecording || state == .preparing) && state != .stopping else { return }
        stopTimer()
        session?.isCapturing = false

        if let stream {
            try? stream.removeStreamOutput(self, type: .screen)
            try? stream.removeStreamOutput(self, type: .audio)
            try? await stream.stopCapture()
        }
        stream = nil

        session?.cancelWriting()
        session = nil
        _streamSession = nil

        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
        }
        outputURL = nil

        state = .idle
        elapsedSeconds = 0
    }

    // MARK: - Timer

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsedSeconds += 1
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - SCStreamDelegate

extension ScreenRecordingManager: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in
            if self.isRecording {
                _ = await self.stopRecording()
            }
        }
    }
}

// MARK: - SCStreamOutput

extension ScreenRecordingManager: SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard sampleBuffer.isValid else { return }
            _streamSession?.appendVideoSample(sampleBuffer)
        case .audio:
            _streamSession?.appendAudioSample(sampleBuffer)
        @unknown default:
            break
        }
    }
}
