import AppKit
import I76Formats
import I76World
import MetalKit

/// Shows a mission, with the player in their car.
///
/// Driving: arrow keys or W A S D, Z is the handbrake, Tab changes to reverse and back, comma and period move the lever of
/// the gearbox, Delete goes back to the start. F1 is the view from the driver's seat, F2 the one from outside, V changes
/// between them. The number pad's arrows or U I O and K look around, the key below Escape folds the mirror away.
/// Weapons: Space fires, Enter takes the next weapon, L links those of one kind, 1 to 5 fire single ones, 6 to 8 switch the
/// specials. T takes the nearest car as target, E the next one, Q the one ahead, Y none. R changes the range of the radar.
/// N opens the notepad with the goals. Space, Return or Escape end a scene or close the notepad. M shows the map of the
/// area until any key is pressed. Escape otherwise opens the pad of the original, which the mouse or the arrows, Tab,
/// Space, Return and Escape work.
@MainActor
final class GameView: MTKView, MTKViewDelegate {
    var renderer: SceneRenderer?
    var scene: MissionScene?
    var camera = Camera()
    var player: Player?
    /// Called a few times per second with the speed and gear.
    var showStatus: ((String?) -> Void)?
    private var lastStatus: CFTimeInterval = 0
    /// Presses keys like a person would: through the window.
    private var script: DriveScript?
    private var scriptKeys: Set<UInt16> = []

    private var pressed: Set<UInt16> = []
    /// The actions' keys, as Control Configuration last set them.
    var keyboard = Keyboard(.standard)
    private var holding = Keyboard.Holding()
    private var lastFrame: CFTimeInterval?
    /// Frames shown since the start.
    private(set) var frames = 0
    private let notepad = NotepadView(frame: .zero)
    let map: MapView
    let pad = EscapePadView(frame: .zero)
    /// The pad as it was last closed: each page keeps its selected line.
    private var lastPad: EscapePad?
    /// The Play Options when the pad was opened.
    private var optionsBefore: PlayOptions?
    /// Graphic Detail and Audio Control as the game plays them, and as they were when the pad was opened.
    private(set) var settings = Settings()
    private var settingsBefore: Settings?
    /// The mission belongs to a trip, so that Reconfigure can go back to the screens before it.
    var isTrip = false
    /// What a line of the pad did that leaves the mission or that the pad cannot do itself.
    var padAnswered: ((EscapePad.Outcome) -> Void)?
    /// The pad has changed the Play Options; they are kept when it closes (0x495195).
    var keepOptions: ((PlayOptions) -> Void)?
    /// The same for Graphic Detail and Audio Control.
    var keepSettings: ((Settings) -> Void)?
    /// Told when the map has been shown, for test runs.
    var mapShown: ((MapView) -> Void)?
    private(set) var radio: RadioPlayer?
    private(set) var sounds: SoundPlayer?
    /// Opens the mission after this one. Nil if there is none.
    private var openNext: (() -> Void)?
    /// Plays a film that the mission's script asks for; the game holds meanwhile.
    var playFilm: ((String) -> Void)?
    /// A frame that was already on its way when the view was paused is not drawn: it would start the music again.
    private var isHeld = false

