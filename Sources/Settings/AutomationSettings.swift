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

/// Settings > General > Recent Captures: the limit by age, below the limit by count.
struct HistoryAgeSettingRow: View {
    @AppStorage(AppPreferences.historyMaximumAgeDaysKey) private var maximumAge = 0
    @State private var pendingAge: HistoryAge?
    @State private var expiredCount = 0
    @State private var counting: Task<Void, Never>?
    @State private var problem: String?

    var body: some View {
        SettingsDivider()
        SettingRow("Remove captures older than", caption: "Counts from the last change and includes recordings. Files move to the Trash. Saved files stay.") {
            Picker("Remove captures older than", selection: Binding(get: { maximumAge }, set: { choose($0) })) {
                ForEach(HistoryAge.allCases) { age in
                    Text(age.label).tag(age.rawValue)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
        .alert("Remove captures older than \(pendingAge?.label ?? "")?", isPresented: Binding(
            get: { pendingAge != nil },
            set: { if !$0 { pendingAge = nil } }
        ), presenting: pendingAge) { age in
            Button("Remove Older Captures", role: .destructive) { apply(age) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(Self.question(count: expiredCount))
        }
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .settingsRowPadding()
        }
    }

    static func question(count: Int) -> String {
        let now = switch count {
        case 0: "No capture is that old now."
        case 1: "1 capture is that old. It leaves the library now, and its internal files move to the Trash."
        default: "\(count) captures are that old. They leave the library now, and their internal files move to the Trash."
        }
        return now + " Later captures follow at the same age.\n\nYour saved files, files opened from elsewhere, cloud links, and recordings with unsaved edits stay. Nothing moves while an editor is open."
    }

    private func choose(_ days: Int) {
        problem = nil
        counting?.cancel()
        guard let age = HistoryAge(rawValue: days), age != .never else {
            maximumAge = 0
            return
        }
        counting = Task {
            let count = await HistoryStore.shared.expired(after: days).captures.count
            guard !Task.isCancelled else { return }
            expiredCount = count
            pendingAge = age
        }
    }

    private func apply(_ age: HistoryAge) {
        maximumAge = age.rawValue
        Task {
            let failures = await HistoryStore.shared.remove(HistoryStore.shared.expired(after: age.rawValue))
            guard failures > 0 else { return }
            problem = "\(failures) of the captures could not move to the Trash. BetterShot tries again in a few hours."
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
