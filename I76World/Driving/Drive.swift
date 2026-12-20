import I76Formats
import simd

/// A drive through a mission: moves the player's car and everything it runs into at a fixed rate, damages and blows up
/// what is hit too hard, and gives what to draw in between.
public struct Drive: Sendable {
    /// Seconds.
    public static let step: Float = 1 / 60

    /// A car at one moment.
    public struct Moment: Sendable {
        public var pose: Pose
        /// How far each wheel is up, in metres.
        var travel = [Float](repeating: 0, count: 6)
        /// How far each wheel has rolled, in radians.
        var rolled = [Float](repeating: 0, count: 6)
        var steering: Float = 0
    }

    /// A thing that can be torn off: what `Debris` needs to know about it.
    public struct Loose: Sendable {
        var model: Int
        var place: Transform
        var middle: SIMD3<Float>

        public init(model: Int, place: Transform, middle: SIMD3<Float>) {
            self.model = model
            self.place = place
            self.middle = middle
        }
    }

    public private(set) var ground: Ground
    /// What has happened to the scenery so far.
    public private(set) var changes = SceneryChanges()
    /// How often the player's car has hit something.
    public private(set) var impacts = 0
    /// How many explosions there were.
    public private(set) var explosions = 0
    /// Shots by the weapons of all cars, and how many of them ended at something.
    public internal(set) var shotsFired = 0
    public internal(set) var hits = 0
    /// Sounds made since the app last took them.
    public internal(set) var noises: [Noise] = []
    /// Metres that the player's radar shows.
    public internal(set) var radarRange = Drive.radarRanges[0]
    /// Seconds since the start.
    public private(set) var time = 0.0
    /// The parts of the cars that were wrecked, for the field salvage of the trip (0x4b1610). The player's car leaves
    /// none.
    public private(set) var salvage: [CarPart] = []
    /// Nil where nothing is told: on multiplayer maps.
    var script: MissionScript?
    var flyers: [Flyer] = []
    var gates: [Gate] = []
    /// What was done to the scenery that the script asks about.
    var objectContacts: [Int: Contacts] = [:]
    fileprivate let roads: RoadMap
    private(set) var steps = 0
    /// The player's car comes first.
    var vehicles: [Vehicle]
    var obstacles: Obstacles
    var gunfire = Gunfire()
    /// When the player last chose a target.
    var lastTargetKey = -Double.infinity
    private let loose: [Int: Loose]
    let fireworks: Fireworks
    private var debris: [(last: Pose, now: Debris)] = []
    private var blazes: [Blaze] = []
    private var smoke = Smoke()
    var chance = Chance()
    /// Seconds since the last step.
    private(set) var remainder: Float = 0

    /// Seconds until a wreck disappears. That of the player stays.
    private static let wreckTime: Float = 10
    private static let mostDebris = 600

    /// - Parameters:
    ///   - start: another place than that of the car, for tests.
    ///   - others: cars that stand around.
    ///   - loose: the signs among the obstacles, by their index into `MissionScene.instances`.
    ///   - roads: what drivers with orders look for.
    ///   - script: what happens, if there is a story.
    public init(_ car: SceneCar, start: Transform? = nil, others: [SceneCar] = [], obstacles: Obstacles = Obstacles(), loose: [Int: Loose] = [:],
                fireworks: Fireworks = Fireworks(), roads: [Mission.Road] = [], script: SceneScript? = nil, on ground: Ground) {
        self.ground = ground
        self.obstacles = obstacles
        self.loose = loose
        self.fireworks = fireworks
        self.roads = RoadMap(roads, bridges: ground.bridges)
        vehicles = [Vehicle(car, at: start ?? car.start, on: ground, selector: .drive, isPlayer: true)]
            + others.map { Vehicle($0, at: $0.start, on: ground, selector: .park, isPlayer: false) }
        for i in vehicles.indices.dropFirst() {
            // Two seconds to settle on their springs.
            for _ in 0..<120 { vehicles[i].step(Controls(), on: ground) }
            vehicles[i].sleep()
        }
        // Each driver throws its own dice, so that two of them do not always choose the same.
        for i in vehicles.indices { vehicles[i].driver.dice = Chance(seed: UInt32(i + 1)) }
        // The car of the thing that the script calls Taurus drives as in arcade mode (0x4124bb).
        if let script, let k = script.script.things.firstIndex(where: { $0.name.lowercased() == "taurus" }), script.actors.indices.contains(k),
           case .car(let i) = script.actors[k], vehicles.indices.contains(i) {
            vehicles[i].car.isArcade = true
        }
        self.script = script.map { MissionScript($0) }
    }

