import Foundation

extension AppPreferences {
    static let savedColorsKey = "bs_savedColors"
    static let savedColorsLimit = 16

    /// The colors that the user keeps for all drawing tools, in the order they were added.
    static var savedColors: [AnnotationSwatch] {
        get { savedColors(in: UserDefaults.standard.data(forKey: savedColorsKey) ?? Data()) }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: savedColorsKey) }
    }

    static func savedColors(in data: Data) -> [AnnotationSwatch] {
        (try? JSONDecoder().decode([AnnotationSwatch].self, from: data)) ?? []
    }

    static func canSaveColor(_ swatch: AnnotationSwatch, to colors: [AnnotationSwatch]) -> Bool {
        colors.count < savedColorsLimit && !colors.contains { $0.id == swatch.id }
    }

    static func saveColor(_ swatch: AnnotationSwatch) {
        if canSaveColor(swatch, to: savedColors) { savedColors.append(swatch) }
    }

    static func removeSavedColor(_ swatch: AnnotationSwatch) {
        savedColors.removeAll { $0.id == swatch.id }
    }
}
