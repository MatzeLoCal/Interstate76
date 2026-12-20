import I76Formats
import simd

/// The script of a mission with everything it needs to run: what it speaks of, its radio, its notepad and its camera.
/// The meaning of its commands was read from the original (0x412ce0); Claude/Docs/SCRIPTS.md lists them.
public struct SceneScript: Sendable {
    public let script: Script
    public let assignment: Assignment
    /// Who or what each of the script's things is.
    public let actors: [Actor]
    /// How long each message takes, in seconds. Nil for those that the installation does not have.
    public let clips: [Double?]
    /// The same for the poems of Taurus and what belongs to them, by name.
    let poetry: [String: Double]

    public init(_ script: Script, assignment: Assignment, actors: [Actor], clips: [Double?], poetry: [String: Double] = [:]) {
        self.script = script
        self.assignment = assignment
        self.actors = actors
        self.clips = clips
        self.poetry = poetry
    }
}

struct MissionScript: Sendable {
    let scene: SceneScript
    private let commands: [ScriptCommand?]
    private(set) var machine: ScriptMachine
    /// Who the script's numbers stand for. Grows when a command finds somebody new.
    fileprivate(set) var things: [Actor]
    var radio = Radio()
    var poetry = Poetry()
    fileprivate(set) var notepad: Notepad
    var view = SceneView()
    /// Which reason it was if the mission is lost.
    fileprivate var reason: Int?
    fileprivate var ending: (time: Double, isWon: Bool)?
    fileprivate(set) var outcome: Outcome?
    /// How often it has run.
    private(set) var runs = 0
    /// A key was pressed since it last ran.
    var keyWasPressed = false
    /// What it asked for and this version cannot do.
    fileprivate(set) var refusals: Set<String> = []
    /// A film of the smk folder that `playMovie` has asked for and the app has not yet played.
    fileprivate(set) var film: String?

    /// The original runs its scripts once per picture and shows about twenty of them in a second.
    static let stepsPerRun = 3

    init(_ scene: SceneScript) {
        self.scene = scene
        commands = scene.script.actions.map { ScriptCommand(rawValue: $0) }
        machine = ScriptMachine(scene.script)
        things = scene.actors
        notepad = Notepad(scene.assignment)
        // Every mission lists the same names, also of commands that the game never got.
        for case .action(let i) in scene.script.code where commands[i] == nil { refusals.insert(scene.script.actions[i]) }
    }

    var paths: [Script.Path] { scene.script.paths }

    /// - Returns: false once the mission is over.
    fileprivate mutating func run(at time: Double, _ act: (inout MissionScript, ScriptCommand, inout [Int32]) -> Bool?) -> Bool {
        guard outcome == nil else { return false }
        runs += 1
        if let ending, time >= ending.time {
            outcome = ending.isWon ? .won : .lost(reason.flatMap { notepad.failures.indices.contains($0) ? notepad.failures[$0] : nil })
            return false
        }
        // The machine is taken out, so that the commands can change everything else.
        var machine = machine
        machine.run { index, values in
            guard let command = commands[index] else { return nil }
            guard values.count >= command.argumentCount else {
                refusals.insert("\(command) with \(values.count) arguments")
                return nil
            }
            return act(&self, command, &values)
        }
        self.machine = machine
        keyWasPressed = false
        return true
    }

    mutating func moveCamera(_ dt: Float, on ground: Ground) { view.advance(dt, along: scene.script.paths, on: ground) }

    func actor(_ number: Int32) -> Actor { things.indices.contains(Int(number)) ? things[Int(number)] : .nothing }

    mutating func number(of actor: Actor) -> Int32 {
        if let known = things.firstIndex(of: actor) { return Int32(known) }
        things.append(actor)
        return Int32(things.count - 1)
    }
}

