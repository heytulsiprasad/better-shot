import SwiftUI

/// Settings > General: whether links with parameters may control BetterShot.
struct LinkControlSettingsGroup: View {
    @AppStorage(AppPreferences.allowsLinkControlKey) private var allowsLinkControl = false

    var body: some View {
        SettingsGroup("Automation") {
            SettingToggle("Allow other apps to control BetterShot with links",
                caption: "A bettershot:// link can then take a screenshot, start a recording, or open a file.", isOn: $allowsLinkControl)
        } footer: {
            Text("Any web page can open such a link too, so turn this on only if you use it. Uploads always ask first.")
        }
    }
}

/// Settings > Capture: what text recognition does with line breaks, and which languages it reads.
struct TextRecognitionSettingsGroup: View {
    @AppStorage(AppPreferences.ocrJoinsLinesKey) private var joinsLines = false
    @AppStorage(AppPreferences.ocrLanguagesKey) private var storedLanguages = ""
    @State private var supportedLanguages: [String] = []

    private var languages: [String] { AppPreferences.languageCodes(storedLanguages) }

    var body: some View {
        SettingsGroup("Text Recognition") {
            SettingRow("Line breaks", caption: joinsLines
                ? "Lines that only wrap become one paragraph. Empty lines and lists stay."
                : "Every line stays as you see it.") {
                Picker("Line breaks", selection: $joinsLines) {
                    Text("Keep line breaks").tag(false)
                    Text("Join lines into paragraphs").tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsDivider()
            SettingRow("Language", caption: languages.isEmpty
                ? "macOS detects the language."
                : "Only these languages, in the order you chose them.") {
                Menu(languageSummary) {
                    Toggle("Automatic", isOn: Binding(get: { languages.isEmpty }, set: { _ in storedLanguages = "" }))
                    Divider()
                    ForEach(supportedLanguages, id: \.self) { code in
                        Toggle(Self.name(of: code), isOn: Binding(
                            get: { languages.contains(code) },
                            set: { isOn in
                                storedLanguages = (languages.filter { $0 != code } + (isOn ? [code] : [])).joined(separator: ",")
                            }
                        ))
                    }
                }
                .fixedSize()
                .accessibilityLabel("Recognition language, \(languageSummary)")
            }
        }
        .onAppear { supportedLanguages = ImageTextRecognizer.supportedLanguages.sorted { Self.name(of: $0) < Self.name(of: $1) } }
    }

    private var languageSummary: String {
        switch languages.count {
        case 0: "Automatic"
        case 1: Self.name(of: languages[0])
        default: "\(languages.count) languages"
        }
    }

    private static func name(of code: String) -> String {
        Locale(identifier: "en_US").localizedString(forIdentifier: code) ?? code
    }
}

extension AppPreferences {
    static func resetTextRecognition() {
        for key in [ocrJoinsLinesKey, ocrLanguagesKey] { UserDefaults.standard.removeObject(forKey: key) }
    }
}
