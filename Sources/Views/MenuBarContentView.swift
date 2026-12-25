import SwiftUI

// MARK: - Panel Root (Arrow + Body)

struct MenuBarPanelView: View {
    var dismissPopover: @MainActor () -> Void
    @State private var isVisible = false

    private static let arrowHeight: CGFloat = 9

    var body: some View {
        MenuBarContentView(dismissPopover: dismissPopover)
            .padding(.top, Self.arrowHeight)
            .glassSurface(in: MenuBarPanelShape(arrowHeight: Self.arrowHeight), depth: .raised)
            .scaleEffect(isVisible ? 1 : 0.94, anchor: .top)
            .opacity(isVisible ? 1 : 0)
            .blur(radius: isVisible ? 0 : 4)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .onAppear {
                withAnimation(RecordingMotion.showHideSpring) {
                    isVisible = true
                }
            }
    }
}

// MARK: - Panel Shape

/// One continuous outline for the arrow and the body: two adjacent shapes would show a seam where their strokes meet.
private struct MenuBarPanelShape: Shape {
    var arrowHeight: CGFloat
    var arrowWidth: CGFloat = 22
    var cornerRadius: CGFloat = 12
    var tipRadius: CGFloat = 2.5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let top = rect.minY + arrowHeight
        let r = cornerRadius
        let half = arrowWidth / 2

        path.move(to: CGPoint(x: rect.minX + r, y: top))
        path.addLine(to: CGPoint(x: rect.midX - half, y: top))
        path.addLine(to: CGPoint(x: rect.midX - tipRadius, y: rect.minY + tipRadius))
        path.addQuadCurve(
            to: CGPoint(x: rect.midX + tipRadius, y: rect.minY + tipRadius),
            control: CGPoint(x: rect.midX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.midX + half, y: top))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: top))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: top + r), radius: r,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: top + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: top + r), radius: r,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}

// MARK: - Panel Content

struct MenuBarContentView: View {
    var dismissPopover: @MainActor () -> Void
    @State private var recorder = ScreenRecordingManager.shared

    private var isRecording: Bool { recorder.state == .recording || recorder.state == .paused }

    var body: some View {
        VStack(spacing: 10) {
            if isRecording {
                recordingControls

                TrayDivider()
            }

            captureGrid

            utilityStack

            deckAndPins

            TrayDivider()

            footerGrid

            versionLabel
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 296)
        // The panel keeps the size it opened with.
        .onChange(of: isRecording) { dismissPopover() }
    }

    // MARK: - Running Recording

    private var recordingControls: some View {
        let isPaused = recorder.state == .paused
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isPaused ? "pause.fill" : "record.circle.fill")
                    .foregroundStyle(isPaused ? Color.secondary : .red)
                    .frame(width: 16)
                Text(isPaused ? "Recording paused" : "Recording")
                Spacer(minLength: 2)
                Text(recorder.formattedElapsedTime).monospacedDigit()
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .accessibilityElement(children: .combine)

            LazyVGrid(columns: Self.columns, spacing: 6) {
                TrayGridButton(title: "Stop", icon: "stop.fill", action: .stopRecording) {
                    dismissAndControl(.stopRecording)
                }

                TrayGridButton(title: isPaused ? "Resume" : "Pause", icon: isPaused ? "play.circle" : "pause.circle", action: .pauseRecording) {
                    dismissAndControl(.pauseRecording)
                }

                TrayGridButton(title: "Restart", icon: "arrow.counterclockwise", action: .restartRecording) {
                    dismissAndControl(.restartRecording)
                }

                TrayGridButton(title: "Discard", icon: "trash", action: .discardRecording) {
                    dismissAndControl(.discardRecording)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording controls")
    }

    // MARK: - Capture Grid

    private static let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
    ]

