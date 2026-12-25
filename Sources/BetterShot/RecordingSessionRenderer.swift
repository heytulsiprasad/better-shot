//
//  RecordingSessionRenderer.swift
//  BetterShot
//
//  On-demand utility for workflows that require a single flattened movie.
//  The capture pipeline keeps screen and camera as separate safety masters;
//  this renderer must not run on the recording Stop/presentation path.
//

import AppKit
import AVFoundation
import CoreGraphics

@MainActor
enum RecordingSessionRenderer {
    private enum RenderError: LocalizedError {
        case missingCameraTrack

        var errorDescription: String? {
            "The camera recording does not contain a readable video track."
        }
    }

    /// Creates a flattened deliverable when explicitly requested for a session
    /// whose raw screen master would not match what the user sees: a camera
    /// source, a cursor-hidden capture, or any saved Studio project. Only a
    /// never-edited, cursor-visible, camera-less capture is already its own
    /// complete result and skips the expensive second encode.
    static func ensureDeliverable(
        for session: RecordingSession,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let manifest = session.loadCaptureManifest()
        let pointerSynthesized = manifest?.pointerSynthesized == true
        // Draft edits count: a flatten made for an upload must show what the
        // user last saw in Studio, not the last state they pressed Save on.
        let editDocument = session.effectiveEditDocument()
        guard session.hasCamera || pointerSynthesized || editDocument != nil else {
            return session.screenURL
        }
        if let existing = session.freshFinalURL(matching: editDocument) { return existing }

        let configuration = try await configuration(for: session, document: editDocument)
        let temporaryURL = try await RecordingStudioExporter().export(configuration) { progress in
            onProgress?(progress)
        }
        do {
            return try session.installFinalVideo(
                movingFrom: temporaryURL,
                renderedFrom: editDocument
            )
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    /// Writes the recording as a GIF beside its footage, which stays, so the choice can be undone.
    static func makeGIF(
        for session: RecordingSession,
        settings: RecordingGIFSettings,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let document = session.effectiveEditDocument()
        let configuration = try await configuration(for: session, document: document, gif: settings)
        let temporaryURL = try await RecordingStudioExporter().export(configuration, progress: onProgress)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        try Task.checkCancellation()
        return try session.installGIF(
            movingFrom: temporaryURL, madeWith: RecordingGIFStamp(settings: settings, document: document))
    }

    /// The GIF of a recording that was made as one. When the recording was edited since then, it is made again.
    static func ensureGIF(
        for session: RecordingSession,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        if let fresh = session.freshGIFURL { return fresh }
        return try await makeGIF(
            for: session, settings: session.loadGIFStamp()?.settings ?? AppPreferences.recordingGIF, onProgress: onProgress)
    }

    /// Everything the project draws and plays, as the studio shows it.
    private static func configuration(
        for session: RecordingSession,
        document: RecordingEditDocument?,
        gif: RecordingGIFSettings? = nil
    ) async throws -> RecordingStudioExporter.Configuration {
        let manifest = session.loadCaptureManifest()
        let pointerSynthesized = manifest?.pointerSynthesized == true
        let asset = AVURLAsset(url: session.screenURL)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else {
            throw RecordingStudioExporter.ExportError.noVideoTrack
        }

        if session.hasCamera {
            let cameraAsset = AVURLAsset(url: session.cameraURL)
            guard try await !cameraAsset.loadTracks(withMediaType: .video).isEmpty else {
                throw RenderError.missingCameraTrack
            }
        }

        let canvasSize = try await outputSize(for: asset, manifest: manifest)
        let recordingPointScale = max(manifest?.pixelScale ?? 1, 1)
        let recordingPointSize = CGSize(
            width: canvasSize.width / CGFloat(recordingPointScale),
            height: canvasSize.height / CGFloat(recordingPointScale)
        )
        // Off the main actor, because the sidecar of a long recording is megabytes of JSON.
        let capture = await Task.detached(priority: .userInitiated) {
            PointerStreamSanitizer.sanitize(
                session.loadPointerCapture() ?? PointerCaptureFile(),
                options: PointerSanitizeOptions(
                    recordingSizeInPoints: recordingPointSize
                )
            ).sanitizedCapture
        }.value
        var style = document?.style.value ?? RecordingStudioDefaults.style
        // Selecting a camera means the default delivered recording includes
        // it; a saved Studio project that explicitly hid the bubble wins.
        style.camera.isVisible = session.hasCamera && (document?.style.value.camera.isVisible ?? true)
        let zoomEnabled = document?.zoomEnabled ?? true
        let zoomCues = document?.zoomCues
            ?? ZoomCueSynthesizer.cues(from: capture, duration: duration)
        let clipTimeline: RecordingClipTimeline
        if let clips = document?.clips, !clips.isEmpty {
            clipTimeline = RecordingClipTimeline(segments: clips).normalized(to: duration)
        } else {
            clipTimeline = .legacyTrim(
                start: document?.trimStart,
                end: document?.trimEnd,
                sourceDuration: duration
            )
        }
        // The crop and the replaced soundtrack are edits like the others. Leaving them out
        // here would share the footage and the voice the user cut away.
        let crop = document?.cropValue ?? RecordingVideoCrop.unit
        let videoSize = RecordingVideoCrop.croppedSize(canvasSize, crop: crop)
        let replacementAudioURL = document?.replacementAudioFileName
            .map { session.directoryURL.appendingPathComponent($0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let viewportTimeline = (zoomEnabled
            ? ViewportTimeline.build(cues: zoomCues, capture: capture, clipTimeline: clipTimeline)
            : .identity).cropped(to: crop)
        let showsPressEffects = pointerSynthesized
            && manifest?.pressEffectsBaked == false
            && (document?.showsClickEffects ?? manifest?.pressEffectsEnabled ?? true)
        let showsKeystrokes = (document?.showsKeystrokes ?? true) && !capture.keystrokes.isEmpty

        // One pointer timeline serves both jobs: drawing the synthetic
        // cursor and steering the reframe camera's focus.
        let hasPointerData = !capture.travel.isEmpty || !capture.presses.isEmpty
        let pointerTimeline = hasPointerData
            ? PointerTimeline.build(
                capture: capture,
                duration: duration,
                recordingSizeInPoints: recordingPointSize,
                fallbackArtwork: PointerArtworkCapture.defaultArtwork(),
                clipTimeline: clipTimeline,
                options: style.cursor,
                overrideArtwork: PointerArtworkCapture.styledArtwork(style.cursor.appearance)
            )
            : nil

        let showsSubtitles = document?.showsSubtitles ?? true
        let cues = document?.subtitleCues ?? []
        let words = document?.subtitleWords ?? []

        let aspect = document?.exportAspectPreset ?? .original
        let aspectMode = document?.exportAspectContentMode ?? .fill
        let reframe: ReframeTrack? = aspectMode == .fill
            ? ReframeTrack.build(
                preset: aspect,
                sourceSize: videoSize,
                viewportTimeline: viewportTimeline,
                duration: clipTimeline.duration
            ) { editorTime in
                pointerTimeline?.location(at: editorTime).map {
                    let point = RecordingVideoCrop.point($0, in: crop)
                    return CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
                }
            }
            : nil
        let fitContentAspect: CGFloat? =
            aspect != .original && aspectMode == .fit && videoSize.height > 0
                ? videoSize.width / videoSize.height
                : nil

        return RecordingStudioExporter.Configuration(
            screenURL: session.screenURL,
            cameraURL: session.hasCamera ? session.cameraURL : nil,
            cameraOffset: manifest?.cameraLeadIn ?? 0,
            style: style,
            viewportTimeline: viewportTimeline,
            pointerTimeline: pointerSynthesized ? pointerTimeline : nil,
            showsPressEffects: showsPressEffects,
            keystrokeTimeline: showsKeystrokes
                ? KeystrokeCaptionTimeline(events: capture.keystrokes)
                : nil,
            keystrokePlacement: document?.keystrokePlacement ?? .bottomCenter,
            subtitleTimeline: showsSubtitles && !cues.isEmpty
                ? SubtitleTimeline(cues: cues)
                : nil,
            subtitleStyle: document?.subtitleStyle ?? SubtitleBarStyle(),
            karaokeTimeline: showsSubtitles && !cues.isEmpty && !words.isEmpty
                ? KaraokeTimeline(cues: cues, words: words)
                : nil,
            canvasSize: aspect == .original
                ? videoSize
                : aspect.canvasSize(for: videoSize),
            clipTimeline: clipTimeline,
            exportSettings: document?.exportSettings ?? VideoCompressionSettings(),
            audioReplacementURL: replacementAudioURL,
            reframe: reframe,
            fitContentAspect: fitContentAspect,
            crop: crop,
            masks: document?.masks ?? [],
            timeline3D: Recording3DTimeline(shots: document?.shots3D ?? [], duration: clipTimeline.duration),
            gif: gif,
            // Like in the studio, a project without a look keeps the one from before it could be changed.
            keystrokeLook: document == nil
                ? AppPreferences.recordingKeystrokeLook : document?.keystrokeLook ?? KeystrokeCaptionLook(),
            audioSources: await RecordingAudioSource.load(
                from: try await asset.loadTracks(withMediaType: .audio), manifest: manifest),
            audioLevels: document?.audioLevels ?? RecordingAudioLevels()
        )
    }

    static func presentFailure(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The camera video could not be added"
        alert.informativeText = "Your screen, camera, and audio masters are safe in the recording project, but BetterShot could not create the combined video: \(error.localizedDescription)"
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private static func outputSize(
        for asset: AVURLAsset,
        manifest: CaptureManifest?
    ) async throws -> CGSize {
        if let manifest, manifest.pixelWidth > 0, manifest.pixelHeight > 0 {
            return CGSize(width: manifest.pixelWidth, height: manifest.pixelHeight)
        }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw RecordingStudioExporter.ExportError.noVideoTrack
        }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let transformed = size.applying(transform)
        return CGSize(width: abs(transformed.width), height: abs(transformed.height))
    }
}
