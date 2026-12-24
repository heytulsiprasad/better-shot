import SwiftUI

/// The rows for the selector's magnifier and snapping in Settings › Capture › Region.
struct RegionSelectorSettings: View {
    @AppStorage(AppPreferences.regionMagnifierKey) private var magnifier = RegionMagnifier.command
    @AppStorage(AppPreferences.snapRegionToWindowsKey) private var snapsToWindows = false

    var body: some View {
        SettingsDivider()
        SettingRow("Magnifier", caption: "Enlarged pixels beside the pointer, with the color and position of the one in the middle.") {
            Picker("Magnifier", selection: $magnifier) {
                ForEach(RegionMagnifier.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        SettingsDivider()
        SettingToggle("Snap to windows", caption: "Edges jump to the edge of a window or the screen nearby. Hold ⌘ to place them freely.",
            isOn: $snapsToWindows)
    }
}
