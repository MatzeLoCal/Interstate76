import GameController
import I76World

/// The person at the wheel: the car, the keys and the game controller.
struct Player {
    private let atStart: (drive: Drive, seat: DriversSeat?)
    private(set) var drive: Drive
    private var chase: ChaseCamera
    /// Nil if the car has no inside.
    private var ownSeat: DriversSeat?
    private var wantsInside: Bool
    private var keyboard = KeyboardDriver()
    private var heldButtons: Set<String> = []
    /// The notepad lies open. Time stands still meanwhile.
    private(set) var isReading = false
    /// The map of the area is shown in place of the game. Time stands still meanwhile, as in the original, which only
    /// lets a game over the network go on (0x4039e4).
    private(set) var isLookingAtMap = false
    /// The mission has a map that can be read.
    var hasMap = false
    /// The mission is won and the player wants to go on.
    private(set) var wantsNext = false
    /// The Escape pad is open. Time stands still meanwhile (0x495094).
    var isOnPad = false
    /// The Play Options as they stand; a mission that begins again takes them along, as the original keeps them for the
    /// whole game.
    private(set) var options: PlayOptions

    /// - start: another place than the mission's, for tests.
    /// - drive: goes on from there.
    /// - carried: what the car brings along from the last mission of the trip. Starting again brings it back.
    /// - options: the Play Options to play under.
    /// - Returns: nil if the mission has no car that can be driven.
    init?(_ scene: MissionScene, start: Transform? = nil, from drive: Drive? = nil, carried: TripCar? = nil, inside: Bool = true, options: PlayOptions = PlayOptions()) {
        guard var new = Drive(scene, start: start) else { return nil }
        if let carried { new.carry(carried) }
        new.apply(options)
        let drive = drive ?? new
        self.drive = drive
        self.options = options
        ownSeat = DriversSeat(scene)
        ownSeat?.advance(0, glance: DriversView.Glance(), in: drive)
        atStart = (new, ownSeat)
        wantsInside = inside
        chase = ChaseCamera(drive.car.pose, on: drive.ground)
    }

    /// The driver's seat while the player looks from it. Nobody sits in a car that has exploded.
    /// The scenes of the script are seen from elsewhere.
    var seat: DriversSeat? { wantsInside && !drive.isInScene && drive.car.condition.end != .exploded ? ownSeat : nil }

    /// The mirror key and the Escape pad's Rear Mirror turn the same byte (0x654b8d).
    var showsMirror: Bool {
        get { ownSeat?.showsMirror ?? false }
        set { ownSeat?.showsMirror = newValue }
    }

    var isPaused: Bool { isReading || isLookingAtMap || isOnPad || drive.outcome != nil }

    /// The Escape pad has changed the Play Options: they take effect at once (0x495b91, 0x495e6c).
    mutating func apply(_ options: PlayOptions) {
        self.options = options
        drive.apply(options)
    }

    /// The sounds made since the last call.
    mutating func takeNoises() -> [Noise] { drive.takeNoises() }
    mutating func takeFilm() -> String? { drive.takeFilm() }
    /// Something is shown that Return or Space ends.
    var isAsking: Bool { isPaused || drive.isInScene }

    /// What is on the notepad if it can be seen.
    /// - Parameter hasNext: another mission follows this one.
    func page(hasNext: Bool) -> NotepadPage.Content? {
        switch drive.outcome {
        // With a cheat on, a won mission does not count (0x40412f turns its end into 0x0b).
        case .won: .won(drive.notepad?.goals ?? [], hasNext: hasNext && !drive.hasCheated, cheated: drive.hasCheated)
        case .lost(let reason): .lost(reason)
        case nil: isReading ? .goals(drive.notepad?.goals ?? []) : nil
        }
    }

    var camera: Camera {
        if let scene = drive.scene { return Camera(scene, fieldOfView: Camera().fieldOfView) }
        return seat.map { Camera($0.eye(in: drive), fieldOfView: Cockpit.fieldOfView) } ?? chase.camera
    }

    enum Command: Equatable {
        case reverse, shiftUp, shiftDown, backToStart, inside, outside, changeView, mirror, notepad, map, poem
        /// Ends what is shown: a scene, the notepad, or a mission that is over.
        case goOn
        case nextWeapon, linkWeapons, special(Int), targetNearest, targetNext, targetAhead, dropTarget, radarRange
    }

