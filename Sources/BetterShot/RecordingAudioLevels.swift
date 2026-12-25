//
//  RecordingAudioLevels.swift
//  BetterShot
//
//  How loud the system sound and the microphone of a recording play. The
//  footage keeps both as they were recorded.
//

import Foundation

/// What one audio track of a recording holds.
nonisolated struct RecordingAudioSource: Equatable, Sendable {
    enum Role: Sendable {
        case systemAudio, microphone
    }

    var role: Role
    var channels: Int

    /// The recorder writes the system sound first and the microphone after it. When it was asked for
    /// both and the file has one track, the microphone is the one with a single channel. The sound of
    /// an imported movie counts as a microphone, because a voice on one side is what needs help there.
    /// A recording that was recovered after a crash no longer knows what it was asked for.
    static func sources(
        channelCounts: [Int], recordsSystemAudio: Bool, recordsMicrophone: Bool
    ) -> [Self] {
        channelCounts.enumerated().map { index, channels in
            let isSystemAudio = switch (recordsSystemAudio, recordsMicrophone) {
            case (true, true): channelCounts.count > 1 ? index == 0 : channels > 1
            case (true, false): true
            case (false, true): false
            case (false, false): channelCounts.count > 1 && index == 0
            }
            return Self(role: isSystemAudio ? .systemAudio : .microphone, channels: channels)
        }
    }
}

nonisolated struct RecordingAudioLevels: Codable, Equatable, Sendable {
    static let volumeRange = 0.0...2.0

    var systemVolume = 1.0
    var microphoneVolume = 1.0
    var isSystemMuted = false
    var isMicrophoneMuted = false
    /// Puts a voice that was recorded on one side on both.
    var isMicrophoneMono = false

    func gain(for role: RecordingAudioSource.Role) -> Float {
        let (volume, isMuted) = role == .systemAudio
            ? (systemVolume, isSystemMuted)
            : (microphoneVolume, isMicrophoneMuted)
        return isMuted ? 0 : Float(min(max(volume, Self.volumeRange.lowerBound), Self.volumeRange.upperBound))
    }

    func isMono(_ role: RecordingAudioSource.Role) -> Bool {
        role == .microphone && isMicrophoneMono
    }
}
