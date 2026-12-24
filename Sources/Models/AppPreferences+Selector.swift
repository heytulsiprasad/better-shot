import Foundation

/// When the region selector shows the enlarged pixels next to the pointer.
enum RegionMagnifier: String, CaseIterable {
    case off, command, always

    var label: String {
        switch self {
        case .off: "Off"
        case .command: "While ⌘ is held"
        case .always: "Always"
        }
    }
}

extension AppPreferences {
    static let regionMagnifierKey = "bs_regionMagnifier"
    static let snapRegionToWindowsKey = "bs_snapRegionToWindows"
    private static let regionRatioKey = "bs_regionRatio"

    static var regionMagnifier: RegionMagnifier {
        UserDefaults.standard.string(forKey: regionMagnifierKey).flatMap(RegionMagnifier.init) ?? .command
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
        for key in [regionMagnifierKey, snapRegionToWindowsKey, regionRatioKey] { UserDefaults.standard.removeObject(forKey: key) }
    }
}
