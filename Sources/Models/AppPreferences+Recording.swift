//
//  AppPreferences+Recording.swift
//  BetterShot
//
//  What new recordings start with, and what happens on the screen while one
//  runs. A project keeps the looks it was made with.
//

import Foundation

/// What a finished recording becomes. The footage stays either way, so a GIF can still be edited.
enum RecordingOutput: String, CaseIterable, Identifiable, Sendable {
    case video, gif

    var id: String { rawValue }
    var title: String { self == .video ? "Video" : "GIF" }
}

extension AppPreferences {
    static let recordingOutputKey = "bs_recordingOutput"
    static let recordingGIFKey = "bs_recordingGIF"
    static let recordingPressLookKey = "bs_recordingPressLook"
    static let recordingKeystrokeLookKey = "bs_recordingKeystrokeLook"
    static let hideNotificationsWhileRecordingKey = "bs_hideNotificationsWhileRecording"
    static let hideDesktopIconsWhileRecordingKey = "bs_hideDesktopIconsWhileRecording"
    static let darkenAroundRecordingAreaKey = "bs_darkenAroundRecordingArea"
    static let showRecordingTimeInMenuBarKey = "bs_showRecordingTimeInMenuBar"

    static var recordingOutput: RecordingOutput {
        get { RecordingOutput(rawValue: UserDefaults.standard.string(forKey: recordingOutputKey) ?? "") ?? .video }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: recordingOutputKey) }
    }

    /// The GIF options that were used last.
    static var recordingGIF: RecordingGIFSettings {
        get { decoded(UserDefaults.standard.data(forKey: recordingGIFKey)) ?? RecordingGIFSettings() }
        set { UserDefaults.standard.set(encoded(newValue), forKey: recordingGIFKey) }
    }

    /// How new recordings mark clicks. Nil keeps the mark of earlier versions.
    static var recordingPressLook: PointerPressLook? {
        let look: PointerPressLook? = decoded(UserDefaults.standard.data(forKey: recordingPressLookKey))
        return look == PointerPressLook() ? nil : look
    }

    /// How new recordings show shortcuts.
    static var recordingKeystrokeLook: KeystrokeCaptionLook {
        decoded(UserDefaults.standard.data(forKey: recordingKeystrokeLookKey)) ?? KeystrokeCaptionLook()
    }

    static var hideNotificationsWhileRecording: Bool {
        UserDefaults.standard.bool(forKey: hideNotificationsWhileRecordingKey)
    }

    static var hideDesktopIconsWhileRecording: Bool {
        UserDefaults.standard.bool(forKey: hideDesktopIconsWhileRecordingKey)
    }

    static var darkenAroundRecordingArea: Bool {
        UserDefaults.standard.bool(forKey: darkenAroundRecordingAreaKey)
    }

    /// On unless turned off, because the recording controls can be hidden.
    static var showRecordingTimeInMenuBar: Bool {
        UserDefaults.standard.object(forKey: showRecordingTimeInMenuBarKey) as? Bool ?? true
    }

    static func restoreRecordingFeatures() {
        for key in [
            recordingOutputKey, recordingGIFKey, recordingPressLookKey, recordingKeystrokeLookKey,
            hideNotificationsWhileRecordingKey, hideDesktopIconsWhileRecordingKey,
            darkenAroundRecordingAreaKey, showRecordingTimeInMenuBarKey
        ] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// A value that is kept as JSON, or nil when nothing readable is there.
    static func decoded<Value: Decodable>(_ data: Data?) -> Value? {
        data.flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    static func encoded(_ value: some Encodable) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }
}
