//
//  RecordingAudioMix.swift
//  BetterShot
//
//  Plays the tracks of a recording at the levels chosen in the studio. The
//  preview and every export use the same mix. Its volume ends at 100 % and
//  cannot move a voice to both sides, so a tap changes the samples for that.
//

import Accelerate
import AVFoundation
import CoreAudio
import CoreAudioTypes
import CoreMedia
import MediaToolbox

nonisolated extension RecordingAudioSource {
    static func load(from tracks: [AVAssetTrack], manifest: CaptureManifest?) async -> [Self] {
        var channelCounts: [Int] = []
        for track in tracks {
            let format = try? await track.load(.formatDescriptions).first
            channelCounts.append(Int(format?.audioStreamBasicDescription?.mChannelsPerFrame ?? 1))
        }
        return sources(
            channelCounts: channelCounts,
            recordsSystemAudio: manifest?.includesSystemAudio ?? false,
            recordsMicrophone: manifest?.includesMicrophone ?? false
        )
    }
}

nonisolated enum RecordingAudioMix {
    enum MixError: LocalizedError {
        case effectUnavailable

        var errorDescription: String? { "macOS couldn’t apply the sound levels. Try again, or set them back to 100%." }
    }

    /// Nil when every track plays as it was recorded. An export fails when macOS cannot raise or mix a track,
    /// so that no file has the wrong sound. The preview plays on without that effect.
    static func make(
        tracks: [AVAssetTrack], sources: [RecordingAudioSource], levels: RecordingAudioLevels, isPreview: Bool = false
    ) throws -> AVAudioMix? {
        guard levels != RecordingAudioLevels() else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = try zip(tracks, sources).map { track, source in
            let gain = levels.gain(for: source.role)
            let parameters = AVMutableAudioMixInputParameters(track: track)
            // A muted track never depends on a tap.
            parameters.setVolume(min(gain, 1), at: .zero)
            if gain > 1 || gain > 0 && levels.isMono(source.role) {
                parameters.audioTapProcessor = RecordingAudioEffect(
                    gain: max(gain, 1), isMono: levels.isMono(source.role)
                ).makeTap()
                if parameters.audioTapProcessor == nil, !isPreview { throw MixError.effectUnavailable }
            }
            return parameters
        }
        return mix
    }
}

/// What happens to the samples of one track. The tap keeps it alive.
nonisolated private final class RecordingAudioEffect: @unchecked Sendable {
    private let gain: Float
    private let isMono: Bool
    /// Written while the tap gets ready, which is always before it gets samples.
    private var isFloat = false

    init(gain: Float, isMono: Bool) {
        self.gain = gain
        self.isMono = isMono
    }

    func makeTap() -> MTAudioProcessingTap? {
        let owned = Unmanaged.passRetained(self)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: owned.toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<RecordingAudioEffect>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                RecordingAudioEffect.of(tap).isFloat = format.pointee.mFormatID == kAudioFormatLinearPCM
                    && format.pointee.mFormatFlags & kAudioFormatFlagIsFloat != 0
                    && format.pointee.mBitsPerChannel == 32
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else {
                    framesOut.pointee = 0
                    return
                }
                RecordingAudioEffect.of(tap)
                    .apply(to: UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee)
            }
        )
        var tap: MTAudioProcessingTap?
        MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        if tap == nil { owned.release() }
        return tap
    }

    private static func of(_ tap: MTAudioProcessingTap) -> RecordingAudioEffect {
        Unmanaged<RecordingAudioEffect>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    /// Taps get 32-bit float samples, with the sides in buffers of their own or taking turns in one.
    private func apply(to buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard isFloat else { return }
        let frames = buffers.reduce(frames) { shortest, buffer in
            min(shortest, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * max(1, Int(buffer.mNumberChannels))))
        }
        if isMono {
            for frame in 0..<frames {
                var sum: Float = 0
                var sides: Float = 0
                forEachSide(of: frame, in: buffers) { sample in
                    sum += sample
                    sides += 1
                }
                guard sides > 1 else { break }
                forEachSide(of: frame, in: buffers) { $0 = sum / sides }
            }
        }

        var gain = self.gain
        var lowest: Float = -1
        var highest: Float = 1
        for buffer in buffers {
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = vDSP_Length(frames * Int(buffer.mNumberChannels))
            vDSP_vsmul(samples, 1, &gain, samples, 1, count)
            vDSP_vclip(samples, 1, &lowest, &highest, samples, 1, count)
        }
    }

    private func forEachSide(
        of frame: Int, in buffers: UnsafeMutableAudioBufferListPointer, _ body: (inout Float) -> Void
    ) {
        for buffer in buffers {
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = Int(buffer.mNumberChannels)
            for channel in 0..<channels { body(&samples[frame * channels + channel]) }
        }
    }
}