/// Everything that a script can do, by the names in the mission files.
enum ScriptCommand: String, CaseIterable, Sendable {
    case null
    // Numbers and time
    case set, setId, inc, dec, rand, `true`, `false`, isEqual, isGreater, isLesser, isEqualId, startTimer, timeGreater, timeLesser
    // Questions
    case isWithin, isWithinNav, isWithinSqNav, isWithinEnemy, nearestEnemy, nearestBlg, allEnemyDead, allBlgDead, isDead, isShot, isRammed, isAttacked
    case whoShot, whoRammed, whoAttacked, isGroovesFault, hpLesser, isArrived, isAtFollow, isAirborne, isCBEmpty, isKeypress, camIsArrived, isLit
    // Orders
    case attack, sit, hide, `guard`, goto, evade, race, follow, setAgg, setSkill, setAvoid, toggleAvoid, setMaxAttackers
    case control, controlAll, driveControl, controlDone
    // Cars and things
    case teleport, teleportOffset, destroy, startCar, setLights, setSiren, setHeliHeight, setArtillery, setArtilleryRate, triggerGate, setUserRadar, salvage
    // Radio
    case cb, cbFrom, cbPrior, cbFromPrior, stopCB, killCB
    // Goals
    case success, fail, reveal, successAll, failAll, failAllObj
    // Scenes
    case pushCam, popCam, camObjObj, camObjDir, camPosObj, camPosDir, camTransObj, camTransDir, camF12, playMovie, playScene
    // Do nothing in the original either
    case test, behave

    var argumentCount: Int {
        switch self {
        case .null, .true, .false, .allBlgDead, .isCBEmpty, .isKeypress, .camIsArrived, .stopCB, .killCB, .pushCam, .popCam, .playScene, .test, .behave, .isLit,
             .setUserRadar, .salvage, .controlAll: 0
        case .inc, .dec, .startTimer, .allEnemyDead, .isDead, .isShot, .isRammed, .isAttacked, .isGroovesFault, .isArrived, .isAtFollow, .isAirborne, .sit, .hide,
             .toggleAvoid, .driveControl, .controlDone, .destroy, .startCar, .triggerGate, .cb, .success, .fail, .reveal, .successAll, .failAll, .playMovie, .control: 1
        case .set, .setId, .rand, .isEqual, .isGreater, .isLesser, .isEqualId, .timeGreater, .timeLesser, .isWithinEnemy, .nearestEnemy, .nearestBlg, .whoShot,
             .whoRammed, .whoAttacked, .attack, .guard, .setAgg, .setAvoid, .setMaxAttackers, .setLights, .setSiren, .setHeliHeight, .setArtillery, .setArtilleryRate,
             .cbFrom, .cbPrior, .failAllObj: 2
        case .isWithin, .isWithinNav, .isWithinSqNav, .hpLesser, .goto, .setSkill, .cbFromPrior, .camPosObj: 3
        case .evade, .race, .teleport, .camTransObj, .camF12: 4
        case .camObjObj, .camPosDir: 5
        case .follow, .teleportOffset, .camTransDir: 6
        case .camObjDir: 7
        }
    }
}

extension Drive {
    /// Lets the mission's script run once.
    mutating func runScript() {
        guard var script else { return }
        // Only one copy must exist while it runs, or every change would copy all of it.
        self.script = nil
        for i in vehicles.indices { vehicles[i].driver.isOrdered = false }
        for i in flyers.indices { flyers[i].isOrdered = false }
        script.radio.advance(to: time)
        _ = script.run(at: time) { script, command, values in perform(command, &values, for: &script) }
        self.script = script
    }