    /// What fires for as long as it is held.
    struct Triggers {
        var fire = false
        /// One bit for each line of the dashboard.
        var rows: UInt8 = 0
        var horn = false
    }

    mutating func perform(_ command: Command) {
        // While the notepad lies there nobody drives.
        guard !isPaused || [.notepad, .map, .goOn, .backToStart].contains(command) else { return }
        switch command {
        case .notepad: if drive.outcome == nil, drive.notepad != nil, !isLookingAtMap { isReading.toggle() }
        // It opens while the game goes on, not over the notepad or a mission that is over (0x44f645).
        case .map: isLookingAtMap = isLookingAtMap ? false : hasMap && !isReading && drive.outcome == nil
        case .poem: drive.askForPoem()
        case .goOn:
            if isLookingAtMap { isLookingAtMap = false } else if isReading { isReading = false } else {
                switch drive.outcome {
                case .won: if drive.hasCheated { perform(.backToStart) } else { wantsNext = true }
                case .lost: perform(.backToStart)
                case nil: drive.pressKey()
                }
            }
        case .reverse: drive.reverse()
        case .shiftUp: drive.shiftUp()
        case .shiftDown: drive.shiftDown()
        case .backToStart:
            // Everything that was broken is whole again.
            drive = atStart.drive
            drive.apply(options)
            (isReading, isLookingAtMap, wantsNext) = (false, false, false)
            let showsMirror = ownSeat?.showsMirror ?? true
            ownSeat = atStart.seat
            ownSeat?.showsMirror = showsMirror
            chase = ChaseCamera(drive.car.pose, on: drive.ground)
        case .inside: wantsInside = true
        case .outside: wantsInside = false
        case .changeView: wantsInside.toggle()
        case .mirror: ownSeat?.showsMirror.toggle()
        case .nextWeapon: drive.nextWeapon()
        case .linkWeapons: drive.linkWeapons()
        case .special(let i): drive.useSpecial(i)
        case .targetNearest: drive.targetNearest()
        case .targetNext: drive.targetNext()
        case .targetAhead: drive.targetAhead()
        case .dropTarget: drive.dropTarget()
        case .radarRange: drive.switchRadarRange()
        }
    }

    /// For test pictures: "1:left:300,0:explode,3145:35750:blast:51" hits the left side of the first parked car, blows up
    /// the player's and damages the scenery at x 3145 and z 35750.
    mutating func harm(_ text: String) {
        let points: [String: SIMD3<Float>] = ["front": SIMD3(0, 0, 1), "back": SIMD3(0, 0, -1), "left": SIMD3(-1, 0, 0), "right": SIMD3(1, 0, 0), "top": SIMD3(0, 1, 0)]
        for order in text.split(separator: ",") {
            let words = order.split(separator: ":").map(String.init)
            guard words.count >= 2, let car = Int(words[0]) else { continue }
            if words.count == 4, words[2] == "blast", let x = Double(words[0]), let z = Double(words[1]), let amount = Int(words[3]) {
                drive.blast(at: SIMD3(x, 0, z), radius: 1, damage: amount)
            }
            if words[1] == "explode" { drive.blowUp(car: car) }
            if words.count == 3, let point = points[words[1]], let amount = Int(words[2]) { drive.hit(car: car, with: Blow(.collision, amount, at: point)) }
        }
    }