    private var captureGrid: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: Self.columns, spacing: 6) {
                TrayGridButton(title: "Region", icon: "rectangle.dashed", action: .region) {
                    dismissAndRun(.region)
                }

                TrayGridButton(title: "Screen", icon: "desktopcomputer", action: .fullscreen) {
                    dismissAndRun(.fullscreen)
                }

                TrayGridButton(title: "Window", icon: "macwindow", action: .window) {
                    dismissAndRun(.window)
                }

                TrayGridButton(title: "Record", icon: "record.circle", action: .recordingOptions) {
                    dismissPopover()
                    RecordingBarPresenter.shared.showPicker(recordingOptions: true)
                }
            }

            TrayGridButton(title: "Scrolling Capture", icon: "rectangle.expand.vertical", action: .scrollCapture) {
                dismissAndRun(.scrollCapture)
            }
            .accessibilityIdentifier("scrollCaptureStart")
        }
    }

    // MARK: - Utility Grid

    private var utilityStack: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: Self.columns, spacing: 6) {
                TrayGridButton(title: "OCR", icon: "doc.text.viewfinder", action: .ocr) {
                    dismissAndRun(.ocr)
                }

                TrayGridButton(title: "Pick Color", icon: "eyedropper", action: .colorPicker) {
                    dismissAndRun(.colorPicker)
                }
            }

            TrayGridButton(title: "Recognize Text in Image\u{2026}", icon: "text.viewfinder", action: .ocrFile) {
                let screen = originScreen
                dismissPopover()
                Task { await FileTextRecognition.chooseFiles(on: screen) }
            }
            .help("Images and PDF documents. You can also drop a PDF on the menu bar icon, or an image while you hold Option.")

            TrayGridButton(title: "History", icon: "clock.arrow.circlepath", action: .history) {
                let screen = originScreen
                dismissPopover()
                DispatchQueue.main.async { CaptureHistoryOverlay.shared.toggle(on: screen) }
            }

            TrayFullWidthButton(title: "Media Gallery", icon: "photo.on.rectangle") {
                let screen = originScreen
                dismissPopover()
                DispatchQueue.main.async { MediaGalleryWindowController.shared.open(on: screen) }
            }

            TrayGridButton(title: "Open Video…", icon: "video.badge.plus", action: .openVideo) {
                dismissPopover()
                DispatchQueue.main.async { RecordingImport.chooseMovie() }
            }

            TrayGridButton(title: DesktopCover.shared.isShown(for: .user) ? "Show Desktop Icons" : "Hide Desktop Icons",
                           icon: DesktopCover.shared.isShown(for: .user) ? "eye" : "eye.slash", action: .toggleDesktopIcons) {
                dismissPopover()
                Task { await ShortcutService.shared.performGlobal(.toggleDesktopIcons) }
            }
        }
    }

    // MARK: - Capture Deck and Pins

    @ViewBuilder
    private var deckAndPins: some View {
        let deck = PreviewOverlay.shared, pins = PinnedScreenshotController.shared
        if deck.isHidden || pins.hasPinnedWindows {
            VStack(spacing: 6) {
                if deck.isHidden {
                    TrayFullWidthButton(title: "Show Capture Deck", icon: "rectangle.stack") {
                        dismissPopover()
                        deck.toggleVisibility()
                    }
                }

                if pins.hasPinnedWindows {
                    TrayFullWidthButton(title: pins.isHidden ? "Show All Pins" : "Hide All Pins", icon: pins.isHidden ? "eye" : "eye.slash") {
                        pins.toggleHidden()
                        dismissPopover()
                    }

                    if pins.hasLockedPins {
                        TrayFullWidthButton(title: "Unlock Pins", icon: "lock.open") {
                            pins.unlockAll()
                            dismissPopover()
                        }
                    }

                    TrayFullWidthButton(title: "Unpin All Windows", icon: "pin.slash") {
                        pins.unpinAll()
                        dismissPopover()
                    }
                }
            }
        }
    }

    // MARK: - Footer

    private var footerGrid: some View {
        LazyVGrid(columns: Self.columns, spacing: 6) {
            TrayGridButton(title: "Settings", icon: "gearshape") {
                openSettings()
            }

            TrayGridButton(title: "Quit", icon: "power") {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    // MARK: - Version

    private var versionLabel: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let update = AppUpdater.shared.latestAvailableVersion

        return HStack(spacing: 5) {
            Text("Version \(version)")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            if let update {
                Text("\u{00B7}")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Text("\(update) available in Settings")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tint)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions

    private var originScreen: NSScreen? {
        MenuBarPopoverController.shared.originScreen
    }

    private func dismissAndRun(_ action: ShortcutService.Action) {
        let screen = ActiveDisplayResolver.screenForScreenshotCapture() ?? originScreen
        dismissPopover()
        Task { @MainActor in
            await CaptureOrchestrator.shared.performCapture(action, on: screen)
        }
    }

    private func dismissAndControl(_ action: ShortcutService.Action) {
        dismissPopover()
        Task { await ShortcutService.shared.performGlobal(action) }
    }

    private func openSettings() {
        let screen = originScreen
        dismissPopover()
        SettingsWindowController.shared.open(on: screen)
    }

}

// MARK: - Grid Button

struct TrayGridButton: View {
    let title: String
    let icon: String
    var action: ShortcutService.Action? = nil
    let perform: () -> Void

    @State private var isHovered = false

    private var shortcut: ShortcutService.Shortcut? {
        action.flatMap { ShortcutService.shared.effectiveShortcut(for: $0) }
    }

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                // Without a spacer and its second gap, Pick Color and its shortcut fit into half of the menu.
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let shortcut {
                    Text(shortcut.displayString)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(TrayButtonBackground(isHovered: isHovered))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TrayButtonStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(shortcut?.accessibilityDescription ?? "")
    }
}

private struct TrayButtonBackground: View {
    let isHovered: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(isHovered ? 0.14 : 0.06))
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private struct TrayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - Full Width Button

private struct TrayFullWidthButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12, weight: .medium))

                Spacer()
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(TrayButtonBackground(isHovered: isHovered))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TrayButtonStyle())
        .onHover { isHovered = $0 }
    }
}

// MARK: - Divider

private struct TrayDivider: View {
    var body: some View {
        Divider()
            .opacity(0.6)
    }
}