    /// The Play Options under which the mission is played. Without `apply` the shell's own: no switches, Champion.
    public private(set) var options = PlayOptions()

    /// A cheat was on at some time of the mission, so that winning it does not count: set when it begins and when the
    /// Escape pad closes with one on (0x49724a, 0x49522f). Switching the cheat off again does not take it back.
    public private(set) var hasCheated = false

    /// Gives the player's car the Play Options, before the mission begins and when the Escape pad changes them
    /// (0x438f06, 0x4a418b, 0x465840; Arcade Phys. both ways, 0x43d1a0).
    public mutating func apply(_ options: PlayOptions) {
        self.options = options
        hasCheated = hasCheated || options.isCheating
        vehicles[0].car.isArcade = options.has(.arcade)
        vehicles[0].car.protect(armour: options.has(.armour), chassis: options.has(.chassis))
        vehicles[0].car.armament.isUnlimited = options.has(.ammunition)
    }

    /// Nil if the mission has no car that can be driven.
    /// - Parameter isTold: false leaves the script out, so that nothing happens that the player does not do.
    public init?(_ scene: MissionScene, start: Transform? = nil, isTold: Bool = true) {
        guard let car = scene.player else { return nil }
        self.init(car, start: start, others: scene.others, obstacles: scene.obstacles, loose: scene.loose, fireworks: scene.fireworks, roads: scene.mission.roads,
                  script: isTold ? scene.script : nil, on: scene.ground)
        flyers = scene.flyers.map { Flyer($0, on: scene.ground) }
        gates = scene.gates.map { Gate($0, of: scene.instances[$0.instance].transform) }
    }

    /// The player's car.
    public var car: Car { vehicles[0].car }

    /// The player's car brings along what it had at the end of the last mission of the trip.
    public mutating func carry(_ car: TripCar) { vehicles[0].car.carry(car) }
    /// The cars standing around. Wrecks that have disappeared are still among them.
    public var otherCars: [Car] { vehicles.dropFirst().map(\.car) }

    /// Lets time pass. `controls` is asked once per step.
    public mutating func advance(_ seconds: Float, controls: (Float) -> Controls) {
        // After a long pause the car does not catch up.
        remainder += min(max(seconds, 0), 0.25)
        while remainder >= Drive.step {
            remainder -= Drive.step
            step(controls(Drive.step))
        }
    }

    public mutating func step(_ controls: Controls) {
        time += Double(Drive.step)
        if steps % MissionScript.stepsPerRun == 0 { runScript() }
        steps += 1
        followOrders()
        script?.moveCamera(Drive.step, on: ground)
        moveGates()
        // While somebody else drives the player's car or a scene is shown, the keys do nothing.
        let controls = vehicles[0].driver.isOrdered ? vehicles[0].driver.controls : isInScene ? Controls() : controls
        if controls.horn, car.condition.end == nil { make(car.spec.engineSound?.horn, .car(0), repeats: .whileMade) }
        for i in vehicles.indices where !vehicles[i].isGone {
            if let lost = vehicles[i].lost {
                vehicles[i].lost = lost + Drive.step
                if i > 0, lost > Drive.wreckTime { vehicles[i].isGone = true; continue }
            }
            if i > 0, vehicles[i].sleeps { vehicles[i].sleep(); continue }
            let controls = i == 0 ? controls : vehicles[i].driver.controls
            if vehicles[i].driver.isOrdered { vehicles[i].car.select(controls.lever) }
            vehicles[i].step(controls, on: ground)
            vehicles[i].rest = vehicles[i].car.isAtRest ? vehicles[i].rest + 1 : 0
            if let blow = vehicles[i].car.blow { hurt(i, blow) }
            if vehicles[i].car.isDoomed, vehicles[i].car.condition.end == nil, i > 0 || !isPlayerUnhurt { explode(i) }
        }
        debris = debris.compactMap { piece in
            var now = piece.now
            return now.step(Drive.step, on: ground) ? (piece.now.pose, now) : nil
        }
        blazes = blazes.compactMap { blaze in
            var blaze = blaze
            blaze.age += Drive.step
            return blaze.age < fireworks.explosions[blaze.explosion].duration ? blaze : nil
        }
        keepTarget()
        useWeapons(controls)
        giveOffSmoke()
        collide()
    }

