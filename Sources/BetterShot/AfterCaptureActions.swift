//
//  AfterCaptureActions.swift
//  BetterShot
//
//  Configurable "what happens after a capture" pipeline, per capture type
//  (screenshot vs recording), mirroring CleanShot's General > After capture
//  matrix. New installs save normal screenshots automatically; upgrades keep
//  their previous saving behavior.
//

import AppKit

enum AfterCaptureType: String, CaseIterable, Identifiable {
    case screenshot
    case recording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screenshot: "Screenshot"
        case .recording: "Recording"
        }
    }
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
        case .showOverlay: "Floats in a corner of the screen with its tools."
        case .copy: "Ready to paste anywhere."
        case .save: "Otherwise choose Save or Export when you want a file."
        case .upload: "Needs your cloud account in Sharing."
        case .annotate: "Takes the place of the preview."
        case .pin: "Stays on top of every window."
        case .openVideoEditor: "Takes the place of the preview."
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
        case (.openVideoEditor, .recording):
            return AppPreferences.openEditorAfterRecordingKey
        default:
            return "afterCapture.\(type.rawValue).\(rawValue)"
        }
    }

    /// New-install defaults. Screenshot saving does not enable recording exports.
    func defaultValue(for type: AfterCaptureType) -> Bool {
        self == .showOverlay || (type == .screenshot && (self == .save || self == .copy))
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
        let enabled = enabledActions(for: .screenshot)
        return switch action {
        case .regionCopy: [.showOverlay, .copy]
        case .regionSave: [.save]
        case .regionEdit: enabled.intersection([.copy]).union([.annotate])
        case .regionPin: enabled.intersection([.copy]).union([.pin])
        case .regionUpload: [.upload]
        default: enabled
        }
    }

    /// What a finished recording goes through. It reaches History first, so nothing is lost when no action is on.
    /// Save, Copy, and Upload need the rendered video; one after the other, they share a single render.
    /// `media` is another form of the recording, such as a GIF, that takes the place of the video everywhere but in the editor.
    static func finishRecording(_ session: RecordingSession, actions: Set<AfterCaptureAction>,
                                displayID: CGDirectDisplayID?, media: URL? = nil) async {
        let project = await ScreenshotHistoryStore.shared.importRecordingSession(session)
        let url = media ?? project
        RecordingProjectStore.shared.reload()
        if actions.contains(.openVideoEditor) {
            PreviewPanelPresenter.shared.onEditVideo?(project)
        } else if actions.contains(.showOverlay) {
            PreviewOverlay.shared.show(url: url)
        }
        var failure: (title: String, error: Error)?
        if actions.contains(.save) {
            do { _ = try await RecordingDeliverable.saveToDefaultLocation(for: url) }
            catch { failure = ("Couldn't save recording", error) }
        }
        if actions.contains(.copy) {
            do { try VideoFileActions.copyToClipboard(from: await RecordingDeliverable.fileForOtherApps(of: url)) }
            catch { failure = failure ?? ("Couldn't copy recording", error) }
        }
        if actions.contains(.upload) { PreviewOverlay.shared.share(url) }

        // Last, so that a failure lies above the toast of the upload. Success needs no second toast there.
        let screen = ActiveDisplayResolver.screen(for: displayID)
        if let failure {
            ToastWindow.shared.show(isError: true, title: failure.title, message: failure.error.localizedDescription,
                systemIcon: "exclamationmark.triangle", on: screen)
        } else if actions.isDisjoint(with: [.save, .copy]) || actions.contains(.upload) {
            return
        } else if actions.contains(.save) {
            ToastWindow.shared.show(message: "Recording saved!", on: screen)
        } else {
            ToastWindow.shared.show(title: "Copied", message: "Recording copied to clipboard", systemIcon: "doc.on.doc", on: screen)
        }
    }

    /// What is left for a recording that was made for a GIF, after History and the editor have its footage. Nobody asked
    /// for the video, so when the GIF was canceled or failed, the video only shows its card.
    static func actions(onceMade gif: URL?, from actions: Set<AfterCaptureAction>) -> Set<AfterCaptureAction> {
        if gif != nil { return actions.subtracting([.openVideoEditor]) }
        return actions.contains(.openVideoEditor) ? [] : actions.intersection([.showOverlay])
    }

    static func enabledActions(for type: AfterCaptureType) -> Set<AfterCaptureAction> {
        Set(AfterCaptureAction.actions(for: type).filter { isEnabled($0, for: type) })
    }

    static func isEnabled(_ action: AfterCaptureAction, for type: AfterCaptureType,
                          defaults: UserDefaults = .standard) -> Bool {
        let key = action.storageKey(for: type)
        return defaults.object(forKey: key) as? Bool ?? action.defaultValue(for: type)
    }

    /// Every choice as on a new install. The values are written: `prepareForLaunch` reads a missing one as an upgrade.
    static func restoreDefaults(defaults: UserDefaults = .standard) {
        for type in AfterCaptureType.allCases {
            for action in AfterCaptureAction.actions(for: type) {
                defaults.set(action.defaultValue(for: type), forKey: action.storageKey(for: type))
            }
        }
    }
}
