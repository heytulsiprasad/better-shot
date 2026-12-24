import AppKit
import SwiftUI

/// Drops down from the top of the active screen and shows the capture history as thumbnails,
/// so a capture can be found by how it looks instead of by its file name.
@MainActor
final class CaptureHistoryOverlay {
    static let shared = CaptureHistoryOverlay()
    static let height: CGFloat = 208

    private var panel: HistoryPanel?
    private var monitors: [Any] = []

    private init() {}

    func toggle(on screen: NSScreen? = nil) {
        if panel == nil { show(on: screen) } else { dismiss() }
    }

    private func show(on screen: NSScreen?) {
        guard let screen = screen ?? ActiveDisplayResolver.activeScreen(preferPointer: true) else { return }

        // The visible frame ends below the menu bar, so the panel tucks under it.
        var frame = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY, width: screen.frame.width, height: Self.height)
        let panel = HistoryPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CaptureHistoryView(overlay: self))
        PreviewWindowCaptureExclusion.shared.register(window: panel)
        self.panel = panel

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        // Slide only. Animating alphaValue alongside the frame leaves the window stuck at
        // alpha 0 on the window server, so the panel never paints.
        frame.origin.y -= Self.height
        slide(panel, to: frame, duration: 0.2)
        installDismissMonitors()
    }

    func dismiss() {
        guard let panel else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        // Clear state first, so the shortcut can reopen the panel while this one still slides out.
        self.panel = nil
        slide(panel, to: panel.frame.offsetBy(dx: 0, dy: Self.height), duration: 0.16) { panel.orderOut(nil) }
    }

    private func slide(_ panel: NSPanel, to frame: NSRect, duration: TimeInterval, completion: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: {
            MainActor.assumeIsolated { completion() }
        }
    }

    // MARK: - Actions

    /// Brings a capture back as if it had just been taken: on the clipboard and in the preview deck.
    func restore(_ record: CaptureRecord) {
        withFile(of: record) { url, screen in
            if record.kind == .screenshot { try? ScreenshotFileActions.copyImageToClipboard(from: url) }
            PreviewOverlay.shared.show(url: url, on: screen, automaticallyDismiss: false)
        }
    }

    func openInEditor(_ record: CaptureRecord) {
        withFile(of: record) { url, _ in PreviewPanelPresenter.shared.openEditor(for: url) }
    }

    func revealInFinder(_ record: CaptureRecord) {
        withFile(of: record) { url, _ in NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    /// Moves the original, the saved copy, and the edit files to the Trash, the way Media Gallery does.
    func moveToTrash(_ record: CaptureRecord) {
        let items = MediaGalleryItem.collect(history: HistoryStore.shared, edits: ScreenshotHistoryStore.shared.items,
                                             projects: RecordingProjectStore.shared.projects)
        do {
            try items.first { $0.captureIDs.contains(record.id) }?.deleteLocal()
        } catch {
            ToastWindow.shared.show(isError: true, title: "Couldn’t move to Trash", message: error.localizedDescription,
                systemIcon: "exclamationmark.triangle", on: panel?.screen)
        }
    }

    private func withFile(of record: CaptureRecord, perform action: (URL, NSScreen?) -> Void) {
        let url = HistoryStore.shared.displayURLForRecord(record)
        let screen = panel?.screen
        dismiss()
        guard FileManager.default.fileExists(atPath: url.path) else {
            ToastWindow.shared.show(isError: true, title: "Capture unavailable", message: "This file has been moved or deleted.",
                systemIcon: "exclamationmark.triangle", on: screen)
            return
        }
        action(url, screen)
    }

    // MARK: - Dismissal

    private func installDismissMonitors() {
        let escape: UInt16 = 53
        // A local monitor only sees keys while BetterShot has the focus, so a global one covers the rest.
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == escape else { return event }
                DispatchQueue.main.async { self?.dismiss() }
                return nil
            },
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == escape else { return }
                DispatchQueue.main.async { self?.dismiss() }
            },
            // Not driven by didResignKey: macOS hands the key status of an accessory app back to
            // the previous app on its own, which would close the panel a moment after it opened.
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                DispatchQueue.main.async { self?.dismiss() }
            },
        ].compactMap { $0 }
    }
}

/// Borderless panels refuse key status by default, which would block Escape.
private final class HistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - View

private enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case screenshots = "Screenshots"
    case recordings = "Recordings"

    var id: Self { self }

    var kind: CaptureKind? {
        switch self {
        case .all: nil
        case .screenshots: .screenshot
        case .recordings: .recording
        }
    }
}

struct CaptureHistoryView: View {
    let overlay: CaptureHistoryOverlay

    @State private var filter = HistoryFilter.all

    private var records: [CaptureRecord] {
        // A shared capture stays in history for its link after its files are gone; there is nothing to show for it here.
        HistoryStore.shared.records.filter { record in
            (filter.kind == nil || record.kind == filter.kind)
                && (record.shareURL == nil || FileManager.default.fileExists(atPath: HistoryStore.shared.urlForRecord(record).path))
        }
    }

    var body: some View {
        let records = records
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(HistoryFilter.allCases, content: filterButton)
            }

            if records.isEmpty {
                Text(filter == .all ? "No captures yet" : "No \(filter.rawValue.lowercased()) yet")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(records) { CaptureHistoryCard(record: $0, overlay: overlay) }
                        }
                        .padding(.horizontal, 22)
                        // Centers a short row; a longer one scrolls.
                        .frame(minWidth: geometry.size.width)
                    }
                    .scrollIndicators(.never)
                }
                .padding(.bottom, 18)
            }
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.55))
        .background(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.1)) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capture history")
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
    }

    private func filterButton(_ option: HistoryFilter) -> some View {
        let selected = option == filter
        return Button { filter = option } label: {
            Text(option.rawValue)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(selected ? Color.accentColor : .white.opacity(0.08), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CaptureHistoryCard: View {
    let record: CaptureRecord
    let overlay: CaptureHistoryOverlay

    @State private var thumbnail: NSImage?
    @State private var isUnreadable = false
    @State private var isHovered = false

    private static let thumbnails: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    var body: some View {
        VStack(spacing: 7) {
            artwork
                .frame(width: 176, height: 116)
                .background(.white.opacity(0.1))
                .overlay {
                    if isHovered {
                        Color.black.opacity(0.45)
                        Button { overlay.restore(record) } label: {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .help("Copy it and show it in the preview deck again")
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isHovered {
                        Button("Move to Trash", systemImage: "xmark.circle.fill") { overlay.moveToTrash(record) }
                            .labelStyle(.iconOnly)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.55))
                            .font(.system(size: 15))
                            .padding(5)
                            .help("Move to Trash")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .clipShape(.rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isHovered ? Color.accentColor : .white.opacity(0.14), lineWidth: isHovered ? 2 : 1)
                }

            Text(record.createdAt.formatted(.relative(presentation: .named)))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { overlay.openInEditor(record) }
        .contextMenu {
            Button("Restore") { overlay.restore(record) }
            Button("Open in Editor") { overlay.openInEditor(record) }
            Button("Reveal in Finder") { overlay.revealInFinder(record) }
            Divider()
            Button("Move to Trash", role: .destructive) { overlay.moveToTrash(record) }
        }
        .help(record.displayName)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(record.displayName)
        .accessibilityValue(record.createdAt.formatted(.relative(presentation: .named)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { overlay.openInEditor(record) }
        .accessibilityAction(named: "Restore") { overlay.restore(record) }
        .accessibilityAction(named: "Move to Trash") { overlay.moveToTrash(record) }
        .task(id: record.id) { await loadThumbnail() }
    }

    @ViewBuilder private var artwork: some View {
        ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().padding(3)
            } else if isUnreadable {
                Image(systemName: record.kind == .recording ? "video" : "photo").font(.system(size: 24)).foregroundStyle(.white.opacity(0.5))
            } else {
                ProgressView().controlSize(.small)
            }
            if record.kind == .recording {
                Image(systemName: "play.circle.fill").font(.system(size: 22)).foregroundStyle(.white, .black.opacity(0.45))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Decodes off the main actor: a screenful of originals would otherwise stall the slide and the shortcut.
    private func loadThumbnail() async {
        let source = HistoryStore.shared.thumbnailSource(for: record)
        let modified = try? source.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(record.id) \(modified?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        if let cached = Self.thumbnails.object(forKey: key) {
            thumbnail = cached
            return
        }
        let decoded = await Task.detached(priority: .userInitiated) {
            HistoryStore.decodeThumbnail(source, maxSize: 360)
        }.value
        if let decoded { Self.thumbnails.setObject(decoded, forKey: key) }
        guard !Task.isCancelled else { return }
        thumbnail = decoded
        isUnreadable = decoded == nil
    }
}
