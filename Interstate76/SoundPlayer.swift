import AVFAudio
import I76Formats
import I76World
import simd

/// Plays the sounds of the drive where they happen, and the music of the mission. The rules are in Claude/Docs/SOUND.md.
@MainActor
final class SoundPlayer {
    /// As the original's DirectSound3D buffers: full loudness within 10 m, then the inverse of the distance, and no
    /// quieter beyond 400 m (0x421900).
    private static let near: Float = 10, far: Float = 400
    /// The original leaves out sounds farther than this from the listener (0x421b40).
    private static let earshot = 600.0
    /// The player's own engine plays at volume 79 of 100, all others at 100 (0x424d20).
    private static let ownEngine = loudness(ofVolume: 79)
    /// How many engines are heard at once, the nearest, and how many other sounds.
    private static let engineVoices = 8, shortVoices = 24
    /// Everything is turned into this before it plays.
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!

    private struct Sample {
        let buffer: AVAudioPCMBuffer
        /// Of the recording, before it was turned into `format`.
        let rate: Double
        let seconds: Double
    }

    private final class Voice {
        let node = AVAudioPlayerNode()
        var name = ""
        var source = Noise.Source.place(.zero)
        var near: Float = 10
        /// On the clock of the player, when what it plays is over.
        var ends = 0.0
        var repeats = Noise.Repeat.never
        /// It has been made again while it played, so it plays once more after the end.
        var again = false
        /// For sounds that loop while they are made: the last time.
        var made = 0.0
    }

    private let files: GameFiles
    private let audio = AVAudioEngine()
    private let space = AVAudioEnvironmentNode()
    private var samples: [String: Sample?] = [:]
    private var engines: [Int: Voice] = [:]
    private var spareEngines: [Voice] = []
    private var shorts: [Voice] = []
    private let skid = Voice()
    private var isSkidding = false
    private var music: AVAudioPlayer?
    private let track: Int
    private let isMute: Bool
    /// The two sounds of the map while it is shown (0x49cfc1, 0x49cfd1).
    private var mapSounds: [AVAudioPlayer]?
    private static let mapSoundNames = ["cmap2.wav", "gdsgc26.wav"]
    /// Seconds of sound so far; it stands still while the game does.
    private var clock = 0.0
    private var driveTime = 0.0
    /// The player's engine has been heard starting.
    private var hasStarted = false
    private var listener = SIMD3<Double>.zero
    private(set) var heard = 0
    /// Audio Control of the Escape pad: the levels of music and effects, and how many sounds play at once.
    var settings = Settings() { didSet { setLevels() } }
    /// The sound that a changed level is heard at.
    private var levelSample: AVAudioPlayer?

    /// - Parameters:
    ///   - track: the mission's track of the CD.
    ///   - isMute: for tests. Everything plays, but at no volume.
    init(files: GameFiles, track: Int, isMute: Bool) {
        self.files = files
        self.track = track
        self.isMute = isMute
        audio.attach(space)
        audio.connect(space, to: audio.mainMixerNode, format: nil)
        let distance = space.distanceAttenuationParameters
        distance.distanceAttenuationModel = .inverse
        distance.referenceDistance = SoundPlayer.near
        distance.maximumDistance = SoundPlayer.far
        distance.rolloffFactor = 1
        space.reverbParameters.enable = false
        var voices = [skid]
        for _ in 0..<SoundPlayer.shortVoices { shorts.append(Voice()) }
        for _ in 0...SoundPlayer.engineVoices { spareEngines.append(Voice()) }
        voices += shorts + spareEngines
        for voice in voices {
            audio.attach(voice.node)
            audio.connect(voice.node, to: space, format: SoundPlayer.format)
            voice.node.renderingAlgorithm = .equalPowerPanning
        }
        audio.mainMixerNode.outputVolume = isMute ? 0 : 1
        audio.prepare()
        if let url = files.music(track: track), let player = try? AVAudioPlayer(contentsOf: url) {
            player.numberOfLoops = -1
            player.prepareToPlay()
            music = player
        }
        setLevels()
    }

    private func setLevels() {
        audio.mainMixerNode.outputVolume = isMute ? 0 : settings.effectsVolume
        music?.volume = isMute ? 0 : settings.musicVolume
        mapSounds?.forEach { $0.volume = isMute ? 0 : settings.effectsVolume }
    }

