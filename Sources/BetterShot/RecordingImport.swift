//
//  RecordingImport.swift
//  BetterShot
//
//  Opens a movie that was made elsewhere. The studio edits recording
//  packages, so a copy of the movie goes into a new one. The file that was
//  chosen is only read.
//

import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import UniformTypeIdentifiers

enum RecordingImportError: LocalizedError {
    case unreadable
    case noVideo
    case tooShort

    var errorDescription: String? {
        switch self {
        case .unreadable: "The file is empty, damaged, or in a format macOS can’t play. Convert it to MP4 or MOV, then try again."
        case .noVideo: "There is no video in this file."
        case .tooShort: "The video is too short to edit. Choose one that lasts at least \(RecordingClipSegment.minimumDuration) seconds."
        }
    }
}

@MainActor
enum RecordingImport {
    private static weak var openPanel: NSOpenPanel?

    /// Asks for a movie and opens it.
    static func chooseMovie() {
        NSApp.activate(ignoringOtherApps: true)
        if let openPanel, openPanel.isVisible { return openPanel.makeKeyAndOrderFront(nil) }
        let panel = NSOpenPanel()
        openPanel = panel
        panel.allowedContentTypes = AVURLAsset.audiovisualTypes()
            .compactMap { UTType($0.rawValue) }
            .filter { $0.conforms(to: .movie) }
        panel.message = "Choose a video to edit in BetterShot. The file itself stays as it is."
        // Not `runModal`: a GIF or an upload that is being made would stand still until the panel closes.
        panel.begin { response in
            if response == .OK, let url = panel.url { open(url) }
        }
    }

    /// Opens a copy of the movie in the recording editor. The task ends when it is open, or could not be opened.
    @discardableResult
    static func open(_ url: URL) -> Task<Void, Never> {
        let screen = ActiveDisplayResolver.activeScreen(preferPointer: true)
        let toast = TransferToastPanel()
        let task = Task { await importAndEdit(url, screen: screen) }
        let card = Task {
            // Most movies open at once. A copy from another disk or a conversion shows that it is working.
            try await Task.sleep(for: .seconds(0.6))
            // A sleep that is over throws nothing: when the app was busy, the movie can be open by now.
            guard !Task.isCancelled, let screen else { return }
            toast.show(TransferStatusCard(
                status: .working(stage: TransferStage(label: "Opening the video", icon: "film"), progress: nil),
                onCancel: {
                    task.cancel()
                    toast.hide()
                }
            ), on: screen)
        }
        return Task {
            await task.value
            card.cancel()
            toast.hide()
        }
    }

    private static func importAndEdit(_ url: URL, screen: NSScreen?) async {
        do {
            let session = try await importMovie(at: url)
            let historyURL = await ScreenshotHistoryStore.shared.importRecordingSession(session, isCapture: false)
            RecordingProjectStore.shared.reload()
            PreviewPanelPresenter.shared.onEditVideo?(historyURL)
        } catch {
            guard !Task.isCancelled else { return }
            ToastWindow.shared.show(
                isError: true, title: "Couldn’t open “\(url.lastPathComponent)”",
                message: error.localizedDescription,
                systemIcon: "exclamationmark.triangle", duration: 6, on: screen
            )
        }
    }

    /// Makes a recording from a copy of the movie.
    static func importMovie(at url: URL) async throws -> RecordingSession {
        let stagingURL = ScreenshotFileNaming.scratchURL(
            "import", extension: URL(fileURLWithPath: RecordingSession.screenFileName).pathExtension)
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        let original = try await ImportedMovie(url: url)
        if original.isPlain {
            try await VideoFileActions.copy(url, to: stagingURL)
        } else {
            try await original.writePlain(to: stagingURL)
        }
        // Read again, because the copy is what the editor opens.
        let movie = try await ImportedMovie(url: stagingURL)
        try Task.checkCancellation()

        // Nothing is awaited from here on: a package without its manifest counts as an interrupted recording.
        let session = try RecordingSessionStore.createSession()
        do {
            try FileManager.default.moveItem(at: stagingURL, to: session.screenURL)
            try session.writeCaptureManifest(movie.manifest)
        } catch {
            RecordingSessionStore.deleteSession(session)
            throw error
        }
        session.updateProjectMetadata {
            $0.displayName = url.deletingPathExtension().lastPathComponent
            $0.fileName = url.lastPathComponent
        }
        return session
    }
}

/// What the editor has to know about a movie from elsewhere.
@MainActor
private struct ImportedMovie {
    let asset: AVURLAsset
    let duration: TimeInterval
    let size: CGSize
    let hasSound: Bool
    let pictureEnd: CMTime
    /// The editor draws the pictures as they are stored, from this one file. False for a movie that has to be turned,
    /// stretched, or converted from HDR to look right, and for one that only refers to other files.
    let isPlain: Bool

    init(url: URL) async throws {
        asset = AVURLAsset(url: url)
        guard let (isReadable, length, tracks) = try? await asset.load(.isReadable, .duration, .tracks), isReadable else {
            throw RecordingImportError.unreadable
        }
        guard let video = tracks.first(where: { $0.mediaType == .video }), length.seconds.isFinite, length.seconds > 0 else {
            throw RecordingImportError.noVideo
        }
        guard length.seconds >= RecordingClipSegment.minimumDuration else { throw RecordingImportError.tooShort }
        guard try await video.load(.isDecodable) else { throw RecordingImportError.unreadable }
        duration = length.seconds
        hasSound = tracks.contains { $0.mediaType == .audio }

        let (naturalSize, transform, formats, range) = try await video.load(
            .naturalSize, .preferredTransform, .formatDescriptions, .timeRange)
        size = naturalSize
        pictureEnd = range.end
        let stored = formats.first.map(CMVideoFormatDescriptionGetDimensions)
        let isHDR = try await !asset.loadTracks(withMediaCharacteristic: .containsHDRVideo).isEmpty
        var isComplete = true
        for track in tracks {
            if try await !track.load(.isSelfContained) { isComplete = false }
        }
        isPlain = transform.isIdentity && !isHDR && isComplete
            && stored.map { CGSize(width: Int($0.width), height: Int($0.height)) } == naturalSize
    }

    /// Writes the movie the way a player shows it.
    func writePlain(to url: URL) async throws {
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw RecordingImportError.unreadable
        }
        export.videoComposition = composition
        // Sound comes in whole packets. The little that runs on after the last picture would bring a black one.
        if duration - pictureEnd.seconds < 0.1 {
            export.timeRange = CMTimeRange(start: .zero, end: pictureEnd)
        }
        try await export.export(to: url, as: .mov)
    }

    var manifest: CaptureManifest {
        var manifest = CaptureManifest()
        manifest.duration = duration
        manifest.pixelWidth = Int(size.width)
        manifest.pixelHeight = Int(size.height)
        manifest.includesMicrophone = hasSound
        return manifest
    }
}
