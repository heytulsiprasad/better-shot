//
//  RecordingAudioMix.swift
//  BetterShot
//
//  Plays the tracks of a recording at the levels chosen in the studio. The
//  preview and every export use the same mix. A tap changes the samples,
//  because the volume of a mix ends at 100 % and cannot move a voice to both
//  sides.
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
    /// Nil when every track plays as it was recorded.
    static func make(
        tracks: [AVAssetTrack], sources: [RecordingAudioSource], levels: RecordingAudioLevels
    ) -> AVAudioMix? {
        guard levels != RecordingAudioLevels() else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = zip(tracks, sources).map { track, source in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = RecordingAudioEffect(
                gain: levels.gain(for: source.role), isMono: levels.isMono(source.role)
            ).makeTap()
            return parameters
        }
        return mix
    }
}

/// What happens to the samples of one track. The tap keeps it alive.
nonisolated private final class RecordingAudioEffect: Sendable {
    private let gain: Float
    private let isMono: Bool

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
            prepare: nil,
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else {
                    return
                }
                Unmanaged<RecordingAudioEffect>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue()
                    .apply(to: UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee)
            }
        )
        var tap: MTAudioProcessingTap?
        MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        if tap == nil { owned.release() }
        return tap
    }

    /// Taps get 32-bit float samples, with the sides in buffers of their own or taking turns in one.
    private func apply(to buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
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
