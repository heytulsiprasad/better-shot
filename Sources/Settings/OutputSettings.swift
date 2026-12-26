import SwiftUI

/// Settings › Capture: what a window capture and the other screenshots contain.
struct CaptureContentsSettings: View {
    @AppStorage(BetterShotPreferences.captureWindowShadowKey) private var keepsWindowShadow = false
    @AppStorage(AppPreferences.windowBackgroundKey) private var windowBackground = AppPreferences.WindowBackground.defaultLook
    @AppStorage(AppPreferences.includesPointerKey) private var includesPointer = false
    @AppStorage(BetterShotPreferences.trimFullscreenMenuBarKey) private var leavesOutMenuBar = false
    @AppStorage(AppPreferences.hidesDesktopIconsKey) private var hidesDesktopIcons = false

    private var backgroundCaption: String {
        switch windowBackground {
        case .defaultLook: "The background from General \u{203A} Default Look."
        case .none: "Only the window."
        case .wallpaper: "The window on the wallpaper of its display. The editor can still change it."
        }
    }

    var body: some View {
        SettingsGroup("Window") {
            SettingToggle("Keep the window\u{2019}s shadow",
                caption: windowBackground == .wallpaper
                    ? "The desktop wallpaper always comes with the shadow."
                    : "Otherwise the picture ends at the edge of the window.",
                isOn: windowBackground == .wallpaper ? .constant(true) : $keepsWindowShadow)
                .disabled(windowBackground == .wallpaper)
            SettingsDivider()
            SettingRow("Background", caption: backgroundCaption) {
                Picker("Background", selection: $windowBackground) {
                    ForEach(AppPreferences.WindowBackground.allCases, id: \.self) { background in
                        Text(background.title).tag(background)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        } footer: {
            Text("Hold \u{21E7} while you click a window to leave the background out of that capture.")
        }

        SettingsGroup("Contents") {
            SettingToggle("Include the pointer",
                caption: "In fullscreen, previous-region, and frozen-screen captures. macOS leaves it out of window captures and live selections.",
                isOn: $includesPointer)
            SettingsDivider()
            SettingToggle("Leave out the menu bar",
                caption: "In fullscreen captures. The black strip beside a notch goes too.", isOn: $leavesOutMenuBar)
            SettingsDivider()
            SettingToggle("Hide desktop icons while capturing",
                caption: "Your wallpaper covers icons and widgets during the shot. Nothing on the desktop moves.", isOn: $hidesDesktopIcons)
        }
    }
}

/// Settings › General › Saving: what a capture is called besides its template.
struct FileNameOptionRows: View {
    @AppStorage(AppPreferences.asksForNameKey) private var asksForName = false
    @AppStorage(AppPreferences.addsRetinaSuffixKey) private var addsRetinaSuffix = false

    var body: some View {
        SettingsDivider()
        SettingToggle("Ask for a name", caption: "After each screenshot, with the file name above as the suggestion.", isOn: $asksForName)
        SettingsDivider()
        SettingToggle("Add @2x to Retina screenshots", caption: "The ending that web and design tools expect on twice the pixels.", isOn: $addsRetinaSuffix)
    }
}

struct ShutterSoundRow: View {
    @Binding var isOn: Bool
    @AppStorage(AppPreferences.shutterSoundKey) private var storedSound = ""

    private var sound: Binding<String> {
        Binding(
            get: { AppPreferences.systemSounds.contains(storedSound) ? storedSound : "" },
            set: {
                storedSound = $0
                ScreenCapture.shared.playShutterSound()
            }
        )
    }

    var body: some View {
        SettingRow("Play a shutter sound") {
            Picker("Shutter sound", selection: sound) {
                Text("macOS Screenshot").tag("")
                Divider()
                ForEach(AppPreferences.systemSounds, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!isOn)
            .help("Choosing a sound plays it")
            Toggle("Play a shutter sound", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
    }
}

/// Settings › General › File Format: the changes to every picture that leaves BetterShot.
struct PictureOptionRows: View {
    @AppStorage(AppPreferences.reducesRetinaKey) private var reducesRetina = false
    @AppStorage(AppPreferences.convertsToSRGBKey) private var convertsToSRGB = false
    @AppStorage(AppPreferences.addsBorderKey) private var addsBorder = false

    var body: some View {
        SettingsDivider()
        SettingToggle("Retina screenshots at 1x size",
            caption: "Half the width and height, as large as it was on screen. The editor still works on every pixel.", isOn: $reducesRetina)
        SettingsDivider()
        SettingToggle("Convert to sRGB",
            caption: "Colors stay the same in apps and on websites that ignore color profiles.", isOn: $convertsToSRGB)
        SettingsDivider()
        SettingToggle("Add a 1-pixel border",
            caption: "A half-transparent line that shows on light and on dark pages.", isOn: $addsBorder)
    }
}
