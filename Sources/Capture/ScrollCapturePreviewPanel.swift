// Adapted from MacShot (GPLv3); see Resources/Licenses/MacShot.txt.
import Cocoa

/// Floating panel that shows a live preview of the scroll capture as it progresses.
/// Appears to the left or right of the capture region if there's enough space.
/// Grows upward from the selection bottom and scales down at the visible screen edge.
/// A sideways capture shows a strip above or below the region instead.
@MainActor
final class ScrollCapturePreviewPanel: NSPanel {

    private let imageView = NSImageView()
    private let captureRect: NSRect
    private let targetScreen: NSScreen
    private let side: Side?  // which side of the capture rect the preview appears on, if one has room
    static let previewWidth: CGFloat = 200
    static let previewHeight: CGFloat = 120  // of the strip for a sideways capture
    private static let margin: CGFloat = 12
    private let minHeight: CGFloat = 100
    /// Half of the selection border stroke width (2.5pt during scroll capture).
    /// The stroke is centered on the rect edge, so the visible bottom sits this far below minY.
    private let selectionBorderOutset: CGFloat = 1.25

    enum Side { case left, right }

    init(captureRect: NSRect, screen: NSScreen) {
        self.captureRect = captureRect
        self.targetScreen = screen

        // Determine which side has more space
        let spaceLeft = captureRect.minX - screen.visibleFrame.minX
        let spaceRight = screen.visibleFrame.maxX - captureRect.maxX
        let needed = Self.previewWidth + Self.margin * 2

        if spaceRight >= needed {
            side = .right
        } else if spaceLeft >= needed {
            side = .left
        } else {
            side = nil  // not enough space on either side
        }

        // The first preview places the panel
        let frame = NSRect(x: 0, y: 0, width: Self.previewWidth, height: minHeight)

        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        sharingType = .none
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false

        // Just the image with rounded corners, no container chrome
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.layer?.cornerRadius = 6
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.width, .height]
        contentView = container

        imageView.frame = container.bounds
        imageView.autoresizingMask = [.width, .height]
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignTop
        container.addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Update the preview with the latest stitched image. Stays hidden while there is no room for it.
    func updatePreview(image: NSImage, sideways: Bool) {
        imageView.image = image
        let controls = ScrollCaptureSessionPresenter.panelFrame(size: ScrollCaptureSessionView.size,
            selection: captureRect, screenFrame: targetScreen.frame, visibleFrame: targetScreen.visibleFrame,
            topInset: targetScreen.safeAreaInsets.top)
        let strip = sideways ? Self.stripFrame(for: image.size, beside: captureRect, controls: controls,
                                               in: targetScreen.visibleFrame) : nil
        guard let newFrame = strip ?? columnFrame(for: image.size) else {
            orderOut(nil)
            return
        }
        setFrame(newFrame, display: true, animate: false)
        orderFrontRegardless()
    }

    /// Above or below the area, or else beyond the controls. Grows to the right with the image,
    /// and scales down when it reaches the visible screen edge.
    static func stripFrame(for image: CGSize, beside area: CGRect, controls: CGRect, in visible: CGRect) -> CGRect? {
        guard image.width > 0, image.height > 0 else { return nil }
        let room = visible.insetBy(dx: margin, dy: margin)
        let scale = min(1, previewHeight / image.height, room.width / image.width)
        let size = CGSize(width: (image.width * scale).rounded(.down), height: (image.height * scale).rounded(.down))
        let x = max(room.minX, min(area.minX, room.maxX - size.width))
        for neighbour in [area, controls] {
            for y in [neighbour.maxY + margin, neighbour.minY - margin - size.height] {
                let frame = CGRect(x: x, y: y, width: size.width, height: size.height)
                if room.contains(frame), !frame.intersects(area), !frame.intersects(controls) { return frame }
            }
        }
        return nil
    }

    private func columnFrame(for image: CGSize) -> CGRect? {
        guard let side else { return nil }
        let screenFrame = targetScreen.visibleFrame
        let x: CGFloat
        switch side {
        case .right: x = captureRect.maxX + Self.margin
        case .left:  x = captureRect.minX - Self.margin - Self.previewWidth
        }

        // Anchor the bottom of the preview at the bottom of the capture rect,
        // and grow upward. Clamp so it doesn't exceed the screen top.
        let anchorBottom = max(screenFrame.minY + Self.margin, min(captureRect.minY - selectionBorderOutset, screenFrame.maxY - minHeight - 20))
        let ceilingY = screenFrame.maxY - 20  // small margin from screen top
        let availableHeight = max(minHeight, ceilingY - anchorBottom)

        // Desired height based on image aspect ratio
        let imageAspect = image.height / max(1, image.width)
        let contentWidth = Self.previewWidth - 8
        let desiredHeight = contentWidth * imageAspect + 8

        // Clamp to available space — image scales down proportionally inside the view
        let panelHeight = min(desiredHeight, availableHeight)

        // Anchor bottom at capture rect bottom, grow upward
        let panelBottom = anchorBottom + panelHeight <= ceilingY
            ? anchorBottom
            : ceilingY - panelHeight

        return NSRect(x: x, y: panelBottom, width: Self.previewWidth, height: panelHeight)
    }
}
