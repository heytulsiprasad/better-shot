import Foundation

/// The card actions that can close the card when they are done.
enum CardClosing: String, CaseIterable, Identifiable {
    case copy, save, upload, drag

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var storageKey: String { "bs_closeCardAfter\(title)" }
    var defaultValue: Bool { self == .copy || self == .save }
}

/// Preview cards and pinned captures.
extension AppPreferences {
    static let cardKeysKey = "bs_cardKeys"

    /// Lets the card under the pointer answer ⌘C, Space, and the other card keys. On unless turned off.
    static var cardKeys: Bool {
        UserDefaults.standard.object(forKey: cardKeysKey) as? Bool ?? true
    }

    static func closesCard(after action: CardClosing) -> Bool {
        UserDefaults.standard.object(forKey: action.storageKey) as? Bool ?? action.defaultValue
    }

    static let pinRoundedCornersKey = "bs_pinRoundedCorners"
    static let pinShadowKey = "bs_pinShadow"
    static let pinBorderKey = "bs_pinBorder"

    static var pinShadow: Bool { UserDefaults.standard.bool(forKey: pinShadowKey) }

    static func resetCardSettings() {
        for key in [cardKeysKey, pinRoundedCornersKey, pinShadowKey, pinBorderKey] + CardClosing.allCases.map(\.storageKey) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
