import AVFAudio
import I76Formats
import I76World

/// Plays what is said over the radio, and the pencil on the notepad.
@MainActor
final class RadioPlayer {
    private let files: GameFiles
    private let isMute: Bool
    private var voice: AVAudioPlayer?
    /// Of the Escape pad's Audio Control: the voices, and the pencil, which is an effect.
    var voiceVolume: Float = 1 { didSet { voice?.volume = isMute ? 0 : voiceVolume } }
    var effectsVolume: Float = 1 { didSet { pencil?.volume = isMute ? 0 : effectsVolume } }
    private let pencil: AVAudioPlayer?
    /// The message that `voice` speaks.
    private var message = 0
    private var notes = 0
    private var time = 0.0
    private var wasReading = false

    /// - Parameter isMute: for tests. Everything plays, but at no volume.
    init(files: GameFiles, isMute: Bool) {
        self.files = files
        self.isMute = isMute
        pencil = (try? files.sound("cnote")).flatMap { try? AVAudioPlayer(data: Data($0)) }
        pencil?.volume = isMute ? 0 : effectsVolume
        // So that the first sound does not hold up the picture.
        pencil?.prepareToPlay()
    }

    /// Call it once per frame.
    func follow(_ player: Player?) {
        // The mission has begun anew, and its messages count from 1 again.
        let now = player?.drive.time ?? 0
        if now < time { stop() }
        time = now
        let playing = player?.drive.radio?.playing
        if playing?.number ?? 0 != message {
            message = playing?.number ?? 0
            voice?.stop()
            voice = playing.flatMap { try? files.sound($0.clip) }.flatMap { try? AVAudioPlayer(data: Data($0)) }
            voice?.volume = isMute ? 0 : voiceVolume
            voice?.play()
        }
        if let voice {
            let isPaused = player?.isPaused ?? true
            if isPaused, voice.isPlaying { voice.pause() } else if !isPaused, !voice.isPlaying, voice.currentTime > 0 { voice.play() }
        }
        let notes = player?.drive.notepad?.notes ?? 0, isReading = player?.isReading ?? false
        if notes > self.notes || wasReading && !isReading { pencil?.play() }
        (self.notes, wasReading) = (notes, isReading)
    }

    /// For test runs.
    var status: String {
        guard let voice else { return "the radio is silent" }
        return "message \(message) \(voice.isPlaying ? "plays" : "rests") at \(String(format: "%.1f of %.1f", voice.currentTime, voice.duration)) s"
    }

    /// Until `follow` is called again.
    func pause() { voice?.pause() }

    func stop() {
        voice?.stop()
        (voice, message, notes, wasReading) = (nil, 0, 0, false)
    }
}
