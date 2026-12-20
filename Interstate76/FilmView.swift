import AVFAudio
import AppKit
import I76Formats
import MetalKit

/// Plays a film's sound as its frames are decoded. The first frame brings about a second of it ahead, so the sound
/// is always ahead of the pictures.
@MainActor
final class FilmSound {
    private let audio = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format: AVAudioFormat

    /// - Parameter isMute: for tests. Everything plays, but at no volume.
    init?(_ sound: Smacker.Sound, isMute: Bool) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sound.rate), channels: AVAudioChannelCount(sound.channels)) else { return nil }
        self.format = format
        audio.attach(node)
        audio.connect(node, to: audio.mainMixerNode, format: format)
        node.volume = isMute ? 0 : 1
        // Started before the first frame, so that the sound begins with it.
        audio.prepare()
        do { try audio.start() } catch { return nil }
    }

    /// - Parameter samples: the channels in turn.
    func play(_ samples: [Int16]) {
        let channels = Int(format.channelCount), count = samples.count / channels
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let data = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<channels {
            for i in 0..<count { data[channel][i] = Float(samples[i * channels + channel]) / 32768 }
        }
        node.scheduleBuffer(buffer)
        if !node.isPlaying { node.play() }
    }

    func stop() {
        node.stop()
        audio.stop()
    }
}

/// Shows a Smacker film from smk/ as large as the window allows, black around it. As in the original (0x404830),
/// Escape or a click of the left mouse button ends it; other keys do nothing.
@MainActor
final class FilmView: MTKView, MTKViewDelegate {
    let name: String
    private var decoder: Smacker.Decoder
    let picture: ShellRenderer
    private let sound: FilmSound?
    private var colours: [UInt8] = []
    /// When the first frame was shown.
    private var start: CFTimeInterval?
    private let finished: (FilmView) -> Void
    private var isOver = false
    /// Pictures drawn, for test runs.
    private(set) var frames = 0

    /// - Parameter finished: called once, when the film is over or the player ends it.
    init(device: MTLDevice, film: Smacker, name: String, isMute: Bool, finished: @escaping (FilmView) -> Void) throws {
        self.name = name
        decoder = Smacker.Decoder(film)
        picture = try ShellRenderer(device: device, width: film.width, height: film.height)
        sound = film.sound.flatMap { FilmSound($0, isMute: isMute) }
        self.finished = finished
        super.init(frame: .zero, device: device)
        colorPixelFormat = ShellRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { end() }
    }

    override func mouseDown(with event: NSEvent) { end() }

    /// Where the film is, for test runs.
    var status: String { "\(name) at frame \(decoder.next) of \(decoder.film.frameCount)" }

    /// Stops the film and its sound and says so, once.
    /// - Parameter telling: false when something else takes the film's place.
    func end(telling: Bool = true) {
        guard !isOver else { return }
        isOver = true
        isPaused = true
        sound?.stop()
        if telling { finished(self) }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard !isOver else { return }
        let now = CACurrentMediaTime(), start = self.start ?? now
        self.start = start
        let film = decoder.film
        // Every frame is decoded, also those that are late, since each builds on the one before.
        let due = Int((now - start) / film.frameDuration)
        do {
            var isNew = false
            while decoder.next <= due, try decoder.decodeNext() {
                sound?.play(decoder.sound)
                isNew = true
            }
            if isNew {
                decoder.colours(into: &colours)
                picture.show(rgba: colours)
            }
        } catch {
            FileHandle.standardError.write(Data("film \(name) broke off at frame \(decoder.next - 1): \(error)\n".utf8))
            return end()
        }
        if decoder.isOver, now - start >= Double(film.frameCount) * film.frameDuration { return end() }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let commands = picture.queue.makeCommandBuffer() else { return }
        picture.draw(pass, size: drawableSize, in: commands)
        commands.present(drawable)
        commands.commit()
        frames += 1
    }
}
