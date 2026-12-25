import AppKit
import Quartz

/// Quick Look for a card. The shared `QLPreviewPanel` needs an active app, and a card never activates BetterShot.
final class QuickLookPanel: NSPanel {
    private static var current: QuickLookPanel?
    private var url: URL?

    static func isShowing(_ url: URL) -> Bool { current?.url == url }

    static func close(_ url: URL) {
        if isShowing(url) { current?.close() }
    }

    static func show(_ url: URL, info: CaptureInfo?, on screen: NSScreen?) {
        current?.close()
        let preview: QLPreviewView? = QLPreviewView(frame: .zero, style: .normal)
        guard let preview, let screen = screen ?? NSScreen.main else { return }
        let panel = QuickLookPanel(
            contentRect: NSRect(origin: .zero, size: size(for: info, on: screen)),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        let file = RecordingDeliverable.finishedFilm(for: url) ?? url
        panel.url = url
        panel.title = ScreenshotFileActions.captureFileName(for: url, extension: file.pathExtension)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        preview.autostarts = true
        preview.previewItem = file as NSURL
        panel.contentView = preview
        PreviewWindowCaptureExclusion.shared.register(window: panel)
        let frame = panel.frame
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - frame.width / 2, y: screen.visibleFrame.midY - frame.height / 2))
        current = panel
        panel.makeKeyAndOrderFront(nil)
    }

    /// The size of the capture on this screen, as far as it fits.
    private static func size(for info: CaptureInfo?, on screen: NSScreen) -> CGSize {
        let limit = CGSize(width: screen.visibleFrame.width * 0.8, height: screen.visibleFrame.height * 0.8)
        guard let info, info.width > 0, info.height > 0 else {
            return CGSize(width: min(960, limit.width), height: min(600, limit.height))
        }
        let size = CGSize(width: CGFloat(info.width) / screen.backingScaleFactor, height: CGFloat(info.height) / screen.backingScaleFactor)
        let scale = min(1, limit.width / size.width, limit.height / size.height)
        return CGSize(width: max(320, size.width * scale), height: max(240, size.height * scale))
    }

    override func close() {
        super.close()
        if Self.current === self { Self.current = nil }
    }

    /// Space and Escape close it, as in Finder, also while a video would take Space.
    override func sendEvent(_ event: NSEvent) {
        let escape: UInt16 = 53
        guard event.type == .keyDown, event.keyCode == escape || CardKey(event) == .quickLook else { return super.sendEvent(event) }
        if !event.isARepeat { close() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard CardKey(event) == .close else { return super.performKeyEquivalent(with: event) }
        close()
        return true
    }
}