    mutating func advance(_ seconds: Float, keys: KeyboardDriver.Keys, triggers: Triggers = Triggers(), glance: DriversView.Glance = DriversView.Glance()) {
        var glance = glance
        let pad = GCController.current?.extendedGamepad
        if let pad { press(pad) }
        guard !isPaused else { return }
        var keyboard = keyboard
        let hand = seat?.hand
        drive.advance(seconds) { step in
            var controls = keyboard.update(keys, dt: step)
            (controls.fire, controls.rows, controls.hand, controls.horn) = (triggers.fire || pad?.rightShoulder.isPressed == true, triggers.rows, hand, triggers.horn)
            if let pad {
                let throttle = pad.rightTrigger.value - pad.leftTrigger.value, steering = -pad.leftThumbstick.xAxis.value
                if abs(throttle) > 0.02 { controls.throttle = throttle }
                // Squared, so that small movements of the stick steer gently.
                if abs(steering) > 0.08 { controls.steering = steering * abs(steering) }
                if pad.buttonA.isPressed { controls.handbrake = true }
            }
            return controls
        }
        self.keyboard = keyboard
        chase.follow(drive.shown.pose, on: drive.ground, seconds: seconds)
        if let stick = pad?.rightThumbstick {
            if abs(stick.xAxis.value) > 0.5 { (glance.left, glance.right) = (stick.xAxis.value < 0, stick.xAxis.value > 0) }
            if abs(stick.yAxis.value) > 0.5 { (glance.back, glance.down) = (stick.yAxis.value > 0, stick.yAxis.value < 0) }
        }
        ownSeat?.advance(seconds, glance: glance, in: drive)
    }

    /// Buttons act once when they go down.
    private mutating func press(_ pad: GCExtendedGamepad) {
        let buttons: [(String, Bool, Command)] = [
            ("A", pad.buttonA.isPressed && isAsking, .goOn), ("Options", pad.buttonOptions?.isPressed ?? false, .notepad),
            ("X", pad.buttonX.isPressed, .reverse), ("Menu", pad.buttonMenu.isPressed, .backToStart), ("Y", pad.buttonY.isPressed, .changeView),
            ("L", pad.leftShoulder.isPressed, .nextWeapon), ("B", pad.buttonB.isPressed, .linkWeapons),
            ("up", pad.dpad.up.isPressed, .targetAhead), ("right", pad.dpad.right.isPressed, .targetNext), ("down", pad.dpad.down.isPressed, .targetNearest),
            ("left", pad.dpad.left.isPressed, .dropTarget),
            ("1", pad.leftThumbstickButton?.isPressed ?? false, .special(0)), ("2", pad.rightThumbstickButton?.isPressed ?? false, .special(1)),
        ]
        for (name, down, command) in buttons {
            if down, heldButtons.insert(name).inserted { perform(command) }
            if !down { heldButtons.remove(name) }
        }
    }

    /// For the window: speed as on the car's own dial, and the gear.
    var status: String {
        let engine = drive.car.engine
        let gear = switch drive.car.selector {
        case .park: "P"
        case .reverse: "R"
        case .neutral: "N"
        case .drive: "D\(engine.gear)"
        case .third: "3 (\(engine.gear))"
        case .second: "2 (\(engine.gear))"
        }
        if isLookingAtMap { return "Map. Any key puts it away" }
        if isReading { return "Notepad. N puts it away" }
        switch drive.outcome {
        case .won: return "Mission accomplished"
        case .lost: return "Mission lost"
        case nil: if drive.isInScene { return "Space skips this scene" }
        }
        switch drive.car.condition.end {
        case .exploded: return "Car destroyed. Delete starts again"
        case .driverKilled: return "Driver killed. Delete starts again"
        case nil: return (["\(Int((drive.car.speed * 2.23694).rounded())) mph, gear \(gear)"] + (seat == nil ? weapons + damage : [])).joined(separator: ", ")
        }
    }

    /// The chosen weapons, for the view from outside.
    private var weapons: [String] {
        drive.car.armament.weapons.filter(\.isSelected).map { "\($0.definition.name) \($0.works ? "\($0.ammunition)" : "broken")" }
    }

    /// What is no longer whole, for the view from outside. Inside the dashboard shows it.
    private var damage: [String] {
        let condition = drive.car.condition
        var parts: [(String, Float)] = [("front", condition.share(of: .front)), ("left", condition.share(of: .left)), ("right", condition.share(of: .right)),
                                        ("back", condition.share(of: .back))]
        parts += [("engine", condition.engine.share), ("suspension", condition.suspension.share), ("brakes", condition.brakes.share)]
        let flat = condition.tyres.indices.filter { condition.isFlat($0) }.count
        return parts.filter { $0.1 < 1 }.map { "\($0.0) \(Int($0.1 * 100)) %" } + (flat > 0 ? ["\(flat) flat \(flat == 1 ? "tyre" : "tyres")"] : [])
    }
}
