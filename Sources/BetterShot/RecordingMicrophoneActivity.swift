//
//  RecordingMicrophoneActivity.swift
//  BetterShot
//
//  How loud a microphone is, and whether it gives any sound at all.
//

import Foundation

nonisolated struct RecordingMicrophoneActivity: Equatable, Sendable {
    /// A muted microphone gives zeros. Even the quietest room is several times louder than this.
    static let silence: Float = 0.000_3
    static let patience: TimeInterval = 3
    /// A wireless headset needs seconds before its first sample.
    static let startUp: TimeInterval = 3

    /// Decibels at the empty end of the meter.
    private static let floor = -50.0
    /// How fast the meter empties, in whole meters per second.
    private static let fall = 1.5

    /// How much of the meter is filled, from 0 to 1.
    private(set) var level = 0.0
    private var hasSamples = false
    private var heardAt: TimeInterval
    private var updatedAt: TimeInterval

    init(at time: TimeInterval) {
        heardAt = time + Self.startUp
        updatedAt = time
    }

    /// `peak` is the highest sample, or nil when the format of the samples is unknown.
    mutating func hear(_ peak: Float?, at time: TimeInterval) {
        if !hasSamples || peak.map({ $0 >= Self.silence }) ?? true { heardAt = time }
        hasSamples = true
        let loudness = peak.map { $0 > 0 ? 1 - 20 * log10(Double($0)) / Self.floor : 0 } ?? 0
        level = min(1, max(0, loudness, level - (time - updatedAt) * Self.fall))
        updatedAt = time
    }

    func isSilent(at time: TimeInterval) -> Bool {
        time - heardAt >= Self.patience
    }
}
