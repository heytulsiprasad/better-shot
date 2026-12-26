import Foundation

@main
struct RecordingAudioLevelsCheck {
    static func roles(_ channels: [Int], system: Bool, microphone: Bool) -> [RecordingAudioSource.Role] {
        RecordingAudioSource.sources(
            channelCounts: channels, recordsSystemAudio: system, recordsMicrophone: microphone
        ).map(\.role)
    }

    static func main() throws {
        precondition(roles([2, 1], system: true, microphone: true) == [.systemAudio, .microphone])
        precondition(roles([2], system: true, microphone: false) == [.systemAudio])
        precondition(roles([1], system: false, microphone: true) == [.microphone])
        precondition(roles([1], system: true, microphone: true) == [.microphone], "the system sound left no track")
        precondition(roles([2], system: true, microphone: true) == [.systemAudio], "the microphone left no track")
        precondition(roles([2, 2], system: false, microphone: true) == [.microphone, .microphone], "an imported movie")
        precondition(roles([2, 1], system: false, microphone: false) == [.systemAudio, .microphone], "a recovered recording")
        precondition(roles([2], system: false, microphone: false) == [.microphone])
        precondition(roles([], system: true, microphone: true).isEmpty)

        var levels = RecordingAudioLevels()
        precondition(levels.gain(for: .systemAudio) == 1 && levels.gain(for: .microphone) == 1, "recorded levels stay")
        levels.microphoneVolume = 2
        levels.isSystemMuted = true
        levels.isMicrophoneMono = true
        precondition(levels.gain(for: .microphone) == 2 && levels.gain(for: .systemAudio) == 0)
        precondition(levels.isMono(.microphone) && !levels.isMono(.systemAudio), "only the voice goes to both sides")
        levels.isSystemMuted = false
        precondition(levels.gain(for: .systemAudio) == 1, "muting keeps the volume")
        levels.systemVolume = 7
        levels.microphoneVolume = -1
        precondition(levels.gain(for: .systemAudio) == 2 && levels.gain(for: .microphone) == 0, "a damaged value stays in range")

        let stored = try JSONDecoder().decode(RecordingAudioLevels.self, from: JSONEncoder().encode(levels))
        precondition(stored == levels)
        print("each audio track gets its own level, and only the voice can go to both sides")
    }
}