    // MARK: Orders

    /// Lets everybody who has orders turn their wheel.
    private mutating func followOrders() {
        guard let script else { return }
        let paths = script.paths
        var world = Driver.Surroundings(roads: roads, ground: ground, paths: paths, obstacles: obstacles)
        for i in vehicles.indices where vehicles[i].driver.isOrdered && isAlive(i) {
            world.leader = nil
            let other: Actor = switch vehicles[i].driver.order {
            case .follow(let other, _, _), .attack(let other), .protect(let other): other
            default: .nothing
            }
            if let pose = shownPose(of: other, 1) {
                var velocity = SIMD3<Float>.zero
                if case .car(let j) = other { velocity = vehicles[j].car.velocity }
                world.leader = (pose, velocity)
            }
            world.target = nil
            if case .attack(let other) = vehicles[i].driver.order { world.target = opponent(other, of: i) }
            let place = vehicles[i].car.pose.position
            world.others = vehicles.indices.compactMap { j in
                guard j != i, !vehicles[j].isGone, simd_distance_squared(vehicles[j].car.pose.position, place) < 100 * 100 else { return nil }
                return (vehicles[j].car.pose.position, vehicles[j].car.velocity, vehicles[j].car.spec.high.x)
            }
            vehicles[i].driver.drive(vehicles[i].car, in: world, Drive.step)
            if i > 0, vehicles[i].driver.controls.throttle > 0 { vehicles[i].rest = 0 }
        }
        for i in flyers.indices where !flyers[i].isGone {
            let goal: SIMD3<Double>? = switch flyers[i].order {
            case .attack(let other), .protect(let other), .follow(let other, _, _): middle(of: other)
            default: nil
            }
            flyers[i].fly(Drive.step, along: paths, to: goal, on: ground)
        }
    }

    /// What a driver who attacks knows about its target.
    private func opponent(_ actor: Actor, of i: Int) -> Opponent? {
        switch actor {
        case .car(let j):
            guard vehicles.indices.contains(j), j != i, isAlive(j) else { return nil }
            let car = vehicles[j].car
            // Only so many may attack the player at once (0x40ac00); the others wait.
            var hasRoom = true
            if j == 0 {
                let others = vehicles.indices.count { k in
                    k != i && k != j && isAlive(k) && vehicles[k].driver.isOrdered && vehicles[k].driver.fight.isAttacking && vehicles[k].driver.order == .attack(actor)
                }
                hasRoom = others < max(vehicles[j].maxAttackers, 1)
            }
            return Opponent(pose: car.pose, velocity: car.velocity, isCar: true, isReversing: car.selector == .reverse, radius: car.box.radius, hasRoom: hasRoom)
        case .flyer(let j):
            guard flyers.indices.contains(j), !flyers[j].isGone else { return nil }
            return Opponent(pose: flyers[j].box.pose, velocity: flyers[j].velocity, isCar: false, radius: flyers[j].box.radius)
        case .object:
            guard !isDead(actor), let pose = shownPose(of: actor, 1) else { return nil }
            return Opponent(pose: pose, velocity: .zero, isCar: false, radius: 10)
        case .nothing: return nil
        }
    }

    private mutating func moveGates() {
        for i in gates.indices where gates[i].step(Drive.step) { obstacles.open(gates[i].scene.instance, by: gates[i].opening) }
    }

    // MARK: Collisions

