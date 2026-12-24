import CoreGraphics

@main
enum RegionGeometryCheck {
    static func main() {
        let secondScreen = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        let local = CGRect(x: 100, y: 50, width: 300, height: 200)
        let global = RegionGeometry.globalRect(local: local, screenFrame: secondScreen)
        precondition(global == CGRect(x: 1540, y: -150, width: 300, height: 200))
        precondition(RegionGeometry.localRect(global: global, screenFrame: secondScreen) == local, "global and local must round-trip")

        let points = RegionGeometry.pointsRect(global: CGRect(x: 10, y: 20, width: 100, height: 50), primaryHeight: 900)
        precondition(points == CGRect(x: 10, y: 830, width: 100, height: 50), "top-left flip must use the rect's top edge")

        precondition(RegionGeometry.screencaptureArgument(CGRect(x: 10.4, y: 830.6, width: 100, height: 50)) == "10,831,100,50")

        let sel = CGRect(x: 100, y: 100, width: 200, height: 100)
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        precondition(RegionAdjustment.handle(at: CGPoint(x: 303, y: 197), in: sel) == .topRight, "near a corner picks that corner")
        precondition(RegionAdjustment.handle(at: CGPoint(x: 200, y: 101), in: sel) == .bottom, "near an edge midpoint picks that edge")
        precondition(RegionAdjustment.handle(at: CGPoint(x: 150, y: 150), in: sel) == .move, "inside picks move")
        precondition(RegionAdjustment.handle(at: CGPoint(x: 50, y: 50), in: sel) == nil, "outside picks nothing")

        precondition(RegionAdjustment.moved(sel, by: CGSize(width: 900, height: -10), within: screen) == CGRect(x: 800, y: 90, width: 200, height: 100), "move keeps the size and stays on screen")
        print("RegionGeometryCheck passed")
    }
}
