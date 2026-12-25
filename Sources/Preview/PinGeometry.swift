import CoreGraphics

/// Sizes, steps, and limits of a pinned capture.
nonisolated enum PinGeometry {
    /// At most 400 points on the longer side, never enlarged, and never too small for the controls.
    static func firstSize(of size: CGSize) -> CGSize {
        let scale = min(400 / max(size.width, size.height, 1), 1)
        return CGSize(width: max(size.width * scale, 80), height: max(size.height * scale, 60))
    }

    /// Grows or shrinks a panel from its top-left corner, so scroll-zooming does not walk the window down the screen.
    static func anchoredFrame(_ frame: CGRect, resizedTo newSize: CGSize) -> CGRect {
        CGRect(
            x: frame.minX,
            y: frame.maxY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )
    }

    /// `actual` is the scale that shows every pixel. A large capture may pass the usual limit to reach it.
    static func scale(_ scale: CGFloat, scrolledBy delta: CGFloat, actual: CGFloat) -> CGFloat {
        min(max(scale + delta * 0.05, 0.25), max(4, actual))
    }

    static func opacity(_ opacity: CGFloat, scrolledBy delta: CGFloat) -> CGFloat {
        min(max(opacity + delta * 0.02, 0.2), 1)
    }

    /// How far an arrow key moves a pin on the screen. Nil for every other key.
    static func step(keyCode: UInt16, isLarge: Bool) -> CGVector? {
        let distance: CGFloat = isLarge ? 10 : 1
        return switch keyCode {
        case 123: CGVector(dx: -distance, dy: 0)
        case 124: CGVector(dx: distance, dy: 0)
        case 125: CGVector(dx: 0, dy: -distance)
        case 126: CGVector(dx: 0, dy: distance)
        default: nil
        }
    }
}
