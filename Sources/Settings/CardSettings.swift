import SwiftUI

/// What closes a preview card, the keys that it answers, and the look of pinned captures.
struct CardSettings: View {
    @AppStorage(AppPreferences.cardKeysKey) private var cardKeys = true
    @AppStorage(AppPreferences.pinRoundedCornersKey) private var pinRoundedCorners = true
    @AppStorage(AppPreferences.pinShadowKey) private var pinShadow = false
    @AppStorage(AppPreferences.pinBorderKey) private var pinBorder = false

    var body: some View {
        SettingsGroup("Close the Card After") {
            ForEach(CardClosing.allCases) { action in
                if action != CardClosing.allCases.first { SettingsDivider() }
                CardClosingToggle(action: action)
            }
        } footer: {
            Text("Hold ⌥ while you click Copy, Save, or Cloud Share to do the opposite once. An upload goes on without its card, and its link still reaches the clipboard.")
        }

        SettingsGroup("Card Keys") {
            SettingToggle("Keys work while the pointer is on a card",
                          caption: "⌘C copy, ⌘S save, ⌘E edit, ⌘U upload, ⌘P pin, ⌘W close, Space Quick Look, ⌘⌫ Trash.",
                          isOn: $cardKeys)
        } footer: {
            Text("Needs the Accessibility permission. Every key goes to the app in front until the pointer moves on a card, and again once you type.")
        }

        SettingsGroup("Pinned Captures") {
            SettingToggle("Rounded corners", isOn: $pinRoundedCorners)
            SettingsDivider()
            SettingToggle("Shadow", isOn: $pinShadow)
            SettingsDivider()
            SettingToggle("Border", isOn: $pinBorder)
        } footer: {
            Text("Scroll on a pin to resize it, and hold ⌥ to change its opacity. Click it, then use the arrow keys to move it by 1 point, or by 10 with ⇧. A middle click closes it. The other actions are in its right-click menu.")
        }
    }
}

private struct CardClosingToggle: View {
    let action: CardClosing
    @AppStorage private var isOn: Bool

    init(action: CardClosing) {
        self.action = action
        _isOn = AppStorage(wrappedValue: action.defaultValue, action.storageKey)
    }

    var body: some View { SettingToggle(action.title, isOn: $isOn) }
}
