import Foundation

/// When the region selector shows a help at the pointer: the magnifier, or clear crosshair lines in place of the faint ones.
enum RegionPointerAid: String, CaseIterable {
    case off, command, always

    var magnifierLabel: String {
        switch self {
        case .off: "Off"
        case .command: "While ⌘ is held"
        case .always: "Always"
        }
    }

    var crosshairLinesLabel: String {
        switch self {
        case .off: "Faint"
        case .command: "Clear while ⌘ is held"
        case .always: "Clear"
        }
    }
}

extension AppPreferences {
    static let regionMagnifierKey = "bs_regionMagnifier"
    static let regionCrosshairLinesKey = "bs_regionCrosshairLines"
    static let snapRegionToWindowsKey = "bs_snapRegionToWindows"
    private static let regionRatioKey = "bs_regionRatio"

    static var regionMagnifier: RegionPointerAid {
        UserDefaults.standard.string(forKey: regionMagnifierKey).flatMap(RegionPointerAid.init) ?? .command
    }

    static var regionCrosshairLines: RegionPointerAid {
        UserDefaults.standard.string(forKey: regionCrosshairLinesKey).flatMap(RegionPointerAid.init) ?? .off
    }

    static var snapRegionToWindows: Bool {
        UserDefaults.standard.bool(forKey: snapRegionToWindowsKey)
    }

    /// The ratio chosen in the selector's size bar. nil leaves areas free.
    static var regionRatio: RegionRatio? {
        get { UserDefaults.standard.string(forKey: regionRatioKey).flatMap { RegionRatio($0) } }
        set { UserDefaults.standard.set(newValue?.text, forKey: regionRatioKey) }
    }

    static func resetRegionSelector() {
        for key in [regionMagnifierKey, regionCrosshairLinesKey, snapRegionToWindowsKey, regionRatioKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
