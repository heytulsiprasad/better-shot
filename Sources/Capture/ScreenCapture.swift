import AppKit
import CoreGraphics
import CryptoKit
import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
@Observable
final class ScreenCapture {
    static let shared = ScreenCapture()

    private(set) var isCapturing = false

    /// What belongs to a window capture besides its picture.
    struct WindowDetails {
        /// Nil keeps the look for new captures.
        var look: BeautifierConfig?
        var subject: ScreenshotFileNaming.Subject?
    }
    /// Checks set it, because nobody clicks a window for them.
    var windowDetails: WindowDetails?

    private init() {}

    // MARK: - Fullscreen 

    func captureFullscreen(on screen: NSScreen? = nil, includesCursor: Bool = false) async throws -> URL? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }

        try? await Task.sleep(for: .milliseconds(200))

        let tempPath = makeTempPath()
        var args = ["-x", "-t", "png"] + (includesCursor ? ["-C"] : [])
        // Without -D, screencapture always grabs the main display, regardless
        // of which one is actually active -- so on a multi-monitor setup a
        // capture triggered with the mouse on a secondary screen would
        // silently save the wrong display's content while the preview card
        // still showed up on the right one. Resolve the same screen the
        // caller already picked (or fall back to the same follow-mouse /
        // pinned-display resolution the preview card uses) and target it
        // explicitly.
        let targetDisplayID = screen.flatMap(ActiveDisplayResolver.displayID(for:))
            ?? ActiveDisplayResolver.screenForScreenshotCapture().flatMap(ActiveDisplayResolver.displayID(for:))
        if let targetDisplayID, let index = ActiveDisplayResolver.screencaptureDisplayIndex(for: targetDisplayID) {
            args.append(contentsOf: ["-D", String(index)])
        } else {
            // Falling through here means screencapture grabs the main
            // display regardless of which one was actually active -- the
            // exact silent-wrong-display bug this whole fix exists to
            // prevent. Only expected to happen in a narrow race (e.g. the
            // target display disconnected between resolution and the sleep
            // above), but it should be diagnosable if it does.
            print("BetterShot: could not resolve target display for -D; screencapture will fall back to the main display")
        }
        args.append(tempPath)

        let strip = BetterShotPreferences.trimFullscreenMenuBar ? targetDisplayID.flatMap(Self.topStrip(of:)) : nil
        let success = try await runScreencapture(args, output: tempPath)
        guard success, FileManager.default.fileExists(atPath: tempPath) else { return nil }
        let url = URL(fileURLWithPath: tempPath)
        guard let strip else { return url }
        return await Self.rewriting(url) { image in
            CapturePixels.withoutTop(Int((strip.share * CGFloat(image.height)).rounded()), of: image, onlyIfBlack: strip.isBlack)
        }
    }

    /// The part of a display's height that holds the menu bar. While that is hidden, a display with a notch
    /// can still have a black strip beside it.
    private static func topStrip(of display: CGDirectDisplayID) -> (share: CGFloat, isBlack: Bool)? {
        let bounds = CGDisplayBounds(display), screen = ActiveDisplayResolver.screen(for: display)
        if let menuBar = OnScreenWindow.menuBarHeight(on: bounds, in: OnScreenWindow.all()) {
            // A zoomed window starts a point below the menu bar, and the gap between them goes too.
            let gapEnd = screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0
            return (max(menuBar, gapEnd) / bounds.height, false)
        }
        let notch = screen?.safeAreaInsets.top ?? 0
        return notch > 0 ? (notch / bounds.height, true) : nil
    }

    // MARK: - Region

    /// Uses the native macOS selector when enabled, else BetterShot's, over a frozen frame when that setting is on.
    func captureRegion() async throws -> URL? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }

        if AppPreferences.nativeRegionSelector {
            return try await interactiveShot(window: false, includeShadow: false)
        }

        var frozenFrames = AppPreferences.freezeScreenDuringRegionCapture
            ? try await FrozenScreenCapture.capture(showsCursor: AppPreferences.includesPointer) : [:]
        switch await RegionSelectionOverlay().selectRegion(frozenFrames: frozenFrames) {
        case .cancelled:
            return nil
        case .window:
            frozenFrames.removeAll()
            return try await windowShot()
        case .region(let selection):
            if !frozenFrames.isEmpty {
                guard let frame = frozenFrames[selection.displayID], frame.pointsRect == CGDisplayBounds(selection.displayID) else {
                    throw NSError(domain: "BetterShot.FrozenScreenCapture", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "The selected display changed during capture. Try capturing again."
                    ])
                }
                frozenFrames.removeAll()
                let url = URL(fileURLWithPath: makeTempPath())
                try await Task.detached(priority: .userInitiated) {
                    try frame.writePNG(in: selection.pointsRect, to: url)
                }.value
                return url
            }
            return try await regionShot(selection.pointsRect)
        }
    }

    /// Captures a known area straight away, no selection overlay. `area` is in global AppKit points.
    func captureArea(_ area: CGRect, includesCursor: Bool = false) async throws -> URL? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }
        let pointsRect = RegionGeometry.pointsRect(global: area, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height)
        return try await regionShot(pointsRect, includesCursor: includesCursor)
    }

    private func regionShot(_ pointsRect: CGRect, includesCursor: Bool = false) async throws -> URL? {
        try? await Task.sleep(for: .milliseconds(80))
        let tempPath = makeTempPath()
        let region = RegionGeometry.screencaptureArgument(pointsRect)
        let cursor = includesCursor ? ["-C"] : []
        let success = try await runScreencapture(["-R", region, "-x", "-t", "png"] + cursor + [tempPath], output: tempPath)
        guard success, FileManager.default.fileExists(atPath: tempPath) else { return nil }
        return URL(fileURLWithPath: tempPath)
    }

    // MARK: - Window

    func captureWindow() async throws -> URL? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }
        return try await windowShot()
    }

    /// The details of the window capture that just returned, or nil after any other capture. They are handed
    /// out once.
    func takeWindowDetails() -> WindowDetails? {
        defer { windowDetails = nil }
        return windowDetails
    }

    /// macOS's window picker, with the shadow and the background from Settings.
    private func windowShot() async throws -> URL? {
        let background = AppPreferences.windowBackground
        let keepsShadow = BetterShotPreferences.captureWindowShadow
        var hasShadow = keepsShadow || background == .wallpaper
        let picker = Task { await Self.lastClick() }
        defer { picker.cancel() }
        guard var url = try await interactiveShot(window: true, includeShadow: hasShadow) else { return nil }
        picker.cancel()
        let click = await picker.value
        let point = click?.location ?? CGEvent(source: nil)?.location ?? .zero
        let window = OnScreenWindow.clicked(at: point, in: OnScreenWindow.all())

        let defaultLook = AppPreferences.defaultBeautifierConfig
        let hasNoBackground = click?.isShiftHeld == true || background == .none
        var look = defaultLook
        if hasNoBackground {
            look.style = .none
            if hasShadow, !keepsShadow, let window, let plain = try? await shot(ofWindow: window.id) {
                try? FileManager.default.removeItem(at: url)
                url = plain
                hasShadow = false
            }
        } else if background == .wallpaper, let wallpaper = await Self.wallpaperFile(at: point) {
            look.style = .wallpaper(WallpaperSource(path: wallpaper.path))
            look.alignment = .center
            look.aspectRatio = .auto
        }
        if hasShadow {
            // The picture has the window's own corners and shadow already.
            look.cornerRadius = 0
            look.shadowStrength = 0
            if look.style != .none { url = await Self.rewriting(url, CapturePixels.withEvenMargins) }
        }
        windowDetails = WindowDetails(
            look: look == defaultLook && !hasNoBackground ? nil : look,
            subject: window.map {
                .init(app: NSRunningApplication(processIdentifier: $0.ownerPID)?.localizedName ?? $0.app, window: $0.title)
            })
        return url
    }

    private func shot(ofWindow id: CGWindowID) async throws -> URL? {
        let tempPath = makeTempPath()
        let success = try await runScreencapture(["-x", "-o", "-t", "png", "-l", String(id), tempPath], output: tempPath)
        guard success, FileManager.default.fileExists(atPath: tempPath) else { return nil }
        return URL(fileURLWithPath: tempPath)
    }

    /// The last click until this task is cancelled. The picker is another process and tells neither where it was
    /// clicked nor which key was held. This reads only how many clicks there were, and watches no events.
    private static func lastClick() async -> (location: CGPoint, isShiftHeld: Bool)? {
        func clicks() -> UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown) }
        var count = clicks()
        var click: (location: CGPoint, isShiftHeld: Bool)?
        while true {
            let isLastLook = Task.isCancelled
            if clicks() != count {
                count = clicks()
                click = (CGEvent(source: nil)?.location ?? .zero,
                         CGEventSource.flagsState(.combinedSessionState).contains(.maskShift))
            }
            if isLastLook { return click }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A picture of the wallpaper behind `point`, in a file that the editor can go on using as a background.
    // ponytail: one file for each different picture, so a moving wallpaper leaves one per capture; delete
    // them along with their captures if that ever takes much space.
    private static func wallpaperFile(at point: CGPoint) async -> URL? {
        let screen = NSScreen.screens.first {
            ActiveDisplayResolver.displayID(for: $0).map(CGDisplayBounds)?.contains(point) == true
        } ?? NSScreen.main
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let screen, let picture = await DesktopCover.wallpaper(of: screen, in: content) else { return nil }
        let folder = ScreenshotHistoryStore.applicationSupportDirectory.appendingPathComponent("Wallpapers", isDirectory: true)
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let scratch = ScreenshotFileNaming.scratchURL("Desktop", extension: "jpg")
            defer { try? FileManager.default.removeItem(at: scratch) }
            do {
                try ImageFileWriter.write(picture, to: scratch, as: .jpeg, quality: 0.9)
                let digest = SHA256.hash(data: try Data(contentsOf: scratch))
                let name = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
                let file = folder.appendingPathComponent("Desktop-\(name).jpg")
                if !FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: scratch, to: file)
                }
                return file
            } catch {
                return nil
            }
        }.value
    }

    /// The capture with changed pixels, or the capture as it is when `change` has nothing to do or fails.
    private nonisolated static func rewriting(_ url: URL, _ change: @escaping @Sendable (CGImage) -> CGImage?) async -> URL {
        await Task.detached(priority: .userInitiated) { () -> URL in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let changed = change(image) else { return url }
            let output = ScreenshotFileNaming.scratchURL("Capture", extension: "png")
            do {
                try ImageFileWriter.write(changed, to: output, as: .png, quality: 1, dpi: ImageFileWriter.dpi(of: source))
                try? FileManager.default.removeItem(at: url)
                return output
            } catch {
                try? FileManager.default.removeItem(at: output)
                return url
            }
        }.value
    }

    private func interactiveShot(window: Bool, includeShadow: Bool) async throws -> URL? {
        let tempPath = makeTempPath()
        var arguments = ["-i", "-x", "-t", "png"]
        if window { arguments.append("-w") }
        if !includeShadow { arguments.append("-o") }
        arguments.append(tempPath)
        let success = try await runScreencapture(arguments, output: tempPath)
        guard success, FileManager.default.fileExists(atPath: tempPath) else { return nil }
        return URL(fileURLWithPath: tempPath)
    }

    // MARK: - OCR Region

    /// Reads the text in `area`, which is in global AppKit points, or else in an area that the user selects.
    func captureAndOCR(in area: CGRect? = nil, options: ImageTextRecognizer.Options, onRecognizing: () -> Void = {}) async throws -> String? {
        guard !isCapturing else { return nil }
        isCapturing = true
        defer { isCapturing = false }
        let shot = if let area {
            try await regionShot(RegionGeometry.pointsRect(global: area, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height))
        } else {
            try await interactiveShot(window: false, includeShadow: false)
        }
        guard let url = shot else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }
        onRecognizing()
        return try await ImageTextRecognizer.recognizeContent(at: url, options: options)
    }

    // MARK: - Sound

    func playShutterSound() {
        guard AppPreferences.playSound else { return }
        NSSound(contentsOf: AppPreferences.shutterSoundURL, byReference: true)?.play()
    }

    // MARK: - Helpers

    private func makeTempPath() -> String {
        ScreenshotFileNaming.scratchURL("Capture", extension: "png").path
    }

    private func runScreencapture(_ arguments: [String], output: String) async throws -> Bool {
        switch try await ScreencaptureRunner.run(arguments, output: output) {
        case .saved: true
        case let .exited(status, diagnostic): try Self.validateCommandResult(status: status, diagnostic: diagnostic)
        }
    }

    /// Interactive cancellation has no diagnostic; actual failures must reach the user.
    nonisolated static func validateCommandResult(status: Int32, diagnostic: String) throws -> Bool {
        if status == 0 { return true }
        let message = diagnostic.trimmingCharacters(in: .whitespacesAndNewlines)
        if status == 1 && message.isEmpty { return false }
        throw NSError(domain: "BetterShot.ScreenCapture", code: Int(status), userInfo: [
            NSLocalizedDescriptionKey: "\(message.isEmpty ? "macOS could not create the screenshot." : message) Try again. If this continues, quit and reopen BetterShot and check Screen & System Audio Recording permission in System Settings."
        ])
    }

}
