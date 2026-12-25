import AppKit
import SwiftUI

/// Coordinates the full capture pipeline: hide window -> capture -> sound -> preview/editor.
@MainActor
@Observable
final class CaptureOrchestrator {
    static let shared = CaptureOrchestrator()

    private(set) var lastCaptureURL: URL?
    private(set) var captureInProgress = false
    private var pendingCaptures: [CaptureRequest] = []
    private var captureScreen: NSScreen?

    private init() {}

    func performCapture(_ action: ShortcutService.Action, on screen: NSScreen? = nil) async {
        await performCapture(CaptureRequest(action: action, screen: screen))
    }

    func performCapture(_ request: CaptureRequest) async {
        if request.action == .scrollCapture, ScrollCaptureSessionPresenter.shared.isActive {
            ScrollCaptureSessionPresenter.shared.stop()
            return
        }
        // The upload is all that this shortcut is for, so nobody picks an area in vain.
        if request.action == .regionUpload, let problem = R2CredentialStore.shared.snapshot().shareBlocker {
            ToastWindow.shared.show(isError: true, title: "No screenshot taken", message: problem, systemIcon: "icloud.slash",
                duration: 5, on: request.screen)
            return
        }
        guard request.action == .colorPicker || ScreenCapturePermission.isReadyToCapture() else { return }
        pendingCaptures.append(request)
        guard !captureInProgress else { return }
        captureInProgress = true
        while !pendingCaptures.isEmpty {
            let next = pendingCaptures.removeFirst()
            captureScreen = next.screen
            await executeCapture(next)
        }
        captureScreen = nil
        captureInProgress = false
    }

    func captureLastRegion(on screen: NSScreen? = nil) async {
        guard !captureInProgress, let area = AppPreferences.lastRegionRect else { return }
        await performCapture(CaptureRequest(action: .previousRegion, screen: screen, area: area))
    }

    private func performScrollCapture(_ request: CaptureRequest) async {
        let rect: CGRect, selectedScreen: NSScreen
        if let area = request.area, let screen = request.screen {
            (rect, selectedScreen) = (area, screen)
        } else {
            let outcome = await RegionSelectionOverlay().selectRegion(allowsWindowSelection: false)
            guard case .region(let selection) = outcome,
                  let screen = ActiveDisplayResolver.screen(for: selection.displayID) else { return }
            rect = RegionGeometry.pointsRect(global: selection.pointsRect, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height)
            selectedScreen = screen
        }
        captureScreen = selectedScreen
        guard await countDown(request.delay ?? 0) else { return }
        switch await ScrollCaptureSessionPresenter.shared.capture(rect: rect, on: selectedScreen, autoScrolls: request.autoScrolls) {
        case .completed(let image):
            do {
                let url = try await Self.writeScrollImage(image)
                ScreenCapture.shared.playShutterSound()
                await processCapturedImage(url, action: .scrollCapture, afterCapture: request.afterCapture, confirmsUpload: request.confirmsUpload)
            } catch {
                ToastWindow.shared.show(isError: true, title: "Couldn’t finish scrolling capture",
                    message: "The image could not be prepared. Select the area and try again. \(error.localizedDescription)",
                    systemIcon: "exclamationmark.triangle", duration: 10, on: selectedScreen)
            }
        case .failed:
            ToastWindow.shared.show(isError: true, title: "Couldn’t capture scrolling area",
                message: "Check Screen & System Audio Recording permission, then select the area and try again.",
                systemIcon: "exclamationmark.triangle", duration: 10, on: selectedScreen)
        case .cancelled:
            break
        }
    }