    /// Finds out what the cars will hit in the next step. They answer at its start, before they move.
    private mutating func collide() {
        let awake = vehicles.indices.filter { !vehicles[$0].isGone && ($0 == 0 || !vehicles[$0].sleeps) }
        for i in awake {
            var events: [Obstacles.Event] = []
            let hit = obstacles.hit(by: vehicles[i].car.box, mass: vehicles[i].car.spec.mass, within: Drive.step, events: &events)
            (vehicles[i].car.impact, vehicles[i].car.overlap) = (hit.impact, hit.overlap)
            if let kind = hit.kind { crash(i, into: kind, speed: hit.speed) }
            for event in events { if case .flewOff = event { crash(i, into: 4, speed: 0) } }
            if vehicles[i].car.thumped { make("vtcoll.wav", .car(i), repeats: .onceMore) }
            answer(events, by: .car(i))
        }
        let run = script?.runs ?? 0
        for i in awake {
            // Two that are both awake meet once.
            for j in vehicles.indices where j != i && !vehicles[j].isGone && (j > i || !awake.contains(j)) && Drive.areClose(vehicles[i], vehicles[j]) {
                var other = vehicles[j]
                if let speed = Drive.collide(&vehicles[i], &other) {
                    vehicles[i].contacts.note(.rammed, by: .car(j), at: run)
                    other.contacts.note(.rammed, by: .car(i), at: run)
                    crash(i, speed: speed)
                }
                vehicles[j] = other
            }
        }
        if vehicles[0].car.impact != nil { impacts += 1 }
        for i in vehicles.indices {
            if let impact = vehicles[i].car.impact {
                let who: Actor = if impact.other != nil, case .car = vehicles[i].contacts.rammedBy { vehicles[i].contacts.rammedBy } else { .nothing }
                hurt(i, Blow(.collision, impact.damage, at: impact.point), by: who)
            }
        }
    }

    private static func areClose(_ a: Vehicle, _ b: Vehicle) -> Bool {
        let one = a.car.box, two = b.car.box
        let around = Double(one.radius + two.radius + (simd_distance(one.velocity, two.velocity) + 10) * step)
        return simd_distance_squared(one.middle, two.middle) < around * around
    }

    /// - Returns: how fast they will hit each other, nil if they do not.
    private static func collide(_ a: inout Vehicle, _ b: inout Vehicle) -> Float? {
        let one = a.car.box, two = b.car.box
        let overlap = one.overlap(with: two)
        if overlap != .zero {
            a.car.overlap += overlap / 2
            b.car.overlap -= overlap / 2
            (a.rest, b.rest) = (0, 0)
        }
        guard let hit = one.impact(with: two, within: step) else { return nil }
        (a.rest, b.rest) = (0, 0)
        let speed = simd_dot(hit.direction, hit.normal)
        if hit.time < a.car.impact?.time ?? .infinity {
            var impact = hit
            impact.other = (b.car.spec.mass, two.velocity)
            impact.damage = Obstacles.damage(mass: b.car.spec.mass, speed: speed)
            a.car.impact = impact
        }
        if hit.time < b.car.impact?.time ?? .infinity {
            let place = one.pose.point(hit.point) + SIMD3<Double>(one.velocity(at: hit.point) * hit.time)
            b.car.impact = Impact(point: two.pose.inside(place), normal: -hit.normal, direction: -hit.direction, time: hit.time,
                                  other: (a.car.spec.mass, one.velocity), damage: Obstacles.damage(mass: a.car.spec.mass, speed: speed))
        }
        return abs(speed)
    }

    // MARK: Damage

    /// - Parameter who: whose fault it is.
    mutating func hurt(_ i: Int, _ blow: Blow, by who: Actor = .nothing) {
        guard vehicles[i].car.condition.end == nil, blow.amount > 0 else { return }
        if blow.kind != .collision {
            vehicles[i].contacts.note(.shot, by: who, at: script?.runs ?? 0)
            vehicles[i].driver.wasShot = true
        }
        // The script still learns of the hit.
        if i == 0, isPlayerUnhurt { return }
        if blow.kind == .collision, let chip = fireworks.chip {
            throwOff(chip, at: vehicles[i].car.pose.point(blow.point), velocity: .zero, lifetime: 2.5)
        }
        let burst = vehicles[i].car.condition.burst.count
        vehicles[i].car.take(blow, &chance)
        if vehicles[i].car.condition.end == nil, vehicles[i].car.condition.burst.count > burst { make("tblow.wav", .car(i)) }
        vehicles[i].rest = 0
        if vehicles[i].car.condition.end != nil, who == .car(0) { vehicles[i].contacts.isPlayersFault = true }
        switch vehicles[i].car.condition.end {
        case .exploded: explode(i)
        case .driverKilled:
            vehicles[i].lost = 0
            takeSalvage(i)
        case nil: break
        }
    }

