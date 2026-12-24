import CoreGraphics

@main
enum RegionDragCheck {
    static let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    static let area = CGRect(x: 100, y: 100, width: 200, height: 100)

    static func main() {
        checkHandles()
        checkNewAreas()
        checkKeys()
        checkRatio()
        checkSnapping()
        checkArrowKeys()
        checkTypedSizes()
        checkPlacement()
        checkEveryKeyOrder()
        print("RegionDragCheck passed")
    }

    static func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    static func dragged(_ handle: RegionHandle, by dx: CGFloat, _ dy: CGFloat, ratio: CGFloat? = nil,
                        keys: Set<RegionDrag.Key> = []) -> CGRect {
        let start = handle.point(in: area)
        var drag = RegionDrag(handle, of: area, from: start, within: screen, ratio: ratio, keys: keys)
        drag.move(to: at(start.x + dx, start.y + dy))
        return drag.rect
    }

    static func checkHandles() {
        precondition(dragged(.right, by: 50, 300) == CGRect(x: 100, y: 100, width: 250, height: 100), "an edge handle moves only its own edge")
        precondition(dragged(.topLeft, by: -10, 20) == CGRect(x: 90, y: 100, width: 210, height: 120))
        precondition(dragged(.left, by: 250, 0) == CGRect(x: 300, y: 100, width: 50, height: 100), "dragging past the opposite edge flips instead of going negative")
        precondition(dragged(.bottomLeft, by: -500, -500) == CGRect(x: 0, y: 0, width: 300, height: 200), "resize clamps to the screen")
        precondition(dragged(.move, by: 900, -10) == CGRect(x: 800, y: 90, width: 200, height: 100), "move keeps the size and stays on screen")
        precondition(dragged(.right, by: 0, 0) == area, "a click on a handle changes nothing")
    }