    /// - Returns: the answer to a question, nil for everything else.
    private mutating func perform(_ command: ScriptCommand, _ v: inout [Int32], for script: inout MissionScript) -> Bool? {
        func seconds() -> Double { time }
        switch command {
        case .null, .test, .behave, .setUserRadar, .salvage: break

        case .set, .setId: v[0] = v[1]
        case .inc: v[0] &+= 1
        case .dec: v[0] &-= 1
        case .rand: v[0] = v[1] > 0 ? Int32(min(chance.even() * Float(v[1]), Float(v[1] - 1))) : 0
        case .true: return true
        case .false, .isLit: return false
        case .isEqual: return v[0] == v[1]
        case .isGreater: return v[0] > v[1]
        case .isLesser: return v[0] < v[1]
        case .isEqualId: return v[0] == v[1] || script.actor(v[0]) != .nothing && script.actor(v[0]) == script.actor(v[1])
        case .startTimer: v[0] = Int32(seconds() + 0.5)
        case .timeGreater: return seconds().rounded(.down) + 0.5 > Double(v[0]) + Double(v[1])
        case .timeLesser: return seconds().rounded(.down) + 0.5 < Double(v[0]) + Double(v[1])

        case .isWithin:
            guard let a = middle(of: script.actor(v[0])), let b = middle(of: script.actor(v[1])) else { return false }
            return simd_distance(a, b) < Double(v[2])
        case .isWithinNav:
            guard let way = way(to: v[0], from: script.actor(v[1]), script) else { return false }
            return simd_length(way) < Double(v[2])
        case .isWithinSqNav:
            guard let way = way(to: v[0], from: script.actor(v[1]), script) else { return false }
            return abs(way.x) < Double(v[2]) && abs(way.y) < Double(v[2])
        case .isWithinEnemy:
            guard let me = middle(of: script.actor(v[0])) else { return false }
            return enemies(of: script.actor(v[0])).contains { other in
                middle(of: other).map { simd_distance(SIMD2($0.x, $0.z), SIMD2(me.x, me.z)) < Double(v[1]) } ?? false
            }
        case .nearestEnemy:
            let me = script.actor(v[0])
            guard let place = middle(of: me) else { break }
            func distance(_ actor: Actor) -> Double { middle(of: actor).map { simd_distance($0, place) } ?? .infinity }
            if let found = enemies(of: me).min(by: { distance($0) < distance($1) }) { v[1] = script.number(of: found) }
        case .nearestBlg:
            guard let me = middle(of: script.actor(v[0])) else { break }
            if let found = obstacles.nearestBuilding(to: me) { v[1] = script.number(of: .object(found)) }
        case .allEnemyDead: return enemies(of: script.actor(v[0])).isEmpty
        case .allBlgDead: return false
        case .isDead: return isDead(script.actor(v[0]))
        case .isShot: return contacts(of: script.actor(v[0])) { $0.wasShot(at: script.runs) }
        case .isRammed: return contacts(of: script.actor(v[0])) { $0.wasRammed(at: script.runs) }
        case .isAttacked: return contacts(of: script.actor(v[0])) { $0.wasAttacked(at: script.runs) }
        case .whoShot: v[1] = script.number(of: contacts(of: script.actor(v[0])) { $0.shotBy })
        case .whoRammed: v[1] = script.number(of: contacts(of: script.actor(v[0])) { $0.rammedBy })
        case .whoAttacked: v[1] = script.number(of: contacts(of: script.actor(v[0])) { $0.attackedBy })
        case .isGroovesFault: return contacts(of: script.actor(v[0])) { $0.isPlayersFault }
        case .hpLesser: return Float(v[2]) > health(of: script.actor(v[0])) * 100
        case .isArrived:
            switch script.actor(v[0]) {
            case .car(let i): defer { vehicles[i].driver.hasArrived = false }; return vehicles[i].driver.hasArrived
            case .flyer(let i): defer { flyers[i].hasArrived = false }; return flyers[i].hasArrived
            default: return false
            }
        case .isAtFollow:
            guard case .car(let i) = script.actor(v[0]) else { return false }
            defer { vehicles[i].driver.isBeside = false }
            return vehicles[i].driver.isBeside
        case .isAirborne:
            guard case .car(let i) = script.actor(v[0]) else { return false }
            return vehicles[i].car.airborne
        case .isCBEmpty: return script.radio.isEmpty
        case .isKeypress: return script.keyWasPressed
        case .camIsArrived: defer { script.view.hasArrived = false }; return script.view.hasArrived

        case .attack: order(.attack(script.actor(v[1])), to: script.actor(v[0]), script)
        case .sit: order(.sit, to: script.actor(v[0]), script)
        case .hide: order(.hide, to: script.actor(v[0]), script)
        case .guard: order(.protect(script.actor(v[1])), to: script.actor(v[0]), script)
        case .goto: order(.drive(path: Int(v[1]), speed: Float(v[2])), to: script.actor(v[0]), script)
        case .evade: order(.evade(path: Int(v[1]), speed: Float(v[2]), script.actor(v[3])), to: script.actor(v[0]), script)
        case .race: order(.race(path: Int(v[1]), speed: Float(v[2]), script.actor(v[3])), to: script.actor(v[0]), script)
        case .follow: order(.follow(script.actor(v[1]), right: Float(v[4]), ahead: Float(v[5])), to: script.actor(v[0]), script)
        case .setSkill:
            // For driving and for shooting (0x40bd90).
            guard case .car(let i) = script.actor(v[0]) else { break }
            let driving = min(max(Int(v[1]) - 1, 0), 4), shooting = min(max(Int(v[2]) - 1, 0), 4)
            (vehicles[i].driver.throttleSkill, vehicles[i].driver.steeringSkill) = (Driver.skills[driving], Driver.skills[driving])
            (vehicles[i].driver.fireSkill, vehicles[i].driver.accuracy) = (Driver.fireSkills[shooting], Driver.accuracies[shooting])
        case .setAgg:
            // A new tactic is chosen at once (0x40bf60 and 0x412630).
            guard case .car(let i) = script.actor(v[0]) else { break }
            vehicles[i].driver.aggression = min(max(Int(v[1]) - 1, 0), 4)
            vehicles[i].driver.fight.left = 0
        case .setMaxAttackers: if case .car(let i) = script.actor(v[0]) { vehicles[i].maxAttackers = Int(v[1]) }
        case .setAvoid: if case .car(let i) = script.actor(v[0]) { vehicles[i].driver.avoids = v[1] != 0 }
        case .toggleAvoid: if case .car(let i) = script.actor(v[0]) { vehicles[i].driver.avoids.toggle() }
        case .setArtillery, .setArtilleryRate: break  // guns of the scenery, which this version does not have yet
        case .setLights, .setSiren: break  // neither light nor sound yet
        case .control, .controlAll, .driveControl: script.refusals.insert("\(command)")
        case .controlDone: return true

        case .teleport, .teleportOffset:
            guard let path = path(v[1], script) else { break }
            let offset = command == .teleport ? .zero : SIMD2(Double(v[4]), Double(v[5])) / 100
            let turn = Float(v[3] >= 180 ? v[3] - 360 : v[3]) * .pi / 180
            put(script.actor(v[0]), at: SIMD2<Double>(path.points[0]) + offset, heading: turn, speed: Float(v[2]), &script)
        case .destroy: destroy(script.actor(v[0]))
        case .startCar:
            if case .car(let i) = script.actor(v[0]), i > 0 { vehicles[i].car.select(.drive) }
        case .setHeliHeight: if case .flyer(let i) = script.actor(v[0]) { flyers[i].height = Float(v[1]) }
        case .triggerGate:
            guard case .object(let instance) = script.actor(v[0]) else { break }
            for i in gates.indices where gates[i].scene.instance == instance { gates[i].trigger() }

        case .cb: say(v[0], priority: 3, &script)
        case .cbPrior: say(v[0], priority: Int(v[1]), &script)
        case .cbFrom: if !isDead(script.actor(v[1])) { say(v[0], priority: 3, &script) }
        case .cbFromPrior: if !isDead(script.actor(v[1])) { say(v[0], priority: Int(v[2]), &script) }
        case .stopCB: script.radio.close()
        case .killCB: script.radio.clear()

        case .success: script.notepad.reach(Int(v[0]) - 1)
        case .fail: script.notepad.fail(Int(v[0]) - 1)
        case .reveal: script.notepad.reveal(Int(v[0]) - 1)
        case .successAll: script.ending = (seconds() + Double(v[0]), true)
        case .failAll: script.ending = (seconds() + Double(v[0]), false)
        case .failAllObj:
            script.ending = (seconds() + Double(v[0]), false)
            script.reason = Int(v[1]) - 1

        case .pushCam: script.view.turnOn()
        case .popCam: script.view.turnOff()
        case .camObjObj: script.view.show(.beside(script.actor(v[0]), centimetres(v[1...3]), .actor(script.actor(v[4]))))
        case .camObjDir: script.view.show(.beside(script.actor(v[0]), centimetres(v[1...3]), .angles(angles(v[4...6]))))
        case .camPosObj: script.view.show(.path(Int(v[0]), height: Float(v[1]) / 100, speed: 0, .actor(script.actor(v[2]))))
        case .camPosDir: script.view.show(.path(Int(v[0]), height: Float(v[1]) / 100, speed: 0, .angles(angles(v[2...4]))))
        case .camTransObj: script.view.show(.path(Int(v[0]), height: Float(v[1]) / 100, speed: Float(v[2]) / 100, .actor(script.actor(v[3]))))
        case .camTransDir: script.view.show(.path(Int(v[0]), height: Float(v[1]) / 100, speed: Float(v[2]) / 100, .angles(angles(v[3...5]))))
        case .camF12: script.view.show(.behind(script.actor(v[0]), towards: script.actor(v[1]), distance: Float(v[2]) / 100, height: Float(v[3]) / 100))
        // The original keeps the film's name for its main loop, which plays it while the mission stands still (0x4135d3, 0x4039c2).
        case .playMovie: if script.scene.script.clips.indices.contains(Int(v[0])) { script.film = script.scene.script.clips[Int(v[0])] }
        case .playScene: script.refusals.insert("\(command)")
        }
        return nil
    }