    /// What happens when a part of the scenery breaks (0x46ac50, 0x46b220).
    mutating func answer(_ events: [Obstacles.Event], by who: Actor = .nothing) {
        for event in events {
            switch event {
            case .broke(let instance), .flewOff(let instance), .cracked(let instance, _):
                if who == .car(0) { objectContacts[instance, default: Contacts()].isPlayersFault = true }
            }
            switch event {
            case .broke(let instance):
                // Destroyed as a whole: the explosion that the file names, with its sound, or the wreck of a turret.
                guard changes.broken.insert(instance).inserted, let object = obstacles.object(instance) else { continue }
                if object.pieces.isEmpty { ground.breakFloors(of: instance, parts: nil) }
                let pose = Pose(object.place)
                for (kind, place) in object.explosions { setOff(kind, at: pose.point(place)) }
                if !object.explosions.isEmpty { make(object.sound ?? "vexplode.wav", .place(pose.position)) }
            case .cracked(let instance, let parts):
                // Each part throws splinters, and some explode with the sound of the object.
                changes.brokenParts[instance, default: []].formUnion(parts)
                ground.breakFloors(of: instance, parts: parts)
                guard let object = obstacles.object(instance) else { continue }
                let pose = Pose(object.place)
                for part in parts where object.pieces.indices.contains(part) {
                    let piece = object.pieces[part]
                    if let middle = piece.middle { splinter(at: pose.point(middle), 8) }
                    if let (kind, place) = piece.explosion {
                        setOff(kind, at: pose.point(place))
                        make(object.sound ?? "vexplode.wav", .place(pose.point(place)))
                    }
                }
            case .flewOff(let instance):
                guard changes.gone.insert(instance).inserted, let sign = loose[instance] else { continue }
                let piece = Debris(sign: sign.model, place: sign.place, middle: sign.middle, chance: &chance)
                debris.append((piece.pose, piece))
            }
        }
    }

    /// - Parameters:
    ///   - source: the car that explodes; its own explosion does not harm it.
    ///   - isShot: the mark of a shot, which does not count as an explosion.
    ///   - who: whose fault it is.
    mutating func setOff(_ kind: Int, at place: SIMD3<Double>, source: Int? = nil, isShot: Bool = false, by who: Actor = .nothing) {
        let explosion = fireworks.explosions[kind]
        blazes.append(Blaze(explosion: kind, position: place))
        if !isShot { explosions += 1 }
        guard explosion.damage > 0 else { return }
        for i in vehicles.indices where i != source && !vehicles[i].isGone {
            let box = vehicles[i].car.box, way = box.middle - place, reach = Double(explosion.radius + box.radius)
            guard way.x * way.x + way.z * way.z < reach * reach else { continue }
            // It hits the side that faces it.
            let point = vehicles[i].car.pose.components(of: SIMD3<Float>(-way))
            hurt(i, Blow(.blast, explosion.damage, at: point), by: who)
        }
        for i in flyers.indices where !flyers[i].isGone && simd_distance(flyers[i].box.middle, place) < Double(explosion.radius + flyers[i].box.radius) { hurt(flyer: i, explosion.damage, by: who) }
        var events: [Obstacles.Event] = []
        obstacles.blast(at: place, radius: explosion.radius, damage: explosion.damage, events: &events)
        answer(events, by: who)
    }

    mutating func hurt(flyer i: Int, _ amount: Int, by who: Actor) {
        guard !flyers[i].isGone, amount > 0 else { return }
        flyers[i].health -= amount
        flyers[i].contacts.note(.shot, by: who, at: script?.runs ?? 0)
        if flyers[i].health < 0 {
            flyers[i].contacts.isPlayersFault = who == .car(0)
            blowUp(flyer: i)
        }
    }

    mutating func blowUp(flyer i: Int) {
        guard !flyers[i].isGone else { return }
        flyers[i].isGone = true
        let place = flyers[i].box.middle
        if let kind = fireworks.car { setOff(kind, at: place) }
        make("vexplode.wav", .place(place))
        splinter(at: place, 6)
    }

