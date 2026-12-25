import SwiftUI

/// The rows for the selector's magnifier, crosshair lines, and snapping in Settings › Capture › Region.
struct RegionSelectorSettings: View {
    @AppStorage(AppPreferences.regionMagnifierKey) private var magnifier = RegionPointerAid.command
    @AppStorage(AppPreferences.regionCrosshairLinesKey) private var crosshairLines = RegionPointerAid.off
    @AppStorage(AppPreferences.snapRegionToWindowsKey) private var snapsToWindows = false

    var body: some View {
        SettingsDivider()
        row("Magnifier", caption: "Enlarged pixels beside the pointer, with the color and position of the one in the middle.",
            $magnifier, label: \.magnifierLabel)
        SettingsDivider()
        row("Crosshair lines", caption: "Through the pointer and across the whole display. Clear ones stay while you draw or resize an area.",
            $crosshairLines, label: \.crosshairLinesLabel)
        SettingsDivider()
        SettingToggle("Snap to windows", caption: "Edges jump to the edge of a window or the screen nearby. Hold ⌘ to place them freely.",
            isOn: $snapsToWindows)
    }

    private func row(_ title: String, caption: String, _ aid: Binding<RegionPointerAid>,
                     label: KeyPath<RegionPointerAid, String>) -> some View {
        SettingRow(title, caption: caption) {
            Picker(title, selection: aid) {
                ForEach(RegionPointerAid.allCases, id: \.self) { Text($0[keyPath: label]).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}
