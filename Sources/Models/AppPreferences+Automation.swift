import Foundation

extension AppPreferences {
    static let ocrJoinsLinesKey = "bs_ocrJoinsLines"
    static let ocrLanguagesKey = "bs_ocrLanguages"

    static var textRecognition: ImageTextRecognizer.Options {
        ImageTextRecognizer.Options(languages: languageCodes(UserDefaults.standard.string(forKey: ocrLanguagesKey) ?? ""),
                                    joinsLines: UserDefaults.standard.bool(forKey: ocrJoinsLinesKey))
    }

    /// The stored list, such as `de-DE,en-US`. Empty means that macOS detects the language.
    static func languageCodes(_ stored: String) -> [String] {
        stored.split(separator: ",").map(String.init)
    }
}