    /// What Skeeter takes from a car that is out: called where the game ends a car (0x464109, 0x464bbd, 0x4664c2).
    private mutating func takeSalvage(_ i: Int) {
        guard i > 0 else { return }
        salvage += Salvage.parts(of: vehicles[i].car, fit: vehicles[i].fit)
    }

    /// The end of a car (0x466180).
    private mutating func explode(_ i: Int) {
        // The game takes the salvage at the end of 0x466180; what the explosion breaks here it leaves as it was.
        takeSalvage(i)
        vehicles[i].car.explode(&chance)
        vehicles[i].lost = 0
        vehicles[i].rest = 0
        let car = vehicles[i].car, pose = car.pose
        if let kind = fireworks.car { setOff(kind, at: pose.position, source: i) }
        make("vexplode.wav", .car(i))
        switch Int(chance.even() * 16) {
        case 0:
            // A wheel flies off.
            let wheels = vehicles[i].look.wheels.indices.filter { vehicles[i].look.wheels[$0] != nil }
            guard !wheels.isEmpty else { break }
            let number = wheels[min(Int(chance.even() * Float(wheels.count)), wheels.count - 1)], wheel = vehicles[i].look.wheels[number]!
            vehicles[i].missingWheel = number
            let velocity = pose.direction(SIMD3(number % 2 == 0 ? 8 : -8, 2, 0))
            throwOff(wheel.model, pose: Pose(wheel.place, in: pose), velocity: velocity)
        case 1:
            let weapons = car.armament.weapons.filter { $0.fitted.gun != nil || $0.fitted.foot != nil }
            guard !weapons.isEmpty else { break }
            let weapon = weapons[min(Int(chance.even() * Float(weapons.count)), weapons.count - 1)]
            if let model = weapon.fitted.gun ?? weapon.fitted.foot { throwOff(model, pose: Pose(weapon.footPlace, in: pose), velocity: SIMD3(0, 10, 0)) }
        case 2, 3:
            for piece in vehicles[i].look.pieces where chance.even() < 0.5 {
                throwOff(piece.model, pose: Pose(piece.place, in: pose), velocity: SIMD3(0, 10, 0))
            }
        case 4, 5: splinter(at: pose.position, 1)
        case 6, 7:
            let reach = car.box.radius
            let place = pose.position + SIMD3(Double((chance.even() * 2 - 1) * reach), 0, Double((chance.even() * 2 - 1) * reach))
            if let kind = fireworks.small { setOff(kind, at: place, source: i) }
        default: break
        }
    }

    private mutating func splinter(at place: SIMD3<Double>, _ count: Int) {
        guard !fireworks.splinters.isEmpty else { return }
        for _ in 0..<count {
            let model = fireworks.splinters[min(Int(chance.even() * Float(fireworks.splinters.count)), fireworks.splinters.count - 1)]
            throwOff(model, at: place, velocity: SIMD3(0, 15, 0))
        }
    }

    private mutating func throwOff(_ model: Int, at place: SIMD3<Double>, velocity: SIMD3<Float>, lifetime: Float = 15) {
        var pose = Pose(matrix_identity_float4x4)
        pose.position = place
        throwOff(model, pose: pose, velocity: velocity, lifetime: lifetime)
    }

    private mutating func throwOff(_ model: Int, pose: Pose, velocity: SIMD3<Float>, lifetime: Float = 15) {
        if debris.count >= Drive.mostDebris { debris.removeFirst() }
        debris.append((pose, Debris(model: model, pose: pose, velocity: velocity, lifetime: lifetime, chance: &chance)))
    }

    private mutating func giveOffSmoke() {
        guard smoke.step(Drive.step) else { return }
        for vehicle in vehicles where !vehicle.isGone {
            guard let colour = vehicle.car.condition.smoke else { continue }
            smoke.rise(colour, from: vehicle.car.pose, behind: vehicle.look.smoke, velocity: vehicle.car.velocity, &chance)
        }
        // Chemical Mortar shells give off their gas where they lie (0x441310 at 0x4acce0).
        for trap in gunfire.traps where trap.projectile.kind == .chemical {
            var pose = Pose(trap.axes)
            pose.position = trap.position
            smoke.rise(.chemical, from: pose, behind: 1, velocity: .zero, &chance)
        }
    }

