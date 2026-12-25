//
//  AfterCaptureActions.swift
//  BetterShot
//
//  Configurable "what happens after a capture" pipeline, per capture type
//  (screenshot vs recording), mirroring CleanShot's General > After capture
//  matrix. New installs save normal screenshots automatically; upgrades keep
//  their previous saving behavior.
//

import Foundation

enum AfterCaptureType: String {
    case screenshot
    case recording
}

enum AfterCaptureAction: String, CaseIterable, Identifiable {
    case showOverlay
    case copy
    case save
    case upload
    case annotate
    case pin
    case openVideoEditor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .showOverlay: "Show preview overlay"
        case .copy: "Copy to clipboard"
        case .save: "Save to folder"
        case .upload: "Upload to Cloud & copy link"
        case .annotate: "Open annotation editor"
        case .pin: "Pin to screen"
        case .openVideoEditor: "Open recording editor"
        }
    }

    var subtitle: String {
        switch self {
        case .showOverlay: "Show the floating preview card after capturing."
        case .copy: "Copy the capture to the clipboard."
        case .save: "Automatically save the capture to the export folder."
        case .upload: "Upload to your cloud and copy the share link."
        case .annotate: "Jump straight into the annotation editor."
        case .pin: "Pin the screenshot on top of everything for reference."
        case .openVideoEditor: "Edit the clip, background, camera, audio, and zooms in one place."
        }
    }

    /// The actions that apply to a given capture type, in display order.
    static func actions(for type: AfterCaptureType) -> [AfterCaptureAction] {
        switch type {
        case .screenshot:
            [.showOverlay, .copy, .save, .upload, .annotate, .pin]
        case .recording:
            [.showOverlay, .copy, .save, .upload, .openVideoEditor]
        }
    }

    /// Screenshot Save deliberately ignores the dormant legacy autoSaveScreenshots
    /// key, so upgrading never silently re-enables exports to the save folder.
    func storageKey(for type: AfterCaptureType) -> String {
        switch (self, type) {
        case (.copy, .screenshot):
            return "bs_copyAfterSave"
        case (.annotate, .screenshot):
            return "bs_openEditorAfterCapture"
        case (.save, .screenshot):
            return "afterCapture.screenshot.save"
        default:
            return "afterCapture.\(type.rawValue).\(rawValue)"
        }
    }

    /// New-install defaults. Screenshot saving does not enable recording exports.
    func defaultValue(for type: AfterCaptureType) -> Bool {
        self == .showOverlay || self == .openVideoEditor || (type == .screenshot && (self == .save || self == .copy))
    }
}

enum AfterCaptureActions {
    /// The fork's own 0.3.7 build saved every screenshot to Pictures/BetterShot as "BetterShot <date> at <time>",
    /// opened each recording in the editor, and stayed quiet at launch, without storing any of it as a preference.
    /// Write those choices down, so the update does not stop saving. The file names in its history tell that build
    /// apart from every upstream one. Run before `OnboardingState.prepareForLaunch` sets its marker.
    static func keepEarlierBehavior(defaults: UserDefaults = .standard, library: URL = ScreenshotHistoryStore.applicationSupportDirectory,
                                    pictures: URL = .picturesDirectory) {
        guard OnboardingState.isUnmarkedUpgrade(defaults: defaults),
              let data = try? Data(contentsOf: library.appendingPathComponent("history.json")),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              entries.contains(where: {
                  ($0["beautifiedPath"] as? String)?.contains(#//BetterShot \d{4}-\d\d-\d\d at \d\d-\d\d-\d\d[^/]*$/#) == true
              }) else { return }
        let choices: [String: Any] = [
            AfterCaptureAction.save.storageKey(for: .screenshot): true,
            AppPreferences.openEditorAfterRecordingKey: defaults.object(forKey: "bs_recordingOpenEditor") ?? true,
            AppPreferences.showCaptureBarAtLaunchKey: false,
            "bs_saveDirectory": pictures.appendingPathComponent("BetterShot", isDirectory: true).path,
            ScreenshotFileNaming.templateKey: "BetterShot {date} at {time}",
        ]
        for (key, value) in choices where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        // It also stored its history shortcut under the number that now belongs to Recording Options.
        if let shortcut = defaults.data(forKey: "bs_hotkey_7") {
            defaults.set(shortcut, forKey: "bs_hotkey_\(ShortcutService.Action.history.rawValue)")
            defaults.removeObject(forKey: "bs_hotkey_7")
        }
    }

    /// Pin the previous default off on upgrades, including installs that never
    /// touched the toggle. Explicit choices always win; dormant legacy keys do not.
    static func prepareForLaunch(isNewInstall: Bool, defaults: UserDefaults = .standard) {
        let key = AfterCaptureAction.save.storageKey(for: .screenshot)
        guard defaults.object(forKey: key) == nil else { return }
        defaults.set(isNewInstall && AfterCaptureAction.save.defaultValue(for: .screenshot), forKey: key)
    }

    /// What a new screenshot goes through. The "Capture Region & ..." shortcuts name one result that replaces
    /// the list in Settings; Annotate and Pin still copy when copying is on.
    static func screenshotActions(for action: ShortcutService.Action) -> Set<AfterCaptureAction> {
        let enabled = Set(AfterCaptureAction.actions(for: .screenshot).filter { isEnabled($0, for: .screenshot) })
        return switch action {
        case .regionCopy: [.showOverlay, .copy]
        case .regionSave: [.save]
        case .regionEdit: enabled.intersection([.copy]).union([.annotate])
        case .regionPin: enabled.intersection([.copy]).union([.pin])
        case .regionUpload: [.upload]
        default: enabled
        }
    }

    static func isEnabled(_ action: AfterCaptureAction, for type: AfterCaptureType,
                          defaults: UserDefaults = .standard) -> Bool {
        let key = action.storageKey(for: type)
        return defaults.object(forKey: key) as? Bool ?? action.defaultValue(for: type)
    }
}
