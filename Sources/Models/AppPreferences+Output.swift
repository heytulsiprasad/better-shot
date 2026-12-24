import Foundation

/// What a screenshot contains, and what becomes of it on the way to a file. Everything here is off, or gives
/// the picture that earlier versions gave, until someone changes it in Settings.
extension AppPreferences {
    /// What goes behind a captured window.
    enum WindowBackground: String, CaseIterable {
        case defaultLook, none, wallpaper

        var title: String {
            switch self {
            case .defaultLook: "As in Default Look"
            case .none: "None"
            case .wallpaper: "Desktop wallpaper"
            }
        }
    }

    // MARK: - Contents
    static let includesPointerKey = "bs_includesPointer"
    static let windowBackgroundKey = "bs_windowBackground"
    static let hidesDesktopIconsKey = "bs_hidesDesktopIconsWhileCapturing"

    static var includesPointer: Bool { UserDefaults.standard.bool(forKey: includesPointerKey) }
    static var hidesDesktopIconsWhileCapturing: Bool { UserDefaults.standard.bool(forKey: hidesDesktopIconsKey) }
    static var windowBackground: WindowBackground {
        WindowBackground(rawValue: UserDefaults.standard.string(forKey: windowBackgroundKey) ?? "") ?? .defaultLook
    }

    static func resetCaptureContents() {
        for key in [includesPointerKey, windowBackgroundKey, hidesDesktopIconsKey,
                    BetterShotPreferences.captureWindowShadowKey, BetterShotPreferences.trimFullscreenMenuBarKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Saving
    static let asksForNameKey = "bs_asksForName"
    static let addsRetinaSuffixKey = "bs_addsRetinaSuffix"
    static let shutterSoundKey = "bs_shutterSound"
    static let reducesRetinaKey = "bs_reducesRetinaTo1x"
    static let convertsToSRGBKey = "bs_convertsToSRGB"
    static let addsBorderKey = "bs_addsBorder"

    static var asksForName: Bool { UserDefaults.standard.bool(forKey: asksForNameKey) }
    static var addsRetinaSuffix: Bool { UserDefaults.standard.bool(forKey: addsRetinaSuffixKey) }

    /// What Settings asks of every picture that leaves BetterShot. `capture` is the untouched original, whose
    /// file states the resolution of its display.
    nonisolated static func captureFinish(for capture: URL) -> CaptureFinish {
        let defaults = UserDefaults.standard
        return CaptureFinish(
            reduction: defaults.bool(forKey: reducesRetinaKey) ? CaptureFinish.pixelsPerPoint(ofFileAt: capture) : 1,
            convertsToSRGB: defaults.bool(forKey: convertsToSRGBKey),
            addsBorder: defaults.bool(forKey: addsBorderKey))
    }

    /// The names of the sounds that come with macOS.
    static let systemSounds: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return files.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
    }()

    /// The screenshot sound of macOS, unless Settings names one of `systemSounds`.
    static var shutterSoundURL: URL {
        let name = UserDefaults.standard.string(forKey: shutterSoundKey) ?? ""
        return URL(fileURLWithPath: systemSounds.contains(name)
            ? "/System/Library/Sounds/\(name).aiff"
            : "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
    }

    static func resetSavingOptions() {
        for key in [asksForNameKey, addsRetinaSuffixKey, shutterSoundKey, reducesRetinaKey, convertsToSRGBKey, addsBorderKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