    private func centimetres(_ v: ArraySlice<Int32>) -> SIMD3<Float> { SIMD3(Float(v[v.startIndex]), Float(v[v.startIndex + 1]), Float(v[v.startIndex + 2])) / 100 }
    private func angles(_ v: ArraySlice<Int32>) -> SIMD3<Float> {
        func angle(_ i: Int) -> Float { Float(v[v.startIndex + i] % 36000) / 100 * .pi / 180 }
        return SIMD3(angle(0), angle(1), angle(2))
    }

    private func path(_ number: Int32, _ script: MissionScript) -> Script.Path? {
        guard script.paths.indices.contains(Int(number)), !script.paths[Int(number)].points.isEmpty else { return nil }
        return script.paths[Int(number)]
    }

    /// From somebody to the first point of a path, seen from above.
    private func way(to path: Int32, from actor: Actor, _ script: MissionScript) -> SIMD2<Double>? {
        guard let path = self.path(path, script), let here = middle(of: actor) else { return nil }
        return SIMD2<Double>(path.points[0]) - SIMD2(here.x, here.z)
    }

    private mutating func say(_ clip: Int32, priority: Int, _ script: inout MissionScript) {
        guard script.scene.clips.indices.contains(Int(clip)), let duration = script.scene.clips[Int(clip)] else { return }
        script.radio.send(script.scene.script.clips[Int(clip)], duration: duration, priority: priority, at: time)
    }

