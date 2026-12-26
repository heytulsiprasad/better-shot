import Foundation

@main
struct RecordingMicrophoneActivityCheck {
    static func main() {
        // The meter follows the voice up at once and falls slowly.
        var voice = RecordingMicrophoneActivity(at: 10)
        voice.hear(1, at: 10.1)
        precondition(voice.level == 1, "full scale fills the meter")
        voice.hear(0.001, at: 10.2)
        precondition(abs(voice.level - 0.85) < 0.001, "it falls by 1.5 meters per second")
        voice.hear(0.1, at: 12)
        precondition(abs(voice.level - 0.6) < 0.001, "-20 dB is 60 % of the meter")
        voice.hear(0, at: 20)
        precondition(voice.level == 0)

        // Only a microphone without any sound counts as muted, not a quiet room.
        var room = RecordingMicrophoneActivity(at: 0)
        for tick in 0..<100 { room.hear(0.001, at: Double(tick) / 10) }
        precondition(!room.isSilent(at: 10))
        precondition(room.level == 0)

        var muted = RecordingMicrophoneActivity(at: 0)
        for tick in 10...50 { muted.hear(0, at: Double(tick) / 10) }
        precondition(!muted.isSilent(at: 3.9), "the first sample starts the clock")
        precondition(muted.isSilent(at: 4), "three seconds of zeros are silence")
        muted.hear(0.01, at: 5)
        precondition(!muted.isSilent(at: 5), "a sound ends it at once")

        // A microphone that never gives a sample gets time to start.
        let dead = RecordingMicrophoneActivity(at: 0)
        precondition(!dead.isSilent(at: 5.9) && dead.isSilent(at: 6))

        // Samples in an unknown format must not look like silence.
        var unknown = RecordingMicrophoneActivity(at: 0)
        for tick in 0..<100 { unknown.hear(nil, at: Double(tick) / 10) }
        precondition(!unknown.isSilent(at: 10) && unknown.level == 0)
        print("the meter follows the voice, and only a microphone without any sound counts as muted")
    }
}
