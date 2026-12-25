import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Carries out the links that `CaptureURLCommand` has checked. They work only after the user has turned on
/// "Allow other apps to control BetterShot with links", because any web page can open one.
enum LinkCommands {
    static func run(_ url: URL, on screen: NSScreen?) async {
        // First of all: a refused link may not even make BetterShot look at a file.
        guard AppPreferences.allowsLinkControl else {
            refuse("Links may not control BetterShot. You can allow it in Settings \u{203A} General.", on: screen)
            return
        }
        let screens = NSScreen.screens
        let command: CaptureURLCommand
        do {
            command = try CaptureURLCommand(url: url, displays: screens.map(\.frame), settingsPages: SettingsSection.allCases.map(\.rawValue))
        } catch {
            refuse((error as? CaptureURLCommand.Problem)?.message ?? error.localizedDescription, on: screen)
            return
        }
        var screen = command.display.map { screens[$0] } ?? screen
        if command.name == .previous, let area = AppPreferences.lastRegionRect {
            guard let home = screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(area) }),
                  command.display == nil || home == screen else {
                refuse("The last area is not on \(command.display.map { "display \($0 + 1)" } ?? "a display any more").", on: screen)
                return
            }
            screen = home
        }
        switch command.name {
        case .region, .fullscreen, .window, .previous, .scroll, .ocr:
            await capture(captureRequest(for: command, on: screen), file: command.file)
        case .record:
            await record(command.area, on: command.display == nil ? nil : screen)
        case .stopRecording:
            await ShortcutService.shared.performGlobal(.stopRecording)
        case .pauseRecording:
            await ShortcutService.shared.performGlobal(.pauseRecording)
        case .pin:
            for file in await files(for: command) { await OpenedFile.pin(file, on: screen) }
        case .annotate, .open:
            for file in await files(for: command) { await OpenedFile.open(file) }
        case .annotateClipboard:
            await ShortcutService.shared.performGlobal(.editClipboard)
        case .history:
            await ShortcutService.shared.performGlobal(.history)
        case .restore:
            await ShortcutService.shared.performGlobal(.restoreLastCapture)
        case .settings:
            SettingsWindowController.shared.open(on: screen, section: command.settingsPage.flatMap(SettingsSection.init(rawValue:)))
        case .showDesktopIcons, .hideDesktopIcons, .toggleDesktopIcons:
            // The icons are hidden while the cover is shown.
            let isCovered = DesktopCover.shared.isShown(for: .user)
            guard command.name != (isCovered ? .hideDesktopIcons : .showDesktopIcons) else { return }
            if isCovered {
                DesktopCover.shared.hide(for: .user)
            } else if ScreenCapturePermission.isReadyToCapture() {
                await DesktopCover.shared.show(for: .user)
            }
        }
    }

    /// The file that the link names, or else what the person picks.
    private static func files(for command: CaptureURLCommand) async -> [URL] {
        if let file = command.file { return [file] }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = switch command.name {
        case .annotate: [.image]
        case .pin: [.image, .movie]
        default: [.image, .movie, AnnotationProjectFile.contentType]
        }
        panel.allowsMultipleSelection = true
        panel.message = command.name == .pin ? "Choose what to pin on your screen." : "Choose what to open in BetterShot."
        NSApp.activate(ignoringOtherApps: true)
        return await panel.begin() == .OK ? panel.urls : []
    }

    /// The link as a request for the one capture path. What it leaves out follows Settings, except that
    /// nothing is uploaded without a question.
    static func captureRequest(for command: CaptureURLCommand, on screen: NSScreen?) -> CaptureRequest {
        let action: ShortcutService.Action = switch command.name {
        case .fullscreen: .fullscreen
        case .window: .window
        case .previous: .previousRegion
        case .scroll: .scrollCapture
        case .ocr: command.keepsLineBreaks == false ? .ocrSingleLine : .ocr
        default: .region
        }
        var recognition = AppPreferences.textRecognition
        if command.keepsLineBreaks == true { recognition.joinsLines = false }
        return CaptureRequest(
            action: action, screen: screen,
            area: command.name == .previous ? AppPreferences.lastRegionRect : command.area,
            delay: command.delay, includesCursor: command.includesCursor,
            afterCapture: command.actions.map { Set($0.compactMap { AfterCaptureAction(rawValue: $0.rawValue) }) },
            confirmsUpload: true, textRecognition: recognition, autoScrolls: command.autoScrolls)
    }

    private static func capture(_ request: CaptureRequest, file: URL?) async {
        if let file {
            await FileTextRecognition.recognize([file], action: request.action, options: request.textRecognition, on: request.screen)
        } else if request.action == .previousRegion, request.area == nil {
            await ShortcutService.shared.performGlobal(.previousRegion) // Says that there is no such area.
        } else {
            await CaptureOrchestrator.shared.performCapture(request)
        }
    }

    private static func record(_ area: CGRect?, on screen: NSScreen?) async {
        guard !ScreenRecordingManager.shared.isActive, !CaptureCountdownPresenter.shared.isRunning else {
            refuse("A recording is already running or about to start.", on: screen)
            return
        }
        guard let screen, let displayID = ActiveDisplayResolver.displayID(for: screen) else {
            RecordingBarPresenter.shared.showPicker()
            return
        }
        await RecordingBarPresenter.shared.hidePickerForCapture()
        await RecordingSourceCatalog.shared.refresh()
        guard let display = RecordingSourceCatalog.shared.displays.first(where: { $0.displayID == displayID }) else {
            refuse(RecordingSourceCatalog.shared.errorMessage ?? "macOS does not offer this display for recording.", on: screen)
            return
        }
        guard let area else {
            RecordingCaptureEntry.recordFullscreen(display)
            return
        }
        await CaptureCountdownPresenter.shared.runIfNeeded(seconds: BetterShotPreferences.recordingStartDelaySeconds, displayID: displayID)
        ScreenRecordingManager.shared.startRecording(source: ScreenRecordingSource(kind: .area(display: display, rect: area)))
    }

    private static func refuse(_ problem: String, on screen: NSScreen?) {
        ToastWindow.shared.show(isError: true, title: "Link refused", message: problem, systemIcon: "link", duration: 5, on: screen)
    }

    // MARK: - Uploads

    /// A web page could otherwise send the user's screen away, so the person sees the picture and decides. Without that
    /// answer no upload starts, because the Retry button of a failed one asks nothing.
    static func allowsUpload(of url: URL, on screen: NSScreen? = nil) -> Bool {
        let problem = R2CredentialStore.shared.snapshot().shareBlocker
            ?? (ScreenshotImageLoader.imageSize(at: url) == nil ? "BetterShot can’t show you the picture that the link wants to upload." : nil)
        guard let problem else { return UploadQuestion.ask(uploadQuestion(for: url)) == .alertSecondButtonReturn }
        ToastWindow.shared.show(isError: true, title: "Nothing was uploaded", message: problem, systemIcon: "icloud.slash",
            duration: 5, on: screen)
        return false
    }

    static func uploadQuestion(for url: URL) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Upload this screenshot?"
        alert.informativeText = "A link asked BetterShot to put it in your cloud storage. Anyone who gets the address can see the picture."
        if let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 {
            let scale = min(1, 320 / image.size.width, 200 / image.size.height)
            let picture = NSImageView(image: image)
            picture.imageScaling = .scaleProportionallyUpOrDown
            picture.frame.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            picture.setAccessibilityLabel("The screenshot to upload")
            alert.accessoryView = picture
        }
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Upload")
        return alert
    }
}