    /// A level was changed on the pad, while the game stands still (0x423540, 0x4235a0).
    func hear(_ name: String, volume: Float) {
        levelSample?.stop()
        levelSample = (try? files.sound(name)).flatMap { try? AVAudioPlayer(data: Data($0)) }
        levelSample?.volume = isMute ? 0 : volume
        levelSample?.play()
    }

    /// Call it once per frame.
    func follow(_ player: Player?, noises: [Noise], camera: Camera, _ seconds: Float) {
        guard let player else { return stop() }
        // The map stops the music and plays its own sounds; putting it away stops them and the music goes on (0x49cdf0).
        if player.isLookingAtMap != (mapSounds != nil) {
            mapSounds?.forEach { $0.stop() }
            mapSounds = nil
            if player.isLookingAtMap {
                music?.pause()
                mapSounds = SoundPlayer.mapSoundNames.compactMap { name in (try? files.sound(name)).flatMap { try? AVAudioPlayer(data: Data($0)) } }
                for sound in mapSounds ?? [] {
                    sound.volume = isMute ? 0 : settings.effectsVolume
                    sound.play()
                }
            }
        }
        if !player.isLookingAtMap, music?.isPlaying == false { music?.play() }
        if player.isPaused {
            if audio.isRunning { audio.pause() }
            return
        }
        if !audio.isRunning { try? audio.start() }
        let drive = player.drive
        // The mission has begun anew.
        if drive.time < driveTime { silence() }
        driveTime = drive.time
        clock += Double(seconds)
        listener = camera.position
        space.listenerPosition = point(camera.position, near: SoundPlayer.near)
        space.listenerVectorOrientation = AVAudio3DVectorOrientation(forward: vector(camera.forward), up: vector(camera.up))

        if !hasStarted, let starter = drive.starter { make(Noise(name: starter, source: .inside), in: drive) }
        hasStarted = true
        hearEngines(drive)
        hearSkid(drive)
        for noise in noises { make(noise, in: drive) }
        for voice in shorts where voice.ends > clock {
            switch voice.source {
            case .car(let i): if let place = drive.place(of: i) { voice.node.position = point(place, near: voice.near) }
            case .inside: voice.node.position = point(listener, near: SoundPlayer.near)
            case .place: break
            }
            if voice.repeats == .whileMade, !Noise.isKept(madeAt: voice.made, now: clock) {
                voice.node.stop()
                voice.ends = clock
            } else if voice.again, voice.ends - clock < 0.25, let sample = sample(voice.name) {
                voice.node.scheduleBuffer(sample.buffer)
                voice.ends += sample.seconds
                voice.again = false
            }
        }
    }

    /// For test runs.
    var status: String {
        "\(engines.count) engines, \(shorts.count { $0.ends > clock }) other sounds, \(heard) heard, music \(music.map { $0.isPlaying ? "track \(track) plays" : "rests" } ?? "none")"
            + (mapSounds.map { ", \($0.count) sounds of the map" } ?? "")
    }

    func stop() {
        mapSounds?.forEach { $0.stop() }
        mapSounds = nil
        music?.stop()
        silence()
        audio.stop()
    }

    /// Until `follow` is called again.
    func pause() {
        mapSounds?.forEach { $0.pause() }
        music?.pause()
        if audio.isRunning { audio.pause() }
    }

    // MARK: Engines and tyres

    private func hearEngines(_ drive: Drive) {
        let near = drive.engineNoises.filter { simd_distance($0.place, listener) < SoundPlayer.earshot }
            .sorted { $0.car == 0 || $1.car != 0 && simd_distance($0.place, listener) < simd_distance($1.place, listener) }
            .prefix(settings.channels == 0 ? 0 : SoundPlayer.engineVoices)
        let heard = Set(near.map(\.car))
        for (car, voice) in engines where !heard.contains(car) {
            voice.node.stop()
            spareEngines.append(voice)
            engines[car] = nil
        }
        for engine in near {
            guard let name = engine.sound.loop, let sample = sample(name) else { continue }
            let voice: Voice
            if let playing = engines[engine.car] { voice = playing } else {
                guard let spare = spareEngines.popLast() else { continue }
                voice = spare
                engines[engine.car] = voice
                voice.node.scheduleBuffer(sample.buffer, at: nil, options: [.loops, .interrupts])
                voice.node.play()
            }
            voice.node.position = point(engine.place, near: SoundPlayer.near)
            voice.node.rate = min(max(engine.pitch(recordedAt: sample.rate), 0.5), 2)
            voice.node.volume = engine.car == 0 ? SoundPlayer.ownEngine : 1
        }
    }