    static func checkNewAreas() {
        var drag = RegionDrag(nil, of: nil, from: at(100.4, 200.6), within: screen)
        drag.move(to: at(300.2, 99.7))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 200, height: 101) && drag.hasArea, "areas are in whole points")
        drag.move(to: at(1200, -50))
        precondition(drag.rect == CGRect(x: 100, y: 0, width: 900, height: 201), "a new area ends at the display edge")
        var click = RegionDrag(nil, of: nil, from: at(500, 500), within: screen)
        click.move(to: at(502, 503))
        precondition(!click.hasArea, "a few points are a click")
    }

    static func checkKeys() {
        // Space moves the area, stops at the display edge, and hands back without a jump.
        var drag = RegionDrag(nil, of: nil, from: at(100, 100), within: screen)
        drag.move(to: at(300, 200))
        drag.press([.space])
        drag.move(to: at(350, 170))
        precondition(drag.rect == CGRect(x: 150, y: 70, width: 200, height: 100))
        drag.move(to: at(350, 20))
        precondition(drag.rect == CGRect(x: 150, y: 0, width: 200, height: 100), "Space cannot push the area off the display")
        drag.press([])
        precondition(drag.rect == CGRect(x: 150, y: 0, width: 200, height: 100), "letting go of Space keeps the area")
        drag.move(to: at(360, 25))
        precondition(drag.rect == CGRect(x: 150, y: 0, width: 210, height: 105), "after Space the corner goes on from where it is")

        // ⇧ keeps to the axis that moved most since it went down.
        drag = RegionDrag(nil, of: nil, from: at(100, 100), within: screen)
        drag.move(to: at(300, 200))
        drag.press([.shift])
        drag.move(to: at(310, 240))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 200, height: 140))
        drag.move(to: at(360, 240))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 260, height: 100), "the longer way since ⇧ went down decides")
        drag.press([])
        drag.move(to: at(361, 241))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 261, height: 101), "letting go of ⇧ must not jump to the pointer")
        drag = RegionDrag(nil, of: nil, from: at(100, 100), within: screen, keys: [.shift])
        drag.move(to: at(300, 200))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 200, height: 100), "⇧ from the start still draws an area")
        precondition(dragged(.topRight, by: 40, 10, keys: [.shift]) == CGRect(x: 100, y: 100, width: 240, height: 100))

        // ⌥ grows the area from where the drag began, as far as the nearer display edge.
        drag = RegionDrag(nil, of: nil, from: at(400, 400), within: screen, keys: [.option])
        drag.move(to: at(500, 450))
        precondition(drag.rect == CGRect(x: 300, y: 350, width: 200, height: 100))
        drag.press([])
        precondition(drag.rect == CGRect(x: 300, y: 350, width: 200, height: 100), "letting go of ⌥ keeps the area")
        drag.move(to: at(510, 450))
        precondition(drag.rect == CGRect(x: 300, y: 350, width: 210, height: 100), "without ⌥ only the dragged corner moves")
        drag.press([.option])
        precondition(drag.rect == CGRect(x: 290, y: 350, width: 220, height: 100), "⌥ goes back to the same middle")
        drag.move(to: at(950, 450))
        precondition(drag.rect == CGRect(x: 0, y: 350, width: 800, height: 100), "both sides stop at the nearer edge")
        precondition(dragged(.right, by: 30, 0, keys: [.option]) == CGRect(x: 70, y: 100, width: 260, height: 100), "a handle grows the area from its middle")
        drag = RegionDrag(.right, of: area, from: at(300, 150), within: screen)
        drag.move(to: at(120, 150))
        drag.press([.option])
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 20, height: 100), "past the middle the area grows from its new middle")
        drag.move(to: at(130, 150))
        precondition(drag.rect == CGRect(x: 90, y: 100, width: 40, height: 100))

        // Together: Space carries the middle along, and ⇧ keeps the move straight.
        drag = RegionDrag(nil, of: nil, from: at(400, 400), within: screen, keys: [.option])
        drag.move(to: at(500, 450))
        drag.press([.option, .space, .shift])
        drag.move(to: at(560, 470))
        precondition(drag.rect == CGRect(x: 360, y: 350, width: 200, height: 100))
        drag.press([.option])
        drag.move(to: at(570, 470))
        precondition(drag.rect == CGRect(x: 350, y: 350, width: 220, height: 100), "⌥ grows from the middle that Space moved")
    }

    static func checkRatio() {
        let wide: CGFloat = 16.0 / 9
        var drag = RegionDrag(nil, of: nil, from: at(100, 700), within: screen, ratio: wide)
        drag.move(to: at(420, 690))
        precondition(drag.rect == CGRect(x: 100, y: 520, width: 320, height: 180), "the longer side leads")
        drag.move(to: at(110, 520))
        precondition(drag.rect == CGRect(x: 100, y: 520, width: 320, height: 180), "the height leads when it is longer")
        drag.move(to: at(1000, 0))
        precondition(drag.rect == CGRect(x: 100, y: 194, width: 900, height: 506), "the ratio holds at the display edge")
        precondition(dragged(.right, by: 160, 0, ratio: 2) == CGRect(x: 100, y: 60, width: 360, height: 180), "an edge handle keeps the middle of the other side")
        precondition(dragged(.top, by: 0, 100, ratio: 1) == CGRect(x: 100, y: 100, width: 200, height: 200))
        precondition(dragged(.top, by: 0, 500, ratio: 1) == CGRect(x: 0, y: 100, width: 600, height: 600), "and stays on the display")
        precondition(dragged(.topRight, by: 50, 0, ratio: 2, keys: [.option]) == CGRect(x: 50, y: 75, width: 300, height: 150))

        precondition(RegionRatio(width: 1280, height: 720)?.text == "16:9" && RegionRatio("16:9") == RegionRatio(width: 32, height: 18))
        precondition(RegionRatio("9:16")!.value == 0.5625 && RegionRatio.presets.count == 5)
        precondition(RegionRatio(width: 637, height: 411)!.title == "1.55:1" && RegionRatio(width: 640, height: 400)!.title == "8:5")
        for text in ["", "free", "16", "0:9", "16:0", "-4:3", "4:3:2"] { precondition(RegionRatio(text) == nil, text) }
    }

    static func checkSnapping() {
        let front = CGRect(x: 200, y: 200, width: 300, height: 300)
        let hidden = CGRect(x: 210, y: 210, width: 100, height: 100)
        let beyond = CGRect(x: 700, y: -100, width: 600, height: 300)
        let snapping = RegionSnapping(bounds: screen, windows: [front, hidden, beyond])
        precondition(snapping.windows == [front, CGRect(x: 700, y: 0, width: 300, height: 200)], "hidden windows and hidden parts do not count")

        func drawn(from start: CGPoint, to end: CGPoint, ratio: CGFloat? = nil, keys: Set<RegionDrag.Key> = []) -> CGRect {
            var drag = RegionDrag(nil, of: nil, from: start, within: screen, ratio: ratio, snapping: snapping, keys: keys)
            drag.move(to: end)
            return drag.rect
        }
        precondition(drawn(from: at(196, 503), to: at(505, 196)) == front, "both corners snap to the window, also from just outside it")
        precondition(drawn(from: at(196, 503), to: at(505, 196), keys: [.command]) == CGRect(x: 196, y: 196, width: 309, height: 307), "⌘ turns snapping off")
        precondition(drawn(from: at(50, 600), to: at(203, 700)) == CGRect(x: 50, y: 600, width: 153, height: 100), "a window beside the area has no line there")
        precondition(drawn(from: at(600, 700), to: at(996, 797)) == CGRect(x: 600, y: 700, width: 400, height: 100), "the display edges count too")
        precondition(drawn(from: at(200, 300), to: at(205, 400)) == CGRect(x: 200, y: 300, width: 5, height: 100), "an edge never snaps onto the opposite one")
        precondition(drawn(from: at(100, 400), to: at(196, 300), ratio: 1) == CGRect(x: 100, y: 300, width: 100, height: 100), "with a ratio the nearer edge snaps and the other follows")

        var drag = RegionDrag(nil, of: nil, from: at(203, 497), within: screen, snapping: snapping)
        drag.move(to: at(204, 498))
        precondition(!drag.hasArea, "a click near a window corner stays a click")
        drag = RegionDrag(nil, of: nil, from: at(100, 300), within: screen, snapping: snapping)
        drag.move(to: at(197, 350))
        precondition(drag.rect.maxX == 200)
        drag.press([.command])
        precondition(drag.rect.maxX == 197)
        drag.press([])
        precondition(drag.rect.maxX == 200)
        drag.press([.space])
        drag.move(to: at(190, 350))
        precondition(drag.rect == CGRect(x: 93, y: 300, width: 100, height: 50), "a move does not snap")
        drag.press([])
        precondition(drag.rect == CGRect(x: 93, y: 300, width: 100, height: 50))
        drag = RegionDrag(.topRight, of: CGRect(x: 100, y: 100, width: 97, height: 97), from: at(197, 197), within: screen,
                          snapping: snapping, keys: [.shift])
        drag.move(to: at(296, 200))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 196, height: 97), "the axis that ⇧ holds does not snap")
    }

    static func checkArrowKeys() {
        // A step in a drag moves the corner, and the mouse goes on from there.
        let window = RegionSnapping(bounds: screen, windows: [CGRect(x: 300, y: 0, width: 200, height: 800)])
        var drag = RegionDrag(nil, of: nil, from: at(100, 100), within: screen, snapping: window)
        drag.move(to: at(303, 200))
        precondition(drag.rect.width == 200)
        drag.nudge(dx: 1, dy: 0, pointer: at(304, 200))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 201, height: 100), "a step leaves the line at once")
        drag.move(to: at(305, 200))
        precondition(drag.rect.width == 202, "a small tremble does not snap back")
        drag.move(to: at(320, 200))
        drag.move(to: at(305, 200))
        precondition(drag.rect.width == 200, "a real move snaps again")

        drag = RegionDrag(nil, of: nil, from: at(100, 100), within: screen)
        drag.move(to: at(300, 200))
        drag.press([.shift])
        drag.nudge(dx: 0, dy: 10, pointer: at(300, 210))
        drag.nudge(dx: 10, dy: 0, pointer: at(310, 210))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 210, height: 110), "⇧ makes big steps in both directions")
        drag.press([.space])
        drag.nudge(dx: -1, dy: 0, pointer: at(309, 210))
        precondition(drag.rect == CGRect(x: 99, y: 100, width: 210, height: 110), "with Space the area takes the step")

        drag = RegionDrag(nil, of: nil, from: at(100, 100), within: screen, ratio: 1)
        drag.move(to: at(300, 300))
        drag.nudge(dx: -1, dy: 0, pointer: at(299, 300))
        precondition(drag.rect == CGRect(x: 100, y: 100, width: 199, height: 199), "a step also shrinks an area with a ratio")
        drag = RegionDrag(nil, of: nil, from: at(900, 700), within: screen)
        drag.move(to: at(999, 799))
        drag.nudge(dx: 1, dy: 0, pointer: at(999, 799))
        drag.nudge(dx: 1, dy: 0, pointer: at(999, 799))
        precondition(drag.rect.maxX == 1000, "the corner reaches the edge that the pointer cannot")

        precondition(RegionGeometry.nudged(at(10, 10), dx: 1, dy: -10, within: screen) == at(11, 1))
        precondition(RegionGeometry.nudged(at(995, 795), dx: 10, dy: 10, within: screen) == at(999, 800), "the pointer stays on its display")
    }

    static func checkTypedSizes() {
        func typed(_ width: CGFloat, _ height: CGFloat, leads: RegionAxis = .x, ratio: CGFloat? = nil) -> CGRect {
            RegionGeometry.resized(area, to: CGSize(width: width, height: height), leads: leads, ratio: ratio, within: screen)
        }
        precondition(typed(320.4, 150) == CGRect(x: 100, y: 50, width: 320, height: 150), "the upper left corner stays, in whole points")
        precondition(typed(5000, 5000) == CGRect(x: 100, y: 0, width: 900, height: 200), "a typed size ends at the display edge")
        precondition(typed(0, -4) == CGRect(x: 100, y: 199, width: 1, height: 1))
        precondition(typed(300, 100, ratio: 2) == CGRect(x: 100, y: 50, width: 300, height: 150), "with a ratio the other side follows")
        precondition(typed(200, 50, leads: .y, ratio: 2) == CGRect(x: 100, y: 150, width: 100, height: 50))
        precondition(typed(900, 100, ratio: 2) == CGRect(x: 100, y: 0, width: 400, height: 200))
        let full = CGRect(x: 0, y: 0, width: 1600, height: 900)
        precondition(RegionGeometry.resized(full, to: full.size, leads: .x, ratio: 16.0 / 9, within: full) == full, "a full display keeps its own ratio")
    }

    static func checkPlacement() {
        let panel = CGSize(width: 140, height: 160)
        for x in stride(from: 0, through: screen.width, by: 20) {
            for y in stride(from: 0, through: screen.height, by: 20) {
                let frame = RegionGeometry.frame(of: panel, beside: at(x, y), gap: 20, within: screen)
                precondition(screen.contains(frame) && !frame.insetBy(dx: -19, dy: -19).contains(at(x, y)), "the magnifier stays on screen and off the pointer")
            }
        }
        precondition(RegionGeometry.frame(of: panel, beside: at(500, 400), gap: 20, within: screen).origin == at(520, 220))

        let bar = CGSize(width: 300, height: 60)
        func place(_ area: CGRect) -> CGRect { RegionGeometry.frame(of: bar, for: area, gap: 8, within: screen) }
        precondition(place(CGRect(x: 400, y: 300, width: 200, height: 100)) == CGRect(x: 350, y: 232, width: 300, height: 60), "below the area")
        precondition(place(CGRect(x: 0, y: 40, width: 200, height: 100)) == CGRect(x: 8, y: 148, width: 300, height: 60), "above when there is no room below")
        precondition(place(screen) == CGRect(x: 350, y: 8, width: 300, height: 60), "inside when the area fills the display")
        precondition(place(CGRect(x: 900, y: 300, width: 100, height: 100)).maxX == 992)
    }

    /// Any order of keys, steps, and moves keeps a whole area on the display, and only ⌥ going down may change it by itself.
    static func checkEveryKeyOrder() {
        var seed: UInt64 = 42
        func next(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(limit))
        }
        let all: [RegionDrag.Key] = [.space, .shift, .option]
        let snapping = RegionSnapping(bounds: screen, windows: [CGRect(x: 300, y: 250, width: 400, height: 300)])
        for round in 0..<3000 {
            let handle = RegionHandle.allCases[next(9)]
            let ratio: CGFloat? = [nil, 1, 16.0 / 9, 9.0 / 16][next(4)]
            var point = at(CGFloat(next(1001)), CGFloat(next(801)))
            var drag = RegionDrag(round.isMultiple(of: 2) ? nil : handle, of: area, from: point, within: screen,
                                  ratio: ratio, snapping: round.isMultiple(of: 3) ? snapping : nil)
            var keys: Set<RegionDrag.Key> = []
            for _ in 0..<12 {
                let before = drag.rect
                switch next(3) {
                case 0:
                    point = at(CGFloat(next(10010)) / 10, CGFloat(next(8010)) / 10)
                    drag.move(to: point)
                case 1:
                    let key = all[next(3)]
                    keys.formSymmetricDifference([key])
                    drag.press(keys)
                    precondition(key == .option && keys.contains(.option) || drag.rect == before, "a key must not make the area jump")
                default:
                    let (dx, dy): (CGFloat, CGFloat) = [(1, 0), (-1, 0), (0, 10), (0, -10)][next(4)]
                    point = RegionGeometry.nudged(point, dx: dx, dy: dy, within: screen)
                    drag.nudge(dx: dx, dy: dy, pointer: point)
                }
                let rect = drag.rect
                precondition(screen.contains(rect) || rect.isEmpty, "\(rect) leaves the display")
                precondition([rect.minX, rect.minY, rect.width, rect.height].allSatisfy { $0 == $0.rounded() }, "\(rect) is not whole")
            }
        }
    }
}
