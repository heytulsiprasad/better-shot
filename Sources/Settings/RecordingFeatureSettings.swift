import SwiftUI

/// The part of Settings › Recording for the screen while recording, GIFs, and the looks new recordings start with.
struct RecordingFeatureSettings: View {
    @AppStorage(AppPreferences.hideNotificationsWhileRecordingKey) private var hidesNotifications = false
    @AppStorage(AppPreferences.hideDesktopIconsWhileRecordingKey) private var hidesDesktopIcons = false
    @AppStorage(AppPreferences.darkenAroundRecordingAreaKey) private var darkensAroundArea = false
    @AppStorage(AppPreferences.showRecordingTimeInMenuBarKey) private var showsTimeInMenuBar = true
    @AppStorage(AppPreferences.recordingOutputKey) private var output = RecordingOutput.video
    @AppStorage(AppPreferences.recordingGIFKey) private var gifData = Data()
    @AppStorage(AppPreferences.recordingPressLookKey) private var pressLookData = Data()
    @AppStorage(AppPreferences.recordingKeystrokeLookKey) private var keystrokeLookData = Data()

    private var gif: Binding<RecordingGIFSettings> {
        Binding(get: { AppPreferences.decoded(gifData) ?? RecordingGIFSettings() },
                set: { gifData = AppPreferences.encoded($0) })
    }

    private var pressLook: Binding<PointerPressLook> {
        Binding(get: { AppPreferences.decoded(pressLookData) ?? PointerPressLook() },
                set: { pressLookData = AppPreferences.encoded($0) })
    }

    private var keystrokeLook: Binding<KeystrokeCaptionLook> {
        Binding(get: { AppPreferences.decoded(keystrokeLookData) ?? KeystrokeCaptionLook() },
                set: { keystrokeLookData = AppPreferences.encoded($0) })
    }

    var body: some View {
        SettingsGroup("While Recording") {
            SettingToggle("Hide notifications", caption: "Leaves notification banners out of display and area recordings. You still see them: this does not turn on Do Not Disturb.", isOn: $hidesNotifications)
            SettingsDivider()
            SettingToggle("Hide desktop icons", caption: "Covers them with your wallpaper during display and area recordings.", isOn: $hidesDesktopIcons)
            SettingsDivider()
            SettingToggle("Darken around the area", caption: "Dims the rest of the screen more while you record an area. The recording never shows it.", isOn: $darkensAroundArea)
            SettingsDivider()
            SettingToggle("Show the time in the menu bar", caption: "Counts beside the BetterShot icon, also when the recording bar is out of sight.", isOn: $showsTimeInMenuBar)
        }

        SettingsGroup("Format") {
            SettingRow("Record as", caption: "A GIF is made as soon as you stop. Its video is kept, so you can still edit it.") {
                Picker("Record as", selection: $output) {
                    ForEach(RecordingOutput.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsDivider()
            SettingRow("GIF frame rate", caption: "Fewer frames make a smaller file.") {
                Picker("GIF frame rate", selection: gif.frameRate) {
                    ForEach(RecordingGIFSettings.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsDivider()
            SettingRow("GIF width", caption: "A smaller recording is never enlarged.") {
                Picker("GIF width", selection: gif.width) {
                    ForEach(RecordingGIFSettings.widths, id: \.self) { Text(RecordingGIFSettings.widthTitle($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsDivider()
            SettingToggle("Repeat the GIF", isOn: gif.loops)
        } footer: {
            Text("The recording bar offers the same choice of format. Exporting a GIF from the editor updates its frame rate and width here.")
        }

        SettingsGroup("Clicks and Shortcuts") {
            SettingRow("Click mark") {
                Picker("Click mark", selection: pressLook.style) {
                    ForEach(PointerPressLook.Style.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsDivider()
            SettingRow("Click size") { MarkSizePicker("Click size", size: pressLook.size) }
            SettingsDivider()
            SettingRow("Click color") {
                ColorPicker("Click color", selection: pressLook.color, supportsOpacity: false).labelsHidden()
            }
            SettingsDivider()
            SettingToggle("Animate clicks", caption: "When off, the mark stays still while the click is shown.", isOn: pressLook.isAnimated)
            SettingsDivider()
            SettingRow("Shortcut captions") {
                Picker("Shortcut captions", selection: keystrokeLook.style) {
                    ForEach(KeystrokeCaptionLook.Style.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsDivider()
            SettingRow("Caption size") { MarkSizePicker("Caption size", size: keystrokeLook.size) }
        } footer: {
            Text("New recordings start with these looks. Each project keeps its own, and you can change it in the editor.")
        }
    }
}

private struct MarkSizePicker: View {
    let title: String
    @Binding var size: RecordingMarkSize

    init(_ title: String, size: Binding<RecordingMarkSize>) {
        self.title = title
        _size = size
    }

    var body: some View {
        Picker(title, selection: $size) {
            ForEach(RecordingMarkSize.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}