    /// Only the player's car is heard skidding (0x4230fd).
    private func hearSkid(_ drive: Drive) {
        let car = drive.car, skids = car.skidding && !car.airborne && car.condition.end == nil && car.speed > 1 && settings.channels > 0
        if skids, !isSkidding, let sample = sample("vskid.wav") {
            skid.node.scheduleBuffer(sample.buffer, at: nil, options: [.loops, .interrupts])
            skid.node.play()
        } else if !skids, isSkidding {
            skid.node.stop()
        }
        isSkidding = skids
        if skids { skid.node.position = point(car.pose.position, near: SoundPlayer.near) }
    }

    // MARK: Other sounds

    private func make(_ noise: Noise, in drive: Drive) {
        let place: SIMD3<Double>
        switch noise.source {
        case .car(let i):
            guard let at = drive.place(of: i) else { return }
            place = at
        case .place(let at): place = at
        case .inside: place = listener
        }
        guard simd_distance(place, listener) < SoundPlayer.earshot, let sample = sample(noise.name) else { return }
        if noise.repeats != .never, let playing = shorts.first(where: { $0.ends > clock && $0.name == noise.name && $0.source == noise.source }) {
            if noise.repeats == .whileMade { playing.made = clock } else { playing.again = true }
            return
        }
        // A free voice, or the one that would end first; no more at once than the pad's Number Of Channels.
        let usable = shorts.prefix(settings.channels)
        guard let voice = usable.first(where: { $0.ends <= clock }) ?? usable.min(by: { $0.ends < $1.ends }) else { return }
        (voice.name, voice.source, voice.near, voice.repeats, voice.again, voice.made) = (noise.name, noise.source, noise.near, noise.repeats, false, clock)
        // One that loops plays until it is no longer made.
        let loops = noise.repeats == .whileMade
        voice.ends = loops ? .infinity : clock + sample.seconds
        voice.node.position = point(place, near: noise.near)
        voice.node.scheduleBuffer(sample.buffer, at: nil, options: loops ? [.loops, .interrupts] : .interrupts)
        if !voice.node.isPlaying { voice.node.play() }
        heard += 1
    }

    private func silence() {
        for voice in shorts + [skid] + Array(engines.values) {
            voice.node.stop()
            voice.ends = 0
            voice.again = false
        }
        spareEngines += engines.values
        engines = [:]
        isSkidding = false
        hasStarted = false
    }

    // MARK: Space

    /// The world is left-handed and the space of the sound right-handed, so z turns round. A sound that is loud within
    /// `near` metres is moved closer to the listener, as if it were loud within 10.
    private func point(_ place: SIMD3<Double>, near: Float) -> AVAudio3DPoint {
        let moved = listener + (place - listener) * Double(SoundPlayer.near / near)
        return AVAudio3DPoint(x: Float(moved.x), y: Float(moved.y), z: Float(-moved.z))
    }

    private func vector(_ v: SIMD3<Float>) -> AVAudio3DVector { AVAudio3DVector(x: v.x, y: v.y, z: -v.z) }

    // MARK: Samples

    private func sample(_ name: String) -> Sample? {
        if let known = samples[name] { return known }
        let made = makeSample(name)
        samples[name] = made
        return made
    }

    /// Turned into the one format of the player, its rate by straight lines between the samples.
    private func makeSample(_ name: String) -> Sample? {
        guard let wave = try? Wave(try files.sound(name)), !wave.samples.isEmpty else { return nil }
        let rate = SoundPlayer.format.sampleRate, count = max(Int(Double(wave.samples.count) * rate / wave.rate), 1)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: SoundPlayer.format, frameCapacity: AVAudioFrameCount(count)), let out = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        let step = wave.rate / rate, last = wave.samples.count - 1
        for i in 0..<count {
            let at = Double(i) * step, k = min(Int(at), last), t = Float(at - Double(k))
            out[i] = wave.samples[k] * (1 - t) + wave.samples[min(k + 1, last)] * t
        }
        return Sample(buffer: buffer, rate: wave.rate, seconds: Double(count) / rate)
    }
}
