import CoreGraphics

@main
enum PinnedResizeCheck {
    static func main() {
        let start = CGRect(x: 300, y: 500, width: 400, height: 250)

        let zoomedIn = PinGeometry.anchoredFrame(start, resizedTo: CGSize(width: 600, height: 375))
        precondition(zoomedIn.maxY == start.maxY, "zooming in must keep the top edge put, not push the window up")
        precondition(zoomedIn.minX == start.minX, "the left edge stays put too")
        precondition(zoomedIn.size == CGSize(width: 600, height: 375), "the requested size must be applied")

        let zoomedOut = PinGeometry.anchoredFrame(start, resizedTo: CGSize(width: 200, height: 125))
        precondition(zoomedOut.maxY == start.maxY, "zooming out must keep the top edge put, not drop the window down")
        precondition(zoomedOut.minX == start.minX, "the left edge stays put on the way out too")

        precondition(
            PinGeometry.anchoredFrame(start, resizedTo: start.size) == start,
            "a no-op zoom must not move the window at all"
        )

        var walked = start
        for _ in 0..<40 {
            walked = PinGeometry.anchoredFrame(walked, resizedTo: CGSize(width: walked.width * 1.05, height: walked.height * 1.05))
        }
        for _ in 0..<40 {
            walked = PinGeometry.anchoredFrame(walked, resizedTo: CGSize(width: walked.width / 1.05, height: walked.height / 1.05))
        }
        precondition(abs(walked.maxY - start.maxY) < 0.001, "scrolling in and back out must leave the window where it started, not drifting off screen")

        let onScreenTop = CGRect(x: 0, y: 0, width: 400, height: 250)
        let grown = PinGeometry.anchoredFrame(onScreenTop, resizedTo: CGSize(width: 800, height: 500))
        precondition(grown.origin.y == -250, "growing from the origin extends downward, which is what anchoring the top means")

        precondition(PinGeometry.firstSize(of: CGSize(width: 1600, height: 1000)) == CGSize(width: 400, height: 250))
        precondition(PinGeometry.firstSize(of: CGSize(width: 1000, height: 1600)) == CGSize(width: 250, height: 400))
        precondition(PinGeometry.firstSize(of: CGSize(width: 300, height: 200)) == CGSize(width: 300, height: 200), "a small capture is not enlarged")
        precondition(PinGeometry.firstSize(of: CGSize(width: 4000, height: 20)) == CGSize(width: 400, height: 60), "the controls need some room")

        precondition(PinGeometry.scale(1, scrolledBy: 2, actual: 2) == 1.1)
        precondition(PinGeometry.scale(1, scrolledBy: -100, actual: 2) == 0.25)
        precondition(PinGeometry.scale(3.9, scrolledBy: 10, actual: 2) == 4)
        precondition(PinGeometry.scale(8, scrolledBy: 1, actual: 9) == 8.05, "a pin at its actual size must not jump back when it is scrolled")

        precondition(PinGeometry.opacity(1, scrolledBy: 5) == 1)
        precondition(abs(PinGeometry.opacity(1, scrolledBy: -10) - 0.8) < 0.0001)
        precondition(PinGeometry.opacity(0.3, scrolledBy: -50) == 0.2, "a pin never fades out completely")

        let arrows = [123: CGVector(dx: -1, dy: 0), 124: CGVector(dx: 1, dy: 0), 125: CGVector(dx: 0, dy: -1), 126: CGVector(dx: 0, dy: 1)]
        for (key, step) in arrows {
            precondition(PinGeometry.step(keyCode: UInt16(key), isLarge: false) == step)
            precondition(PinGeometry.step(keyCode: UInt16(key), isLarge: true) == CGVector(dx: step.dx * 10, dy: step.dy * 10))
        }
        precondition(PinGeometry.step(keyCode: 49, isLarge: false) == nil, "only the arrow keys move a pin")

        print("PinnedResizeCheck: scroll-zoom keeps the top-left corner, and size, opacity, and arrow steps stay in their limits")
    }
}