    // MARK: Actors

    func shownPose(of actor: Actor, _ t: Float) -> Pose? {
        switch actor {
        case .car(let i): vehicles[i].shown(t).pose
        case .flyer(let i): flyers[i].last.mixed(with: flyers[i].pose, t)
        case .object(let i): obstacles.object(i).map { Pose($0.place) }
        case .nothing: nil
        }
    }

    /// The middle of somebody, now or between the last two steps.
    func middle(of actor: Actor, _ t: Float = 1) -> SIMD3<Double>? {
        switch actor {
        case .car(let i): shownPose(of: actor, t)?.point((vehicles[i].car.spec.low + vehicles[i].car.spec.high) / 2)
        case .flyer(let i): shownPose(of: actor, t)?.point((flyers[i].scene.low + flyers[i].scene.high) / 2)
        case .object(let i): obstacles.middle(of: i)
        case .nothing: nil
        }
    }

    private func side(of actor: Actor) -> Int {
        switch actor {
        case .car(let i): vehicles[i].side
        case .flyer(let i): flyers[i].scene.side
        default: 0
        }
    }

    /// The living cars of all other sides. Those that take no side do not count.
    private func enemies(of actor: Actor) -> [Actor] {
        let own = side(of: actor)
        return vehicles.indices.filter { vehicles[$0].side != 0 && vehicles[$0].side != own && isAlive($0) }.map { .car($0) }
    }

    func isDead(_ actor: Actor) -> Bool {
        switch actor {
        case .car(let i): !isAlive(i)
        case .flyer(let i): flyers[i].isGone
        case .object(let i): changes.broken.contains(i) || changes.gone.contains(i)
        case .nothing: false
        }
    }

    private func health(of actor: Actor) -> Float {
        switch actor {
        case .car(let i): isAlive(i) ? vehicles[i].car.condition.overall : 0
        case .flyer(let i): flyers[i].isGone ? 0 : Float(flyers[i].health) / Float(max(flyers[i].scene.health, 1))
        case .object(let i): isDead(actor) ? 0 : obstacles.health(of: i)
        case .nothing: 1
        }
    }

    private mutating func contacts<Answer>(of actor: Actor, _ ask: (inout Contacts) -> Answer) -> Answer {
        switch actor {
        case .car(let i): return ask(&vehicles[i].contacts)
        case .flyer(let i): return ask(&flyers[i].contacts)
        case .object(let i): return ask(&objectContacts[i, default: Contacts()])
        case .nothing:
            var nobody = Contacts()
            return ask(&nobody)
        }
    }