    private nonisolated static func writeScrollImage(_ image: CGImage) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("bettershot_scroll_\(UUID().uuidString).png")
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .atomic)
            return url
        }.value
    }

    private func executeCapture(_ request: CaptureRequest) async {
        let action = request.action
        if action != .recording {
            await RecordingBarPresenter.shared.hidePickerForCapture()
        }
        switch action {
        case .region, .previousRegion, .timedRegion, .regionCopy, .regionSave, .regionEdit, .regionPin, .regionUpload:
            await captureAndProcess(request) {
                if let area = request.area {
                    return try await ScreenCapture.shared.captureArea(area, includesCursor: request.includesCursor ?? false)
                }
                return try await ScreenCapture.shared.captureRegion()
            }
        case .fullscreen:
            await captureAndProcess(request) {
                try await ScreenCapture.shared.captureFullscreen(on: captureScreen, includesCursor: request.includesCursor ?? false)
            }
        case .window:
            await captureAndProcess(request) { try await ScreenCapture.shared.captureWindow() }
        case .scrollCapture:
            await performScrollCapture(request)
        case .ocr, .ocrSingleLine:
            await performOCR(request)
        case .colorPicker:
            await performColorPick()
        default:
            break
        }
    }

    // MARK: - Private

    private func captureAndProcess(_ request: CaptureRequest, _ capture: () async throws -> URL?) async {
        let delay = request.delay ?? max(request.action == .timedRegion ? 3 : 0, AppPreferences.selfTimerDelay.rawValue)
        guard await countDown(delay) else { return }

        do {
            guard let url = try await capture() else { return }

            ScreenCapture.shared.playShutterSound()

            await processCapturedImage(url, action: request.action, afterCapture: request.afterCapture, confirmsUpload: request.confirmsUpload)
        } catch {
            ToastWindow.shared.show(isError: true, title: "Couldn’t capture screenshot", message: error.localizedDescription,
                systemIcon: "exclamationmark.triangle", duration: 10, on: captureScreen)
        }
    }

    /// False when the display of the capture went away meanwhile. macOS would then take the main one.
    private func countDown(_ seconds: Int) async -> Bool {
        guard seconds > 0 else { return true }
        await CountdownOverlay.shared.showCountdown(seconds: seconds, on: captureScreen)
        guard let captureScreen, !ActiveDisplayResolver.isConnected(captureScreen) else { return true }
        ToastWindow.shared.show(isError: true, title: "Couldn’t capture screenshot", message: "The display is no longer connected.",
            systemIcon: "exclamationmark.triangle", duration: 10)
        return false
    }

    private func performColorPick() async {
        do {
            let overlay = ColorPickerOverlay()
            guard let hex = try await overlay.pickColor() else { return }
            completeTextCapture(hex, action: .colorPicker)
        } catch {
            ToastWindow.shared.show(isError: true, title: "Couldn’t pick color", message: error.localizedDescription,
                systemIcon: "eyedropper", on: captureScreen)
        }
    }

    private func performOCR(_ request: CaptureRequest) async {
        var progress: Task<Void, Never>?
        defer { progress?.cancel() }
        do {
            let options = request.textRecognition ?? AppPreferences.textRecognition
            let text = try await ScreenCapture.shared.captureAndOCR(in: request.area, options: options) {
                progress = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    ToastWindow.shared.show(title: "Recognizing text…", message: "This can take a moment.",
                        systemIcon: "doc.text.viewfinder", duration: 120, on: captureScreen)
                }
            }
            progress?.cancel()
            guard let text else { return }
            completeTextCapture(text, action: request.action)
        } catch {
            ToastWindow.shared.show(isError: true, title: "Couldn’t recognize text", message: error.localizedDescription,
                systemIcon: "doc.text.viewfinder", on: captureScreen)
        }
    }

    /// Copy recognized text or a picked color without changing an empty clipboard result.
    /// A link in the text or in a QR code is offered, never opened by itself.
    func completeTextCapture(_ text: String, action: ShortcutService.Action, pasteboard: NSPasteboard = .general, on screen: NSScreen? = nil) {
        let screen = screen ?? captureScreen
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            ToastWindow.shared.show(isError: true, title: "No text found", message: "Try selecting a clearer text area.",
                systemIcon: "doc.text.viewfinder", on: screen)
            return
        }
        let value = action == .ocrSingleLine ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text
        let isColor = action == .colorPicker
        let copied = Self.copyText(value, to: pasteboard)
        let link = isColor ? nil : RecognizedText.link(in: text)
        ScreenCapture.shared.playShutterSound()
        ToastWindow.shared.show(isError: !copied, title: copied ? "Copied" : "Couldn’t copy",
            message: copied ? (isColor ? "\(value) copied to clipboard" : "Text copied to clipboard") : "Try Copy again.",
            systemIcon: isColor ? "eyedropper" : "doc.text.viewfinder", duration: link == nil ? 2.5 : 10, on: screen,
            action: link.flatMap { link in
                RecognizedText.linkLabel(for: link).map { label in
                    ToastAction(title: "Open Link", detail: label) { NSWorkspace.shared.open(link) }
                }
            })
    }

    @discardableResult
    static func copyText(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    /// Every screenshot starts privately. What happens next is the caller's list, or else what the action stands for.
    func processCapturedImage(_ url: URL, action: ShortcutService.Action = .region,
                              afterCapture: Set<AfterCaptureAction>? = nil, confirmsUpload: Bool = false) async {
        let next = afterCapture ?? AfterCaptureActions.screenshotActions(for: action)
        let (stagedURL, thumbnail) = await stageCapture(url)
        var displayURL = AppPreferences.keepInDeckUntilSaved ? stagedURL : DeckStaging.retain(stagedURL)
        if displayURL != stagedURL { DeckStaging.discard(stagedURL) }
        var saveFailed = false
        if next.contains(.save) {
            do {
                // A staging failure leaves only the original; keep it available for retry.
                guard DeckStaging.isStaged(stagedURL) else { throw CocoaError(.fileWriteUnknown) }
                let savedURL = try ScreenshotFileActions.saveCapture(from: displayURL)
                DeckStaging.discard(displayURL)
                displayURL = savedURL
            } catch {
                saveFailed = true
            }
        }
        lastCaptureURL = displayURL

        if next.contains(.copy) {
            do {
                try ScreenshotFileActions.copyImageToClipboard(from: displayURL)
            } catch {
                ToastWindow.shared.show(isError: true, title: "Copy Failed", message: error.localizedDescription,
                    systemIcon: "exclamationmark.triangle", on: captureScreen)
            }
        }

        PreviewOverlay.shared.show(url: displayURL, on: captureScreen, thumbnail: thumbnail)
        if saveFailed {
            PreviewOverlay.shared.showSaveFailure(for: displayURL)
            return
        }
        let keepsCard = !next.isDisjoint(with: [.showOverlay, .upload])
        if next.contains(.pin) || !keepsCard {
            // Whatever leaves the deck needs its own copy. Without one the card stays, so nothing is lost.
            let retainedURL = DeckStaging.retain(displayURL)
            guard !DeckStaging.isStaged(retainedURL) else { return }
            if next.contains(.pin) { PinnedScreenshotController.shared.pin(url: retainedURL, on: captureScreen) }
        }
        // The editor takes the card away, and with it whatever the card uploads. So the upload starts after that, from the copy that stays.
        let uploadURL = next.contains(.annotate) ? DeckStaging.retain(displayURL) : displayURL
        if next.contains(.annotate) {
            PreviewOverlay.shared.openAnnotateEditor(for: displayURL)
        } else if !keepsCard {
            PreviewOverlay.shared.remove(displayURL)
            if next.contains(.save) { ToastWindow.shared.show(message: "Screenshot saved!", on: captureScreen) }
        }
        if next.contains(.upload), !confirmsUpload || LinkCommands.allowsUpload(of: uploadURL, on: captureScreen) {
            PreviewOverlay.shared.share(uploadURL)
        }
    }

    private func stageCapture(_ url: URL) async -> (URL, NSImage?) {
        let config = AppPreferences.defaultBeautifierConfig
        let thumbnailEdge = OverlayCardSize.large.thumbnailSize.width * 2
        // The capture is named once, here. Its raw source, library copy, and
        // every later Copy or Save keep this name.
        let fileName = ScreenshotFileNaming.currentFileName(extension: AppPreferences.exportFormat.fileExtension)
        let staging = await Task.detached { () -> (URL, CGImage)? in
            guard let folder = try? DeckStaging.makeCaptureDirectory() else { return nil }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let rendered = BeautifierRenderer.render(image: cgImage, config: config),
                  let staged = Self.saveImage(rendered, named: fileName, in: folder.path) else {
                try? FileManager.default.removeItem(at: folder)
                return nil
            }
            let scale = min(1, thumbnailEdge / CGFloat(max(rendered.width, rendered.height)))
            let colorSpace = rendered.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            let thumbnail = (try? AnnotationScenePreviewRenderer.downscaled(rendered, scale: scale, colorSpace: colorSpace)) ?? rendered
            return (staged, thumbnail)
        }.value

        guard let (stagedURL, thumbnail) = staging else {
            ToastWindow.shared.show(isError: true, title: "Couldn’t prepare capture",
                message: "The original screenshot is still available in the preview.",
                systemIcon: "exclamationmark.triangle", on: captureScreen)
            return (Self.unstagedCapture(url, named: fileName), nil)
        }
        do {
            try FileManager.default.moveItem(at: url, to: DeckStaging.rawURL(for: stagedURL))
            return (stagedURL, NSImage(cgImage: thumbnail, size: .zero))
        } catch {
            DeckStaging.discard(stagedURL)
            return (Self.unstagedCapture(url, named: fileName), nil)
        }
    }

    /// When staging fails the original is shown as-is; it still carries the
    /// capture's name, in a private folder of its own.
    private static func unstagedCapture(_ url: URL, named fileName: String) -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BetterShot-Unstaged", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let named = folder.appendingPathComponent(
            ScreenshotFileNaming.fileName(of: URL(fileURLWithPath: fileName), extension: url.pathExtension))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: named)
            return named
        } catch {
            return url
        }
    }

    /// Writes `cgImage` as `fileName` (numbered if taken) in `dir`. Captures
    /// taken in the same second render the same name, so the hidden staging
    /// file is unique per call and the final rename retries on a taken name.
    nonisolated static func saveImage(_ cgImage: CGImage, named fileName: String, in dir: String) -> URL? {
        let format = AppPreferences.exportFormat
        let directory = URL(fileURLWithPath: dir, isDirectory: true)
        let fileName = ScreenshotFileNaming.fileName(of: URL(fileURLWithPath: fileName), extension: format.fileExtension)
        let stagingURL = directory.appendingPathComponent(".\(UUID().uuidString).\(format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        guard let destination = CGImageDestinationCreateWithURL(
            stagingURL as CFURL,
            format.utType as CFString,
            1, nil
        ) else { return nil }

        var options: [CFString: Any] = [:]
        if format == .jpeg {
            options[kCGImageDestinationLossyCompressionQuality] = AppPreferences.exportQuality
        }

        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)

        guard CGImageDestinationFinalize(destination) else { return nil }
        // Rename only a complete image. `RENAME_EXCL` fails atomically when the
        // name exists (moveItem checks, then overwrites), so a name taken since
        // `uniqueURL` looked is retried with the next number.
        for _ in 0..<100 {
            let url = ScreenshotFileNaming.uniqueURL(for: fileName, in: directory, separator: "-")
            if renamex_np(stagingURL.path, url.path, UInt32(RENAME_EXCL)) == 0 { return url }
            guard errno == EEXIST else { return nil }
        }
        return nil
    }

    /// Where early builds duplicated the raw image of a saved file. Nothing writes here any more; kept so old captures still resolve.
    nonisolated static func baseImageURL(for url: URL, in library: URL = ScreenshotHistoryStore.applicationSupportDirectory) -> URL {
        let name = url.deletingPathExtension().lastPathComponent
        return library.appendingPathComponent("bases/\(name).base.png", isDirectory: false)
    }

    /// Maps a saved/beautified image back to the untouched capture the editor should load.
    static func resolveRawSource(for url: URL) -> URL {
        let baseURL = baseImageURL(for: url)
        if FileManager.default.fileExists(atPath: baseURL.path) {
            return baseURL
        }
        // Legacy: check alongside the file for old .base.png files
        let legacyDir = url.deletingLastPathComponent()
        let legacyName = url.deletingPathExtension().lastPathComponent
        let legacyURL = legacyDir.appendingPathComponent("\(legacyName).base.png")
        if FileManager.default.fileExists(atPath: legacyURL.path) {
            return legacyURL
        }
        if let record = HistoryStore.shared.records.first(where: { $0.beautifiedPath == url.path }) {
            let rawURL = HistoryStore.shared.urlForRecord(record)
            if FileManager.default.fileExists(atPath: rawURL.path) {
                return rawURL
            }
        }
        return url
    }

}