    init(device: MTLDevice) {
        map = MapView(device: device)
        super.init(frame: .zero, device: device)
        colorPixelFormat = SceneRenderer.colorFormat
        depthStencilPixelFormat = SceneRenderer.depthFormat
        sampleCount = SceneRenderer.samples
        clearDepth = 0
        // The game's colours are meant for the screen as they are.
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        delegate = self
        addSubview(notepad)
        addSubview(map)
        addSubview(pad)
        pad.answered = { [weak self] in self?.padActed($0) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let key = Key.place(event)
        holding = Keyboard.Holding(shift: event.modifierFlags.contains(.shift), control: event.modifierFlags.contains(.control))
        if pad.isOpen {
            // 0x496e10 takes no key twice while it is held.
            if !event.isARepeat, let padKey = Key.pad[key] { pad.key(padKey) }
        } else if player?.isLookingAtMap == true {
            // Any key puts the map away (0x49d0e2).
            if !event.isARepeat { player?.perform(.map) }
        } else if Key.goOn.contains(key), player?.isAsking == true {
            if !event.isARepeat { player?.perform(.goOn) }
        } else if key == Key.escape {
            if !event.isARepeat { openPad() }
        } else if keyboard.commands[key] != nil {
            if !event.isARepeat, let command = keyboard.command(key, holding) { player?.perform(command) }
        } else if keyboard.held.contains(key) {
            pressed.insert(key)
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) { pressed.remove(Key.place(event)) }

    /// Shift and Control hold most actions back; they can also be an action's own key.
    override func flagsChanged(with event: NSEvent) {
        holding = Keyboard.Holding(shift: event.modifierFlags.contains(.shift), control: event.modifierFlags.contains(.control))
        let flag: NSEvent.ModifierFlags = [56, 60].contains(event.keyCode) ? .shift : [59, 62].contains(event.keyCode) ? .control : []
        guard !flag.isEmpty, !pad.isOpen, player?.isLookingAtMap != true else { return }
        let isDown = event.modifierFlags.contains(flag)
        if keyboard.held.contains(event.keyCode) {
            if isDown { pressed.insert(event.keyCode) } else { pressed.remove(event.keyCode) }
        } else if isDown, let command = keyboard.command(event.keyCode, holding) {
            player?.perform(command)
        }
    }


    override func resignFirstResponder() -> Bool {
        releaseKeys()
        return super.resignFirstResponder()
    }

    /// Puts the player into the car of a new mission.
    /// - Parameters:
    ///   - drive: goes on from there.
    ///   - next: opens the mission that follows.
    ///   - carried: what the car brings along from the last mission of the trip.
    ///   - options: the Play Options to play under.
    ///   - settings: Graphic Detail and Audio Control.
    func show(_ scene: MissionScene, _ renderer: SceneRenderer, files: GameFiles, script: DriveScript?, harm: String? = nil, inside: Bool = true, isMute: Bool = false, from drive: Drive? = nil,
              carried: TripCar? = nil, options: PlayOptions = PlayOptions(), settings: Settings = Settings(), next: (() -> Void)?) {
        self.scene = scene
        self.renderer = renderer
        player = Player(scene, from: drive, carried: carried, inside: inside, options: options)
        if let harm { player?.harm(harm) }
        self.script = script
        openNext = next
        radio?.stop()
        radio = RadioPlayer(files: files, isMute: isMute)
        sounds?.stop()
        sounds = SoundPlayer(files: files, track: scene.mission.world.musicTrack, isMute: isMute)
        notepad.page = NotepadPage(files: files, palette: scene.palette)
        notepad.content = nil
        pad.page = EscapePadPage(files: files, palette: scene.palette)
        pad.close()
        optionsBefore = nil
        settingsBefore = nil
        apply(settings)
        map.load(scene.mission.world.map, files: files, palette: scene.palette)
        player?.hasMap = map.picture != nil
        lastFrame = nil
        releaseKeys()
        camera = player?.camera ?? Camera(behind: scene.playerStart)
    }

    /// Key releases do not arrive while another window is in front.
    func releaseKeys() {
        pressed = []
        holding = Keyboard.Holding()
    }

    // MARK: Escape pad

    /// Command 0x22 (0x495070): the game stands still under the pad.
    func openPad() {
        guard var player, !pad.isOpen else { return }
        // The mirror key turns the pad's Rear Mirror: off, or on as Low if it was off.
        if player.showsMirror != (settings[.mirror] != 0) { settings[.mirror] = player.showsMirror ? 1 : 0 }
        var opened = lastPad ?? EscapePad(options: player.options, settings: settings, isTrip: isTrip, resolutions: window?.resolutions ?? Settings.offered)
        opened.reopen(options: player.options, settings: settings, resolutions: window?.resolutions ?? Settings.offered)
        optionsBefore = player.options
        settingsBefore = settings
        player.isOnPad = true
        self.player = player
        releaseKeys()
        pad.open(opened)
    }

    /// The pad closes and the game goes on; the Play Options and the settings are kept if they changed, and the screen
    /// takes the resolution chosen (0x495170).
    private func closePad() {
        lastPad = pad.pad
        if let chosen = pad.pad?.resolution, chosen != settings[.resolution] {
            settings[.resolution] = chosen
            window?.show(resolution: chosen)
        }
        pad.close()
        player?.isOnPad = false
        if let options = player?.options, options != optionsBefore { keepOptions?(options) }
        if settings != settingsBefore { keepSettings?(settings) }
        (optionsBefore, settingsBefore) = (nil, nil)
    }

    private func padActed(_ outcome: EscapePad.Outcome?) {
        // The switches, the difficulty and the settings take effect as the pad sets them.
        if let options = pad.pad?.options, options != player?.options { player?.apply(options) }
        if let changed = pad.pad?.settings, changed != settings { apply(changed) }
        guard let outcome else { return }
        if case .hear(let name, let item) = outcome {
            return sounds?.hear(name, volume: item == .voices ? settings.voiceVolume : settings.effectsVolume) ?? ()
        }
        closePad()
        switch outcome {
        case .resume, .hear: break
        // The mission begins again with the car as it came (0x404688).
        case .replay: player?.perform(.backToStart)
        case .reconfigure, .abortMission, .exitGame: padAnswered?(outcome)
        }
    }

    /// To the game: the picture, the sound and the mirror.
    private func apply(_ settings: Settings) {
        self.settings = settings
        renderer?.graphics = settings
        sounds?.settings = settings
        radio?.voiceVolume = settings.voiceVolume
        radio?.effectsVolume = settings.effectsVolume
        player?.showsMirror = settings[.mirror] != 0
    }

    /// While something else is shown: nothing moves and nothing is heard, until `goOn`.
    func hold() {
        isHeld = true
        isPaused = true
        releaseKeys()
        sounds?.pause()
        radio?.pause()
    }

    func goOn() {
        isHeld = false
        isPaused = false
    }

    private func press(_ keys: Set<UInt16>) {
        for (changed, type) in [(keys.subtracting(scriptKeys), NSEvent.EventType.keyDown), (scriptKeys.subtracting(keys), .keyUp)] {
            for key in changed {
                guard let window, let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key) else { continue }
                window.sendEvent(event)
            }
        }
        scriptKeys = keys
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// For test runs.
    var notepadStatus: String { notepad.isHidden ? "no notepad" : "notepad drawn: \(notepad.layer?.contents != nil), \(notepad.frame) of \(bounds)" }

    func draw(in view: MTKView) {
        guard !isHeld else { return }
        let now = CACurrentMediaTime()
        let seconds = Float(min(now - (lastFrame ?? now), 0.1))
        lastFrame = now
        if let keys = script?.next(Double(seconds)) { press(keys) }
        player?.advance(seconds, keys: keyboard.driving(pressed, holding), triggers: keyboard.firing(pressed, holding), glance: keyboard.looking(pressed, holding))
        if let player { camera = player.camera }
        radio?.follow(player)
        if let film = player?.takeFilm(), let playFilm {
            playFilm(film)
            return
        }
        let noises = player?.takeNoises() ?? []
        sounds?.follow(player, noises: noises, camera: camera, seconds)
        notepad.content = player?.page(hasNext: openNext != nil)
        let isLookingAtMap = player?.isLookingAtMap ?? false
        if map.isShown != isLookingAtMap {
            map.isShown = isLookingAtMap
            if isLookingAtMap { mapShown?(map) }
        }
        if player?.wantsNext == true {
            // Asked once. If nothing follows after all, the mission starts again.
            if let next = openNext {
                openNext = nil
                return next()
            }
            player?.perform(.backToStart)
        }
        if now - lastStatus > 0.1 {
            lastStatus = now
            showStatus?(player?.status)
        }
        // The world is not drawn behind the map (0x403eca).
        guard !isLookingAtMap, let renderer, let pass = currentRenderPassDescriptor, let commands = renderer.makeCommandBuffer() else { return }
        renderer.draw(camera: camera, drive: player?.drive, seat: player?.seat, size: SIMD2(Int(drawableSize.width), Int(drawableSize.height)), pass: pass, in: commands)
        if let currentDrawable { commands.present(currentDrawable) }
        commands.commit()
        frames += 1
    }
}

extension NSWindow {
    /// The resolutions of Graphic Detail that fit on the screen: the window's inside, or the whole screen in full screen.
    var resolutions: Set<Int> {
        guard let screen else { return Settings.offered }
        let room = styleMask.contains(.fullScreen) ? screen.frame.size : contentRect(forFrameRect: screen.visibleFrame).size
        return Settings.offered.filter {
            CGFloat(Settings.resolutions[$0].width) <= room.width && CGFloat(Settings.resolutions[$0].height) <= room.height
        }
    }

    /// The window's inside takes the size of the resolution, its top left corner staying. In full screen nothing changes.
    func show(resolution: Int) {
        guard !styleMask.contains(.fullScreen), Settings.resolutions.indices.contains(resolution) else { return }
        let mode = Settings.resolutions[resolution]
        guard mode.width > 0 else { return }
        var frame = frameRect(forContentRect: NSRect(x: 0, y: 0, width: mode.width, height: mode.height))
        frame.origin = NSPoint(x: self.frame.minX, y: self.frame.maxY - frame.height)
        setFrame(frame, display: true)
    }
}
