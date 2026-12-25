import Foundation
import ScreenCaptureKit

enum RecordingCaptureEntry {
    static func recordFullscreen(_ display: SCDisplay, output: RecordingOutput = AppPreferences.recordingOutput) {
        Task {
            await CaptureCountdownPresenter.shared.runIfNeeded(
                seconds: BetterShotPreferences.recordingStartDelaySeconds,
                displayID: display.displayID
            )
            ScreenRecordingManager.shared.startRecording(
                source: ScreenRecordingSource(kind: .fullscreen(display)), output: output)
        }
    }

    static func recordWindow(_ window: SCWindow, output: RecordingOutput = AppPreferences.recordingOutput) {
        Task {
            let displayID = ActiveDisplayResolver.activeDisplayID(preferPointer: true)
            await CaptureCountdownPresenter.shared.runIfNeeded(
                seconds: BetterShotPreferences.recordingStartDelaySeconds,
                displayID: displayID
            )
            ScreenRecordingManager.shared.startRecording(
                source: ScreenRecordingSource(kind: .window(window)), output: output)
        }
    }

    static func recordArea(output: RecordingOutput = AppPreferences.recordingOutput) {
        RecordingAreaSelectionPresenter.shared.selectArea { display, rect in
            Task {
                await CaptureCountdownPresenter.shared.runIfNeeded(
                    seconds: BetterShotPreferences.recordingStartDelaySeconds,
                    displayID: display.displayID
                )
                ScreenRecordingManager.shared.startRecording(
                    source: ScreenRecordingSource(kind: .area(display: display, rect: rect)), output: output
                )
            }
        }
    }
}
