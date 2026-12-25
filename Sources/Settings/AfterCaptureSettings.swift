import SwiftUI

/// Everything that can happen by itself after a capture, with one switch for each kind of capture.
struct AfterCaptureSettings: View {
    private static let columnWidth: CGFloat = 84

    var body: some View {
        SettingsGroup("After Capture") {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                ForEach(AfterCaptureType.allCases) { type in
                    Text(type.title).frame(width: Self.columnWidth)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityHidden(true)
            ForEach(AfterCaptureAction.allCases) { action in
                SettingsDivider()
                SettingRow(action.title, caption: action.subtitle) {
                    HStack(spacing: 0) {
                        ForEach(AfterCaptureType.allCases) { type in
                            ZStack {
                                if AfterCaptureAction.actions(for: type).contains(action) {
                                    AfterCaptureSwitch(action: action, type: type)
                                }
                            }
                            .frame(width: Self.columnWidth)
                        }
                    }
                }
            }
        } footer: {
            Text("Capture & Copy, Edit, and Pin shortcuts skip automatic saving. A recording is rendered with its cursor and camera before it is copied, saved, or uploaded, which takes a while for a long one. With everything off, captures still go to History.")
        }
    }
}

private struct AfterCaptureSwitch: View {
    let action: AfterCaptureAction
    let type: AfterCaptureType
    @AppStorage private var isOn: Bool

    init(action: AfterCaptureAction, type: AfterCaptureType) {
        self.action = action
        self.type = type
        _isOn = AppStorage(wrappedValue: action.defaultValue(for: type), action.storageKey(for: type))
    }

    var body: some View {
        Toggle("\(action.title), \(type.title)", isOn: $isOn)
            .labelsHidden()
            .controlSize(.small)
            .help("\(action.title) after a \(type.title.lowercased())")
    }
}
