import Foundation

extension AppPreferences {
    static let allowsLinkControlKey = "bs_allowsLinkControl"
    static let ocrJoinsLinesKey = "bs_ocrJoinsLines"
    static let ocrLanguagesKey = "bs_ocrLanguages"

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
}
