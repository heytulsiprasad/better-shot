import AppKit
import SwiftUI

/// A HUD that drops down from the top of the active screen showing recent captures
/// as thumbnails, so a capture can be found visually instead of by filename.
@MainActor
@Observable
final class CaptureHistoryOverlay {
    static let shared = CaptureHistoryOverlay()

    private(set) var isVisible = false

    private var panel: HistoryPanel?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var clickMonitor: Any?

    private static let panelHeight: CGFloat = 208

    private init() {}

    func toggle(on screen: NSScreen? = nil) {
        isVisible ? dismiss() : show(on: screen)
    }

    func show(on screen: NSScreen? = nil) {
        dismiss()

        guard let screen = screen ?? NSScreen.underCursor ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let width = screen.frame.width
        let height = Self.panelHeight
        let x = screen.frame.minX
        // visibleFrame.maxY sits below the menu bar, so the HUD tucks under it
        // rather than colliding with it.
        let restY = screen.visibleFrame.maxY - height
        let startY = screen.visibleFrame.maxY

        let panel = HistoryPanel(
            contentRect: NSRect(x: x, y: startY, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CaptureHistoryView(overlay: self))

        self.panel = panel
        isVisible = true

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        // Slide only. Animating alphaValue alongside the frame here leaves the
        // window stuck at alpha 0 on the window server, so the HUD never paints.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(
                NSRect(x: x, y: restY, width: width, height: height),
                display: true
            )
        }

        installDismissMonitors()
    }

    func dismiss() {
        guard let panel else {
            isVisible = false
            return
        }
        removeDismissMonitors()

        // Clear state up front so a second Cmd+Shift+H reopens immediately instead
        // of waiting on the slide-out; the closing panel is retained by the
        // completion handler until it finishes.
        self.panel = nil
        isVisible = false

        var offscreen = panel.frame
        offscreen.origin.y = panel.frame.maxY

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(offscreen, display: true)
        } completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }

    // MARK: - Actions

    /// Brings a capture back as if it had just been taken: on the clipboard and
    /// showing in the preview overlay.
    func restore(_ record: CaptureRecord) {
        let url = HistoryStore.shared.displayURLForRecord(record)
        if record.kind == .screenshot,
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([image])
        }
        let screen = panel?.screen
        dismiss()
        PreviewOverlay.shared.show(url: url, on: screen)
    }

    func openInEditor(_ record: CaptureRecord) {
        let url = HistoryStore.shared.displayURLForRecord(record)
        let screen = panel?.screen
        dismiss()
        if record.kind == .recording {
            VideoEditorWindowController.shared.open(url: url, on: screen)
        } else {
            EditorWindowController.shared.open(url: url, on: screen)
        }
    }

    func revealInFinder(_ record: CaptureRecord) {
        let url = HistoryStore.shared.displayURLForRecord(record)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismiss()
    }

    // MARK: - Dismissal

    private func installDismissMonitors() {
        // Escape closes. A local monitor only fires while this app holds focus, so
        // pair it with a global one for when focus sits elsewhere.
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }  // Escape
            DispatchQueue.main.async { self?.dismiss() }
            return nil
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            DispatchQueue.main.async { self?.dismiss() }
        }

        // Clicking outside closes. Deliberately NOT driven by didResignKey: an
        // accessory app hands key status back to the previously active app on its
        // own, which would tear the HUD down a moment after it opened.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, let panel = self.panel else { return }
                guard !panel.frame.contains(NSEvent.mouseLocation) else { return }
                self.dismiss()
            }
        }
    }

    private func removeDismissMonitors() {
        for monitor in [localKeyMonitor, globalKeyMonitor, clickMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        localKeyMonitor = nil
        globalKeyMonitor = nil
        clickMonitor = nil
    }
}

/// Borderless panels refuse key status by default, which would block Escape.
final class HistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - View

enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case screenshots = "Screenshots"
    case recordings = "Recordings"

    var id: String { rawValue }

    func matches(_ record: CaptureRecord) -> Bool {
        switch self {
        case .all: return true
        case .screenshots: return record.kind == .screenshot
        case .recordings: return record.kind == .recording
        }
    }
}

struct CaptureHistoryView: View {
    let overlay: CaptureHistoryOverlay

    @State private var filter: HistoryFilter = .all

    private var records: [CaptureRecord] {
        HistoryStore.shared.records.filter { filter.matches($0) }
    }

    var body: some View {
        VStack(spacing: 14) {
            filterBar

            if records.isEmpty {
                Spacer()
                Text(filter == .all ? "No captures yet" : "No \(filter.rawValue.lowercased()) yet")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
            } else {
                GeometryReader { geo in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(records) { record in
                                CaptureHistoryCard(record: record, overlay: overlay)
                            }
                        }
                        .padding(.horizontal, 22)
                        // Centres the row while the captures are too few to fill a
                        // full-width HUD, and still scrolls once they overflow.
                        .frame(minWidth: geo.size.width)
                    }
                    .scrollIndicators(.never)
                }
                .padding(.bottom, 18)
            }
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(Color.black.opacity(0.55))
            }
        }
        .clipShape(.rect(bottomLeadingRadius: 18, bottomTrailingRadius: 18))
        .overlay {
            UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(HistoryFilter.allCases) { option in
                let selected = option == filter
                Button {
                    filter = option
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(selected ? Color.accentColor : Color.white.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct CaptureHistoryCard: View {
    let record: CaptureRecord
    let overlay: CaptureHistoryOverlay

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    private static let cardWidth: CGFloat = 176
    private static let cardHeight: CGFloat = 116

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.10))

                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(3)
                } else {
                    ProgressView().controlSize(.small)
                }

                if record.kind == .recording {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white, .black.opacity(0.45))
                }

                if isHovered {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.black.opacity(0.45))
                    restoreButton
                }
            }
            .frame(width: Self.cardWidth, height: Self.cardHeight)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isHovered ? Color.accentColor : Color.white.opacity(0.14),
                                  lineWidth: isHovered ? 2 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if isHovered { deleteButton.padding(5) }
            }

            Text(record.createdAt.formatted(.relative(presentation: .named)))
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.55))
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
            Button("Delete", role: .destructive) { HistoryStore.shared.deleteRecord(record) }
        }
        .task(id: record.id) {
            guard thumbnail == nil else { return }
            thumbnail = await HistoryStore.shared.thumbnail(for: record, maxSize: 360)
        }
        .help(record.filename)
    }

    private var restoreButton: some View {
        Button {
            overlay.restore(record)
        } label: {
            Label("Restore", systemImage: "arrow.uturn.backward")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var deleteButton: some View {
        Button {
            HistoryStore.shared.deleteRecord(record)
        } label: {
            Image(systemName: "xmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.55))
                .font(.system(size: 15))
        }
        .buttonStyle(.plain)
        .help("Delete")
    }
}
