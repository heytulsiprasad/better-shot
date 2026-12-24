import CoreGraphics
import Foundation

/// A visible window as the window server lists it. Titles come only with Screen Recording permission.
nonisolated struct OnScreenWindow: Equatable, Sendable {
    let id: CGWindowID
    let ownerPID: pid_t
    let app: String
    let title: String
    let layer: Int
    /// Points from the upper left corner of the main display.
    let bounds: CGRect

    /// From front to back.
    static func all() -> [OnScreenWindow] {
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap(OnScreenWindow.init(info:))
    }

    /// Nil for an entry that nobody can see.
    init?(info: [String: Any]) {
        func number(_ key: CFString) -> NSNumber? { info[key as String] as? NSNumber }
        guard let id = number(kCGWindowNumber)?.uint32Value,
              let ownerPID = number(kCGWindowOwnerPID)?.int32Value,
              let layer = number(kCGWindowLayer)?.intValue,
              let frame = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: frame as CFDictionary), !bounds.isEmpty,
              number(kCGWindowAlpha)?.doubleValue ?? 1 > 0 else { return nil }
        self.id = id
        self.ownerPID = ownerPID
        self.layer = layer
        self.bounds = bounds
        app = info[kCGWindowOwnerName as String] as? String ?? ""
        title = info[kCGWindowName as String] as? String ?? ""
    }

    /// The window that a click at `point` reaches. The Dock and what lies above it are left out, because
    /// they keep clear windows over the whole display.
    static func clicked(at point: CGPoint, in windows: [OnScreenWindow]) -> OnScreenWindow? {
        windows.first { (0..<Int(CGWindowLevelForKey(.dockWindow))).contains($0.layer) && $0.bounds.contains(point) }
    }

    /// The height of the menu bar that `display` shows now, or nil while it is hidden. The limit keeps out
    /// overlays of other apps that share the menu bar's level.
    static func menuBarHeight(on display: CGRect, in windows: [OnScreenWindow]) -> CGFloat? {
        windows.first {
            $0.layer == Int(CGWindowLevelForKey(.mainMenuWindow)) && $0.bounds.origin == display.origin
                && $0.bounds.width == display.width && $0.bounds.height < 64
        }?.bounds.height
    }
}
