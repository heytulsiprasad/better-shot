import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

enum RecordingCaptureEntry {
    /// The recording that still counts down.
    private static var pending: Task<Void, Never>?

    static func recordFullscreen(_ display: SCDisplay, output: RecordingOutput = AppPreferences.recordingOutput) {
        start(ScreenRecordingSource(kind: .fullscreen(display)), output: output, countdownOn: display.displayID)
    }

    static func recordWindow(_ window: SCWindow, output: RecordingOutput = AppPreferences.recordingOutput) {
        start(ScreenRecordingSource(kind: .window(window)), output: output,
              countdownOn: ActiveDisplayResolver.activeDisplayID(preferPointer: true))
    }

    static func recordArea(output: RecordingOutput = AppPreferences.recordingOutput) {
        RecordingAreaSelectionPresenter.shared.selectArea { display, rect in
            start(ScreenRecordingSource(kind: .area(display: display, rect: rect)), output: output,
                  countdownOn: display.displayID)
        }
    }

    /// Counts down, then records. Until then `cancelStart` calls it off.
    static func start(
        _ source: ScreenRecordingSource, output: RecordingOutput = AppPreferences.recordingOutput,
        countdownOn displayID: CGDirectDisplayID?
    ) {
        let previous = pending
        previous?.cancel()
        pending = Task {
            await previous?.value
            // For an area the bar is gone, and another app can be in front. So the countdown listens for Escape itself.
            let escape = [
                NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard Int(event.keyCode) == kVK_Escape else { return event }
                    RecordingBarPresenter.shared.dismiss()
                    return nil
                },
                NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
                    if Int(event.keyCode) == kVK_Escape { RecordingBarPresenter.shared.dismiss() }
                },
            ]
            await CaptureCountdownPresenter.shared.runIfNeeded(
                seconds: BetterShotPreferences.recordingStartDelaySeconds,
                displayID: displayID
            )
            for monitor in escape { if let monitor { NSEvent.removeMonitor(monitor) } }
            guard !Task.isCancelled else { return }
            pending = nil
            ScreenRecordingManager.shared.startRecording(source: source, output: output)
        }
    }

    /// Calls off a recording that still counts down. False when there is none.
    @discardableResult
    static func cancelStart() -> Bool {
        guard let pending else { return false }
        pending.cancel()
        self.pending = nil
        return true
    }
}