    private mutating func order(_ order: Order, to actor: Actor, _ script: MissionScript) {
        switch actor {
        case .car(let i):
            let isNew = !order.isLike(vehicles[i].driver.order)
            vehicles[i].driver.take(order)
            if isNew, case .race(let path, _, _) = order, script.paths.indices.contains(path) {
                vehicles[i].driver.start(at: Drive.firstPoint(ahead: vehicles[i].car.pose, on: script.paths[path].points))
            }
        case .flyer(let i): flyers[i].take(order)
        default: break
        }
    }

    /// A race begins at the nearest point that lies ahead (0x4208d0).
    private static func firstPoint(ahead pose: Pose, on points: [SIMD2<Float>]) -> Int {
        let here = SIMD2(pose.position.x, pose.position.z), forward = SIMD2<Double>(SIMD2(pose.forward.x, pose.forward.z))
        func distance(_ i: Int) -> Double { simd_distance(SIMD2<Double>(points[i]), here) }
        let ahead = points.indices.filter { simd_dot(SIMD2<Double>(points[$0]) - here, forward) > 0 }
        return ahead.min { distance($0) < distance($1) } ?? points.indices.min { distance($0) < distance($1) } ?? 0
    }

    private mutating func put(_ actor: Actor, at place: SIMD2<Double>, heading: Float, speed: Float, _ script: inout MissionScript) {
        switch actor {
        case .car(let i): vehicles[i].put(at: place, heading: heading, speed: speed, on: ground)
        case .flyer(let i): flyers[i].place(at: place, heading: heading, speed: speed, on: ground)
        case .object: script.refusals.insert("teleport of scenery")
        case .nothing: break
        }
    }

    private mutating func destroy(_ actor: Actor) {
        switch actor {
        case .car(let i): blowUp(car: i)
        case .flyer(let i): blowUp(flyer: i)
        case .object(let i):
            var events: [Obstacles.Event] = []
            obstacles.destroy(i, events: &events)
            answer(events)
        case .nothing: break
        }
    }

    // MARK: For the app

    /// What the script has ordered is still going on behind the notepad, but nobody sees it.
    public var radio: Radio? { script?.radio }
    public var notepad: Notepad? { script?.notepad }
    /// How the mission ended. Nil while it runs.
    public var outcome: Outcome? { script?.outcome }
    /// The script shows something. The player cannot drive meanwhile.
    public var isInScene: Bool { script?.view.isOn ?? false }
    /// A key or button went down. Scripts skip their scenes then.
    public mutating func pressKey() { script?.keyWasPressed = true }
    /// The film the script wants to be played now, once.
    public mutating func takeFilm() -> String? {
        defer { script?.film = nil }
        return script?.film
    }
    /// For tests: what the script has told a car to do. Nil if it was not in its last run.
    public func order(of car: Int) -> String? { vehicles[car].driver.isOrdered ? vehicles[car].driver.order.map { "\($0)" } : nil }
    /// For tests: the player destroys one of the script's things, or else breaks a part of a building by its name.
    public mutating func destroy(_ thing: String) {
        guard let script, let i = script.scene.script.things.firstIndex(where: { $0.name == thing }) else {
            var events: [Obstacles.Event] = []
            if obstacles.breakPart(named: thing, events: &events) { answer(events, by: .car(0)) }
            return
        }
        contacts(of: script.things[i]) { $0.isPlayersFault = true }
        destroy(script.things[i])
    }
    /// For tests: how much is left of one of the script's things, 0 to 1.
    public func health(ofThing i: Int) -> Float { script.map { health(of: $0.things[i]) } ?? 1 }
    /// For tests: opponents near the player.
    public func opponents(within distance: Double) -> [Int] {
        vehicles.indices.dropFirst().filter { i in
            isAlive(i) && vehicles[i].side != 0 && vehicles[i].side != vehicles[0].side && simd_distance(vehicles[i].car.pose.position, car.pose.position) < distance
        }
    }
    /// For tests: where a driver is heading.
    public func way(of car: Int) -> String { vehicles[car].driver.plan }
    /// For tests: programs that went wrong, and commands that this version does not know.
    public var scriptProblems: [String] { script.map { $0.machine.failures + $0.refusals.sorted() } ?? [] }
    /// Programs of the script that still run.
    public var runningPrograms: Int { script?.machine.running ?? 0 }
}
