import Foundation

extension AppPreferences {
    static let allowsLinkControlKey = "bs_allowsLinkControl"
    static let ocrJoinsLinesKey = "bs_ocrJoinsLines"
    static let ocrLanguagesKey = "bs_ocrLanguages"
    static let historyMaximumAgeDaysKey = "bs_historyMaximumAgeDays"

    /// Links with parameters. Off until the user turns them on, because any web page can open one.
    static var allowsLinkControl: Bool {
        UserDefaults.standard.bool(forKey: allowsLinkControlKey)
    }

    static var textRecognition: ImageTextRecognizer.Options {
        ImageTextRecognizer.Options(languages: languageCodes(UserDefaults.standard.string(forKey: ocrLanguagesKey) ?? ""),
                                    joinsLines: UserDefaults.standard.bool(forKey: ocrJoinsLinesKey))
    }

    /// The stored list, such as `de-DE,en-US`. Empty means that macOS detects the language.
    static func languageCodes(_ stored: String) -> [String] {
        stored.split(separator: ",").map(String.init)
    }

    /// Recent Captures older than this leave the library. 0 keeps them.
    static var historyMaximumAgeDays: Int {
        max(0, UserDefaults.standard.integer(forKey: historyMaximumAgeDaysKey))
    }
}

/// How long captures stay in the library after their last change.
enum HistoryAge: Int, CaseIterable, Identifiable {
    case never = 0
    case day = 1
    case threeDays = 3
    case week = 7
    case month = 30
    case threeMonths = 90

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .never: "Never"
        case .day: "1 day"
        case .threeDays: "3 days"
        case .week: "1 week"
        case .month: "1 month"
        case .threeMonths: "3 months"
        }
    }
}
