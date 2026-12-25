//
//  RecordingControlPresenter.swift
//  BetterShot
//
//  Created by Codex on 01/05/26.
//
//  The in-session mode of the floating bar: elapsed time and the transport
//  controls for the recording that's running. It shares its panel and chrome
//  with the pre-record picker (RecordingPickerBar), so starting a recording
//  morphs one into the other instead of swapping windows.
//

import AppKit
import SwiftUI

/// Retained as the entry point callers already use; the bar itself is owned
/// by RecordingBarPresenter.
@MainActor
enum RecordingControlPresenter {
    static var shared: RecordingBarPresenter { RecordingBarPresenter.shared }
}

extension RecordingBarPresenter {
    func show(displayID: CGDirectDisplayID?) {
        showRecording(displayID: displayID)
    }
}

// MARK: - Controls

struct RecordingSessionControls: View {
    @State private var manager = ScreenRecordingManager.shared
    @State private var presenter = RecordingBarPresenter.shared
    @State private var meter = MicrophoneMeter.shared

    private var isPaused: Bool {
        manager.state == .paused
    }

    /// Starting and finishing are both moments where the transport can't
    /// safely be driven - the capture graph is being wired up or torn down.
    private var isSettling: Bool {
        manager.state == .starting || manager.state == .finishing
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { manager.stopRecording() } label: {
                HStack(spacing: 8) {
                    if isSettling {
                        ProgressView().controlSize(.mini).frame(width: 18)
                    } else {
                        Image(systemName: "stop.fill").font(.system(size: 12, weight: .semibold))
                    }
                    Text(manager.state == .finishing ? "Saving" : manager.state == .starting ? "Preparing" : "Stop")
                        .font(.system(size: 12, weight: .semibold))
                    Text(manager.formattedElapsedTime)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .frame(minWidth: 42, alignment: .leading)
                    if isPaused { Text("Paused").font(.caption).foregroundStyle(BarMetrics.activeTint) }
                }
                .foregroundStyle(BarMetrics.recordTint)
                .padding(.horizontal, 10)
                .frame(height: BarMetrics.recordingHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(BarButtonStyle())
            .disabled(isSettling)
            .help(ShortcutService.shared.help("Stop and save the recording", for: .stopRecording))
            .accessibilityLabel("Stop and save recording, \(manager.formattedElapsedTime) elapsed")

            if meter.activity != nil {
                separator
                microphone
            }

            separator
            BarActionButton(
                id: .pauseResume,
                title: ShortcutService.shared.help(isPaused ? "Resume recording" : "Pause recording", for: .pauseRecording),
                systemImage: isPaused ? "play.circle" : "pause.circle",
                accessibility: isPaused ? "Resume recording" : "Pause recording"
            ) {
                if isPaused { manager.resumeRecording() }
                else { manager.pauseRecording() }
            }
            .frame(width: 42)
            .disabled(isSettling)

            separator
            BarActionButton(id: .restart, title: ShortcutService.shared.help("Start over", for: .restartRecording),
                            systemImage: "arrow.counterclockwise", accessibility: "Start over") {
                presenter.confirmRecordingAction(.restartRecording)
            }
            .frame(width: 42)
            .disabled(isSettling)

            separator
            BarActionButton(id: .discard, title: ShortcutService.shared.help("Discard recording", for: .discardRecording),
                            systemImage: "trash", accessibility: "Discard recording") {
                presenter.confirmRecordingAction(.discardRecording)
            }
            .frame(width: 42)
            .disabled(isSettling)
        }
    }

    /// The voice that is being recorded, or the reason why there is none.
    private var microphone: some View {
        HStack(spacing: 6) {
            VStack(spacing: 4) {
                Image(systemName: meter.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 12))
                    .frame(height: 14)
                MicrophoneLevelBar()
            }
            if meter.isMuted {
                Text("Your microphone is muted")
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize()
            }
        }
        .foregroundStyle(meter.isMuted ? Color.orange : BarMetrics.activeTint)
        .padding(.horizontal, 8)
        .frame(height: BarMetrics.recordingHeight)
        .help(meter.isMuted
            ? "Raise the input volume in System Settings › Sound"
            : "The microphone is recorded")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meter.isMuted ? "Your microphone is muted" : "Microphone recording")
    }

    private var separator: some View {
        Rectangle()
            .fill(BarMetrics.edge)
            .frame(width: 1, height: BarMetrics.recordingHeight)
    }
}
