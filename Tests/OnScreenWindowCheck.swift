import CoreGraphics
import Foundation

/// Which window a click reaches, and how high the menu bar is, from the window server's list.
@main
enum OnScreenWindowCheck {
    static func main() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let second = CGRect(x: 1440, y: -100, width: 1920, height: 1080)
        let menuBar = Int(CGWindowLevelForKey(.mainMenuWindow)), dock = Int(CGWindowLevelForKey(.dockWindow))
        let entries = [
            entry(1, layer: menuBar, second),
            entry(2, layer: menuBar, CGRect(x: 0, y: 0, width: 1440, height: 33)),
            entry(3, layer: dock, display),
            entry(4, CGRect(x: 100, y: 100, width: 300, height: 200), alpha: 0),
            entry(5, layer: 3, CGRect(x: 100, y: 100, width: 50, height: 50), app: "Notes", title: "Palette"),
            entry(6, CGRect(x: 100, y: 100, width: 400, height: 300), app: "Safari", title: "Start Page"),
            entry(7, CGRect(x: 50, y: 50, width: 800, height: 600), app: "Mail", title: nil),
            entry(8, layer: Int(CGWindowLevelForKey(.desktopWindow)), display),
            entry(9, .zero),
        ]
        let windows = entries.compactMap(OnScreenWindow.init(info:))
        precondition(windows.map(\.id) == [1, 2, 3, 5, 6, 7, 8], "Clear and empty windows do not count, got \(windows.map(\.id))")
        precondition(OnScreenWindow(info: [:]) == nil)

        let safari = windows[4]
        precondition(safari.app == "Safari" && safari.title == "Start Page" && safari.ownerPID == 106
                     && safari.bounds == CGRect(x: 100, y: 100, width: 400, height: 300))
        precondition(windows[5].title.isEmpty, "A window without a title has an empty one")

        func clicked(_ x: CGFloat, _ y: CGFloat) -> CGWindowID? {
            OnScreenWindow.clicked(at: CGPoint(x: x, y: y), in: windows)?.id
        }
        precondition(clicked(120, 120) == 5, "The window in front gets the click")
        precondition(clicked(300, 200) == 6 && clicked(700, 500) == 7)
        precondition(clicked(1000, 700) == nil, "The desktop and the Dock's clear overlay are no windows to capture")

        precondition(OnScreenWindow.menuBarHeight(on: display, in: windows) == 33)
        precondition(OnScreenWindow.menuBarHeight(on: second, in: windows) == nil,
                     "A display-sized window at the menu bar's level is no menu bar")
        precondition(OnScreenWindow.menuBarHeight(on: display, in: Array(windows.dropFirst(2))) == nil, "A hidden menu bar has no height")
        print("on-screen windows: titles, clicks from front to back, and the menu bar of each display")
    }

    private static func entry(_ id: Int, layer: Int = 0, _ bounds: CGRect, alpha: Double = 1,
                              app: String = "App", title: String? = "Title") -> [String: Any] {
        var info: [String: Any] = [
            kCGWindowNumber as String: id, kCGWindowOwnerPID as String: 100 + id, kCGWindowLayer as String: layer,
            kCGWindowBounds as String: bounds.dictionaryRepresentation, kCGWindowAlpha as String: alpha,
            kCGWindowOwnerName as String: app,
        ]
        info[kCGWindowName as String] = title
        return info
    }
}
