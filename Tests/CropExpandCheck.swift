import CoreGraphics

@main
enum CropExpandCheck {
    private static let unit = CropRectEditor.unit
    private static let canvas = CGRect(x: -1, y: -1, width: 3, height: 3)

    static func main() {
        // Without bounds of its own, every edit stays in the picture as it always did.
        precondition(drag(unit, .right, 1.5, 0.5, within: nil) == unit)
        precondition(drag(unit, .topLeft, -1, -1, within: nil) == unit)
        precondition(CropRectEditor.move(CGRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4), by: CGSize(width: 1, height: -1))
            .isClose(to: CGRect(x: 0.6, y: 0, width: 0.4, height: 0.4)))

        precondition(drag(unit, .right, 1.5, 0.5) == CGRect(x: 0, y: 0, width: 1.5, height: 1), "the canvas must grow")
        precondition(drag(unit, .top, 0.5, -0.25) == CGRect(x: 0, y: -0.25, width: 1, height: 1.25))
        precondition(drag(unit, .bottomRight, 9, 9) == CGRect(x: 0, y: 0, width: 2, height: 2), "but only so far")

        for handle in CropHandle.allCases {
            for point in [CGPoint(x: -0.7, y: -0.4), CGPoint(x: 1.8, y: 1.3), CGPoint(x: 5, y: -5), CGPoint(x: 0.4, y: 0.6)] {
                for fromCenter in [false, true] {
                    let free = drag(unit, handle, point.x, point.y, fromCenter: fromCenter)
                    precondition(canvas.insetBy(dx: -1e-9, dy: -1e-9).contains(free), "a frame must stay on the canvas")
                    precondition(free.width >= 0.05 - 1e-9 && free.height >= 0.05 - 1e-9)
                    guard handle.isCorner else { continue }
                    let locked = drag(unit, handle, point.x, point.y, aspect: 1.6, fromCenter: fromCenter)
                    precondition(canvas.insetBy(dx: -1e-9, dy: -1e-9).contains(locked))
                    precondition(abs(locked.width / locked.height - 1.6) < 1e-9, "a locked frame must keep its ratio")
                }
            }
        }

        let centered = drag(unit, .right, 1.25, 0.5, fromCenter: true)
        precondition(centered.isClose(to: CGRect(x: -0.25, y: 0, width: 1.5, height: 1)), "both sides must grow by the same")

        let grown = CGRect(x: -0.5, y: 0, width: 1.5, height: 1)
        precondition(CropRectEditor.move(grown, by: CGSize(width: 9, height: 9), within: unit.union(grown)) == grown)

        let wide = CropRectEditor.applyAspect(to: grown, aspect: 3, within: canvas)
        precondition(wide.isClose(to: CGRect(x: -0.5, y: 0.25, width: 1.5, height: 0.5)))
        precondition(unit.contains(CropRectEditor.applyAspect(to: grown, aspect: 3)))

        print("CropExpandCheck passed: crops inside the picture, larger canvases, ratios, moves")
    }

    private static func drag(
        _ rect: CGRect, _ handle: CropHandle, _ x: CGFloat, _ y: CGFloat,
        aspect: CGFloat? = nil, fromCenter: Bool = false, within bounds: CGRect? = canvas
    ) -> CGRect {
        let point = CGPoint(x: x, y: y)
        guard let bounds else {
            return CropRectEditor.resize(rect, handle: handle, to: point, aspect: aspect, minWidth: 0.05, minHeight: 0.05)
        }
        return CropRectEditor.resize(
            rect, handle: handle, to: point, aspect: aspect, minWidth: 0.05, minHeight: 0.05,
            fromCenter: fromCenter, within: bounds
        )
    }
}

private extension CGRect {
    func isClose(to other: CGRect) -> Bool {
        abs(minX - other.minX) + abs(minY - other.minY) + abs(width - other.width) + abs(height - other.height) < 1e-9
    }
}
