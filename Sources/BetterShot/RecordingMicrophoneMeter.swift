//
//  RecordingMicrophoneMeter.swift
//  BetterShot
//
//  Shows that the chosen microphone hears something. Before a recording it
//  opens the microphone while the recording options are visible; during one
//  it measures the samples that are recorded.
//

import Accelerate
import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import CoreAudioTypes
@preconcurrency import CoreMedia
import Observation
import SwiftUI

@Observable
@MainActor
final class MicrophoneMeter {
    static let shared = MicrophoneMeter()

    /// Nil while no microphone is measured.
    private(set) var activity: RecordingMicrophoneActivity?
    private(set) var isMuted = false

    @ObservationIgnored private var reader: MicrophoneLevelReader?
    @ObservationIgnored private var watch: Task<Void, Never>?

    private init() {}

    /// Opens the microphone only to measure it. It never asks for access.
    func listen(to deviceID: String) {
        stop()
        guard !deviceID.isEmpty, ScreenRecordingCaptureOptions.supportsMicrophone,
              ProcessInfo.processInfo.environment["BETTERSHOT_TESTING"] != "1",
              RecordingInputAuthorization.status(for: .microphone) == .authorized else { return }
        let reader = MicrophoneLevelReader()
        follow(reader, of: deviceID)
        reader.open(deviceID: deviceID)
    }

    /// Shows what `reader` hears until `stop()`.
    func follow(_ reader: MicrophoneLevelReader, of deviceID: String) {
        stop()
        self.reader = reader
        activity = RecordingMicrophoneActivity(at: ProcessInfo.processInfo.systemUptime)
        watch = Task {
            while !Task.isCancelled {
                let isTurnedOff = await MicrophoneLevelReader.isTurnedOff(deviceID: deviceID)
                guard !Task.isCancelled, let activity else { return }
                isMuted = isTurnedOff || activity.isSilent(at: ProcessInfo.processInfo.systemUptime)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func hear(_ peak: Float?, from reader: MicrophoneLevelReader) {
        guard reader === self.reader else { return }
        activity?.hear(peak, at: ProcessInfo.processInfo.systemUptime)
    }

    /// Lets go of the microphone, which also ends the orange dot in the menu bar.
    func stop() {
        watch?.cancel()
        watch = nil
        reader?.close()
        reader = nil
        activity = nil
        isMuted = false
    }
}

/// Finds the loudest sample in what a microphone delivers, a few times per second.
nonisolated final class MicrophoneLevelReader: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private static let interval: TimeInterval = 1.0 / 15

    private let sessionQueue = DispatchQueue(label: "com.bettershot.microphone-meter.session", qos: .userInitiated)
    private let sampleQueue = DispatchQueue(label: "com.bettershot.microphone-meter.samples", qos: .userInitiated)
    /// Only touched on `sessionQueue`.
    private var session: AVCaptureSession?
    /// Only touched on the queue that delivers the samples.
    private var loudest: Float?
    private var reportedAt: TimeInterval = 0

    /// Starts a capture session of its own, for the time in which nothing is recorded.
    func open(deviceID: String) {
        sessionQueue.async { [self] in
            guard let device = RecordingDeviceCatalog.microphone(withID: deviceID),
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            let session = AVCaptureSession()
            let output = AVCaptureAudioDataOutput()
            guard session.canAddInput(input), session.canAddOutput(output) else { return }
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            output.setSampleBufferDelegate(self, queue: sampleQueue)
            session.addInput(input)
            session.addOutput(output)
            session.startRunning()
            self.session = session
        }
    }

    func close() {
        sessionQueue.async { [self] in
            session?.stopRunning()
            session = nil
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        read(sampleBuffer)
    }

    func read(_ sampleBuffer: CMSampleBuffer) {
        loudest = Self.peak(of: sampleBuffer).map { max($0, loudest ?? 0) }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - reportedAt >= Self.interval else { return }
        let peak = loudest
        reportedAt = now
        loudest = nil
        Task { @MainActor in MicrophoneMeter.shared.hear(peak, from: self) }
    }

    /// The highest sample, where 1 is full scale, or nil for a format that is not known here.
    static func peak(of sampleBuffer: CMSampleBuffer) -> Float? {
        guard let format = sampleBuffer.formatDescription?.audioStreamBasicDescription,
              format.mFormatID == kAudioFormatLinearPCM else { return nil }
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        return try? sampleBuffer.withAudioBufferList { buffers, _ -> Float? in
            var highest: Float = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let bytes = Int(buffer.mDataByteSize)
                switch (isFloat, format.mBitsPerChannel) {
                case (true, 32):
                    var peak: Float = 0
                    vDSP_maxmgv(data.assumingMemoryBound(to: Float.self), 1, &peak, vDSP_Length(bytes / 4))
                    highest = max(highest, peak)
                case (false, 16):
                    let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Int16.self), count: bytes / 2)
                    highest = samples.reduce(highest) { max($0, Float($1.magnitude) / 32_768) }
                default:
                    return nil
                }
            }
            return highest
        }
    }

    /// Whether the input is muted or its volume is 0. A microphone without these controls is not.
    @concurrent
    static func isTurnedOff(deviceID: String) async -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid = deviceID as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        guard status == noErr, device != kAudioObjectUnknown else { return false }

        address.mScope = kAudioObjectPropertyScopeInput
        address.mSelector = kAudioDevicePropertyMute
        var isMuted: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &isMuted) == noErr, isMuted != 0 { return true }

        // The slider in System Settings, also for a device that has a volume per channel.
        address.mSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        var volume: Float32 = 1
        size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr && volume == 0
    }
}

/// A thin line that fills with the voice.
struct MicrophoneLevelBar: View {
    private static let width: CGFloat = 28
    @State private var meter = MicrophoneMeter.shared

    var body: some View {
        Capsule()
            .fill(BarMetrics.edge)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color(nsColor: .systemGreen))
                    .frame(width: Self.width * (meter.activity?.level ?? 0))
            }
            .frame(width: Self.width, height: 3)
            .accessibilityHidden(true)
    }
}

/// Says what is wrong under the recording sources, with the place to change it.
struct MicrophoneMutedWarning: View {
    var body: some View {
        HStack(spacing: 8) {
            Label("Your microphone is muted", systemImage: "mic.slash.fill")
                .foregroundStyle(.orange)
            Text("Raise its input volume or choose another one.")
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Sound Settings…") {
                guard let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") else { return }
                NSWorkspace.shared.open(url)
            }
            .controlSize(.small)
            .help("Open Sound in System Settings")
        }
        .font(.caption)
    }
}