    /// Damages a car from outside. 0 is the player's car, then come the others.
    public mutating func hit(car i: Int, with blow: Blow) {
        guard vehicles.indices.contains(i), !vehicles[i].isGone else { return }
        hurt(i, blow)
    }

    /// Nothing harms the player's car: for tests whose player does not fight back.
    public var isPlayerUnhurt = false

    public mutating func blowUp(car i: Int) {
        guard vehicles.indices.contains(i), vehicles[i].car.condition.end == nil else { return }
        explode(i)
    }

    /// Damages everything within `radius` of a place, without an explosion to see.
    public mutating func blast(at place: SIMD3<Double>, radius: Float, damage: Int) {
        var events: [Obstacles.Event] = []
        obstacles.blast(at: place, radius: radius, damage: damage, events: &events)
        answer(events)
    }

    // MARK: The player

    public mutating func shiftUp() { vehicles[0].car.shiftUp() }
    public mutating func shiftDown() { vehicles[0].car.shiftDown() }
    public mutating func reverse() { vehicles[0].car.reverse() }

    // MARK: Drawing

    /// The player's car between the last two steps.
    public var shown: Moment { vehicles[0].shown(remainder / Drive.step) }

    /// Everything that moves or can be moved.
    public var instances: [MovingInstance] { instances(withPlayer: true) }

    /// - Parameter withPlayer: false leaves the player's car out, for the view from inside.
    public func instances(withPlayer: Bool) -> [MovingInstance] {
        let t = remainder / Drive.step
        return vehicles.dropFirst(withPlayer ? 0 : 1).flatMap { $0.instances(t) }
            + debris.map { last, now in
                let pose = last.mixed(with: now.pose, t)
                return MovingInstance(model: now.model, position: pose.position, turn: pose.axes)
            }
            + flyers.filter { !$0.isGone }.map { flyer in
                let pose = flyer.last.mixed(with: flyer.pose, t)
                return MovingInstance(model: flyer.scene.model, position: pose.position, turn: pose.axes)
            }
            + gates.filter { !changes.isBroken($0.scene.instance, part: $0.scene.part) }.map { $0.instance(t) }
            + shotInstances(ahead: remainder) + (withPlayer ? [] : vehicles[0].flashes(t, seenFromInside: true))
    }

    /// Explosions and smoke.
    public var sprites: [Sprite] {
        blazes.compactMap { $0.sprite(fireworks, ahead: remainder) } + smoke.sprites(fireworks.smoke, ahead: remainder) + shotSprites
    }
}

extension Pose {
    /// The directions of the car without its place.
    var axes: Transform { Transform(SIMD4(right, 0), SIMD4(up, 0), SIMD4(forward, 0), SIMD4(0, 0, 0, 1)) }

    /// Between two moments that are close together.
    func mixed(with other: Pose, _ t: Float) -> Pose {
        var pose = self
        pose.position += (other.position - position) * Double(t)
        pose.up = simd_normalize(simd_mix(up, other.up, SIMD3(repeating: t)))
        pose.forward = simd_mix(forward, other.forward, SIMD3(repeating: t))
        pose.right = simd_normalize(simd_cross(pose.up, pose.forward))
        pose.forward = simd_cross(pose.right, pose.up)
        return pose
    }
}

extension simd_float4x4 {
    /// Positive turns right.
    public init(aboutY angle: Float) {
        let s = sin(angle), c = cos(angle)
        self.init(SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1))
    }

    /// Positive rolls forward.
    init(aboutX angle: Float) {
        let s = sin(angle), c = cos(angle)
        self.init(SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1))
    }
}

/// For tests: somebody who drives the player's car after others.
public struct Chauffeur: Sendable {
    private var driver = Driver()

    public init() {}

    /// What to do with the pedals and the wheel in the next step.
    /// - Parameter car: whom to follow, by the place in the drive's list.
    public mutating func controls(in drive: Drive, after car: Int) -> Controls {
        guard drive.vehicles.indices.contains(car) else { return Controls() }
        let leader = drive.vehicles[car].car
        driver.take(.follow(.car(car), right: 0, ahead: -12))
        driver.drive(drive.car, in: Driver.Surroundings(roads: drive.roads, ground: drive.ground, paths: [], obstacles: drive.obstacles, leader: (leader.pose, leader.velocity)), Drive.step)
        return driver.controls
    }
}
