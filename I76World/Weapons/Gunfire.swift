import I76Formats
import simd

/// Everything that has left a weapon and is still around.
struct Gunfire: Sendable {
    /// A part of a cluster bomb on its way to the ground.
    struct Bomblet: Sendable {
        var look: ShotLook
        /// Of the cluster, by `Projectile.Target`.
        var sounds: [String?]
        var damage: Int
        var place: SIMD3<Double>
        /// Seconds until it goes off.
        var delay: Float
    }

    var shots: [Shot] = []
    /// What is left of the smoke behind shots that have ended.
    var trails: [Trail] = []
    var traps: [Trap] = []
    var bomblets: [Bomblet] = []
    /// When a flame last left a mark on something.
    var lastBurn = 0.0

    /// Of shots or traps of one kind.
    private static let most = 160

    mutating func add(_ shot: Shot) {
        if shots.count(where: { $0.projectile.kind == shot.projectile.kind }) >= Gunfire.most, let oldest = shots.firstIndex(where: { $0.projectile.kind == shot.projectile.kind }) {
            end(shots.remove(at: oldest))
        }
        shots.append(shot)
    }

    mutating func add(_ trap: Trap) {
        if traps.count(where: { $0.projectile.kind == trap.projectile.kind }) >= Gunfire.most, let oldest = traps.firstIndex(where: { $0.projectile.kind == trap.projectile.kind }) {
            traps.remove(at: oldest)
        }
        traps.append(trap)
    }

    mutating func end(_ shot: Shot) {
        if let trail = shot.trail { trails.append(trail) }
    }
}

/// Where a shot ends.
struct ShotHit {
    /// An object, with the part that is hit: nil for what is left of a broken one.
    enum Thing { case ground, car(Int), flyer(Int), object(Int, kind: Int, part: Int?) }

    var thing: Thing
    /// Part of the way until then.
    var time: Float

    /// Which of the effects of a shot to show (0x4a7190). Nil for none.
    var target: Projectile.Target? {
        switch thing {
        case .ground: .ground
        case .car, .flyer: .car
        case .object(_, let kind, _):
            switch kind {
            case 1, 4, 8, 9: .car
            case 2, 12: .building
            case 3, 11: .scenery
            default: nil
            }
        }
    }
}

// MARK: Weapons in a drive

extension Drive {
    /// Weapons look for cars up to here, in metres.
    static let sight: Float = 650

    mutating func useWeapons(_ controls: Controls) {
        if !vehicles[0].isGone { shoot(0, controls) }
        // The others shoot at whom they attack or guard against. They decide once per picture of the original.
        let decides = steps % 3 == 0
        for i in vehicles.indices.dropFirst() where isAlive(i) && !vehicles[i].car.armament.weapons.isEmpty {
            let mark = mark(of: i)
            vehicles[i].target = mark?.car
            if mark == nil, vehicles[i].sleeps { continue }
            var own = Controls()
            if decides, let mark { own.rows = triggers(of: i, at: mark) }
            shoot(i, own)
        }
        moveShots()
        moveTraps()
        dropBomblets()
        gunfire.trails = gunfire.trails.compactMap { trail in
            var trail = trail
            return trail.fade(Drive.step) ? trail : nil
        }
    }

    // MARK: Aiming

    func isAlive(_ i: Int) -> Bool { !vehicles[i].isGone && vehicles[i].car.condition.end == nil }

    /// The nearest car in a cone of 15 degrees around a direction (0x4a52e0).
    func carInSight(of i: Int, along way: SIMD3<Float>) -> Int? {
        let me = vehicles[i].car.box.middle
        return nearest(from: me, along: way, cosine: 0.9659, except: i) { _, _ in true }
    }

    private func nearest(from place: SIMD3<Double>, along way: SIMD3<Float>, cosine: Float, except own: Int, where fits: (Int, SIMD3<Float>) -> Bool) -> Int? {
        var found: (car: Int, distance: Float)?
        for j in vehicles.indices where j != own && isAlive(j) {
            let there = SIMD3<Float>(vehicles[j].car.box.middle - place), distance = simd_length(there)
            guard distance > 0.1, distance < min(Drive.sight, found?.distance ?? .infinity), simd_dot(there, way) > cosine * distance, fits(j, there / distance) else { continue }
            found = (j, distance)
        }
        return found?.car
    }

    private mutating func shoot(_ i: Int, _ controls: Controls) {
        let car = vehicles[i].car
        guard car.condition.end == nil else {
            for n in car.armament.weapons.indices { vehicles[i].car.armament.weapons[n].stream = 0 }
            return
        }
        guard !car.armament.weapons.isEmpty else { return }
        let front = carInSight(of: i, along: car.pose.forward), back = carInSight(of: i, along: -car.pose.forward)
        var targets: [Int?] = []
        for (n, weapon) in car.armament.weapons.enumerated() {
            let target = switch weapon.fitted.aim {
            case .front: front
            case .back: back
            case .turret: vehicles[i].target
            case .leftHand, .rightHand: controls.hand == weapon.fitted.aim ? carInSight(of: i, along: car.pose.direction(weapon.muzzlePlace.direction(SIMD3(0, 0, 1)))) : nil
            }
            targets.append(target)
            if weapon.fitted.aim == .turret {
                vehicles[i].car.armament.turn(n, to: target.map { car.pose.components(of: lead(weapon, of: car, to: $0)) }, Drive.step)
            } else if weapon.definition.canLift {
                // It points a little up or down to the car ahead of it.
                let way = target.map { car.pose.components(of: lead(weapon, of: car, to: $0)) }
                vehicles[i].car.armament.lift(n, to: way.map { atan2($0.y, simd_length(SIMD2($0.x, $0.z))) } ?? 0, Drive.step)
            }
            if weapon.stream > 0, weapon.sinceShot > 1.5 / weapon.definition.rate {
                vehicles[i].car.armament.weapons[n].stream = max(weapon.stream - 2 * Drive.step / originalFrame, 0)
            }
        }
        let triggers = Armament.Triggers(fire: controls.fire, rows: controls.rows, hand: controls.hand)
        for discharge in vehicles[i].car.armament.fire(triggers, speed: car.speed, Drive.step) {
            let weapon = vehicles[i].car.armament.weapons[discharge.weapon]
            shotsFired += 1
            make(weapon.definition.sound, .car(i), repeats: weapon.definition.soundGoesOn ? .whileMade : .never)
            launch(weapon, discharge, from: i, at: weapon.definition.projectile.kind.aimsAhead ? targets[discharge.weapon] : vehicles[i].target)
        }
    }

    /// From a weapon to where a car will be when the shot arrives.
    private func lead(_ weapon: Armament.Weapon, of car: Car, to target: Int) -> SIMD3<Float> {
        let other = vehicles[target].car, muzzle = car.pose.point((weapon.fitted.aim == .turret ? weapon.gunPlace : weapon.muzzlePlace).origin)
        let way = SIMD3<Float>(other.box.middle - muzzle), projectile = weapon.definition.projectile
        let seconds = min(simd_length(way) / max(projectile.topSpeed, 1), 5), goal = way + other.velocity * seconds
        guard projectile.gravity > 0 else { return goal }
        let level = simd_normalize(SIMD3(goal.x, 0, goal.z))
        return level + SIMD3(0, tan(Drive.lob(weapon.definition, to: SIMD3(goal.x, foot(of: target, from: muzzle).y, goal.z))), 0)
    }

    /// How far up a mortar has to point. Of 120 angles up to 45 degrees the original takes the one whose shot comes down
    /// nearest to the target, and 45 degrees for everything out of reach (0x4a8930).
    /// - Parameter goal: the ground under the target as seen from the muzzle.
    static func lob(_ weapon: WeaponDefinition, to goal: SIMD3<Float>) -> Float {
        let distance = simd_length(SIMD2(goal.x, goal.z)), fall = weapon.projectile.gravity * Shot.gravity
        /// Where it comes down. The shot gets faster or slower on its way, so it is followed step by step.
        func reach(_ angle: Float) -> Float {
            var velocity = SIMD2(cos(angle), sin(angle)) * weapon.speed, place = SIMD2<Float>.zero, last = place
            for _ in 0..<Int(max(weapon.life, 1) / Drive.step) {
                let speed = simd_length(velocity)
                velocity *= 1 + (weapon.projectile.topSpeed - speed) * Drive.step / max(speed, 1)
                velocity.y -= fall * Drive.step
                last = place
                place += velocity * Drive.step
                if velocity.y < 0, place.y <= goal.y { break }
            }
            let share = place.y < last.y ? (last.y - goal.y) / (last.y - place.y) : 1
            return last.x + (place.x - last.x) * min(max(share, 0), 1)
        }
        guard fall > 0, reach(.pi / 4) > distance else { return .pi / 4 }
        let throwing = (0..<120).map { step in
            let angle = Float(step) * 0.375 * .pi / 180
            return (angle: angle, miss: abs(reach(angle) - distance))
        }
        return throwing.min { $0.miss < $1.miss }?.angle ?? .pi / 4
    }

    /// The ground under a car as seen from a muzzle.
    private func foot(of target: Int, from muzzle: SIMD3<Double>) -> SIMD3<Float> {
        var place = vehicles[target].car.box.middle
        place.y = ground.contact(place).height
        return SIMD3<Float>(place - muzzle)
    }

    // MARK: Firing

    private mutating func launch(_ weapon: Armament.Weapon, _ discharge: Armament.Discharge, from i: Int, at target: Int?) {
        let car = vehicles[i].car, definition = weapon.definition
        var place = Pose(weapon.muzzlePlace, in: car.pose)
        switch definition.projectile.kind {
        case .fire, .gas, .napalm:
            let stream = min(weapon.stream + 1, Flames.longest)
            vehicles[i].car.armament.weapons[discharge.weapon].stream = stream
            burn(weapon, stream, from: i, place)
        case .oil, .caltrops, .flames, .mine, .blox:
            gunfire.add(Trap(definition, weapon.fitted.shots, from: place, by: i, velocity: car.velocity, age: discharge.age, on: ground, &chance))
        default:
            if definition.kind == .mortar {
                var level = SIMD3(place.forward.x, 0, place.forward.z)
                level = simd_length(level) > 0.01 ? simd_normalize(level) : car.pose.forward
                // Without a target it throws a little upwards (0x46f1d0).
                let angle = target.map { Drive.lob(definition, to: foot(of: $0, from: place.position)) } ?? (asin(min(max(place.forward.y, -1), 1)) + 0.244346)
                place.forward = level * cos(angle) + SIMD3(0, sin(angle), 0)
            }
            gunfire.add(Shot(definition, weapon.fitted.shots, from: place, by: i, at: definition.projectile.kind == .heatSeeker ? nil : target, age: discharge.age, &chance))
        }
    }

    /// The first thing in the way takes some damage, about twenty times per second.
    private mutating func burn(_ weapon: Armament.Weapon, _ stream: Float, from i: Int, _ muzzle: Pose) {
        let projectile = weapon.definition.projectile, places = Flames.places(stream, from: muzzle)
        let damage = Flames.damage(weapon.definition.damage, factor: factor(of: i))
        for k in places.indices.dropFirst(2) {
            let way = SIMD3<Float>(places[k] - places[k - 1])
            guard let hit = firstHit(from: places[k - 1], way: way, except: i) else { continue }
            answer(to: hit, at: places[k - 1] + SIMD3<Double>(way * hit.time), damage, Blow.Kind(projectile.damage), projectile.damage, by: .car(i), isScaled: true)
            if time - gunfire.lastBurn > 0.1, let target = hit.target, let effect = weapon.fitted.shots.effects[target.rawValue] {
                gunfire.lastBurn = time
                setOff(effect, at: places[k - 1], isShot: true)
                make(projectile.sounds[target.rawValue], .place(places[k - 1]), repeats: .onceMore)
            }
            return
        }
    }

    // MARK: Flying

    private mutating func moveShots() {
        let shots = gunfire.shots
        gunfire.shots = []
        for var shot in shots {
            guide(&shot)
            let way = shot.steer(Drive.step), start = shot.position
            // A Chemical Mortar's shell feels only cars and the ground (0x435cc0, 0x4a7800).
            let isChemical = shot.projectile.kind == .chemical
            if let hit = firstHit(from: start, way: way, except: shot.sparesShooter ? shot.shooter : nil, onlyCars: isChemical) {
                shot.move(by: way * hit.time)
                if isChemical {
                    // A car is hit as by any shot; on the ground nothing happens. Then the shell stays there (0x4acb39).
                    if case .car = hit.thing { strike(shot, hit) }
                    gunfire.end(shot)
                    gunfire.traps.append(Trap(landing: shot, on: ground))
                    continue
                }
                gunfire.end(shot)
                strike(shot, hit)
                if shot.projectile.kind == .cluster { scatter(shot) }
                continue
            }
            shot.move(by: way)
            if shot.age < shot.life { gunfire.shots.append(shot) } else { gunfire.end(shot) }
        }
    }

    /// What a shot does where it hits: its explosion, its sound and its damage.
    private mutating func strike(_ shot: Shot, _ hit: ShotHit) {
        hits += 1
        // A little before the thing, so that it can be seen.
        let back = shot.position - SIMD3<Double>(shot.forward * min(2, shot.flown))
        if let target = hit.target {
            if let effect = shot.look.effects[target.rawValue] { setOff(effect, at: back, isShot: true, by: .car(shot.shooter)) }
            make(shot.projectile.sounds[target.rawValue], .place(back))
        }
        answer(to: hit, at: shot.position, shot.damage, shot.projectile.kind == .pistolBullet ? .pistol : Blow.Kind(shot.projectile.damage), shot.projectile.damage, by: .car(shot.shooter))
    }

    /// The first thing on a straight way, as long as one step.
    /// - Parameter own: a car that cannot be hit.
    /// - Parameter onlyCars: cars and the ground, not the scenery or what flies.
    func firstHit(from place: SIMD3<Double>, way: SIMD3<Float>, except own: Int?, onlyCars: Bool = false) -> ShotHit? {
        var first: ShotHit?
        let length = simd_length(way)
        for j in vehicles.indices where j != own && !vehicles[j].isGone {
            let box = vehicles[j].car.box, motion = box.velocity * Drive.step
            let around = Double(box.radius + length + simd_length(motion))
            guard simd_distance_squared(box.middle, place) < around * around else { continue }
            // Seen from the car, which has already made its step.
            let start = box.pose.inside(place + SIMD3<Double>(motion)), step = box.pose.components(of: way - motion)
            if let hit = box.entry(of: start, moving: step), hit.time <= 1, hit.time < first?.time ?? .infinity { first = ShotHit(thing: .car(j), time: hit.time) }
        }
        for j in flyers.indices where !onlyCars && !flyers[j].isGone {
            let box = flyers[j].box
            guard simd_distance_squared(box.middle, place) < pow(Double(box.radius + length), 2) else { continue }
            if let hit = box.entry(of: box.pose.inside(place), moving: box.pose.components(of: way)), hit.time <= 1, hit.time < first?.time ?? .infinity {
                first = ShotHit(thing: .flyer(j), time: hit.time)
            }
        }
        if !onlyCars, let hit = obstacles.hit(from: place, way: way), hit.time < first?.time ?? .infinity { first = ShotHit(thing: .object(hit.entry, kind: hit.kind, part: hit.part), time: hit.time) }
        // The ground is felt for in steps of a metre, then the place is narrowed down.
        func isBelow(_ t: Float) -> Bool {
            let p = place + SIMD3<Double>(way * t)
            return p.y <= ground.contact(p).height
        }
        let steps = max(Int(length.rounded(.up)), 1), end = first?.time ?? 1
        for k in 1...steps {
            let t = Float(k) / Float(steps)
            if t - 1 / Float(steps) > end { break }
            guard isBelow(t) else { continue }
            var low = t - 1 / Float(steps), high = t
            for _ in 0..<6 { if isBelow((low + high) / 2) { high = (low + high) / 2 } else { low = (low + high) / 2 } }
            return high < end ? ShotHit(thing: .ground, time: high) : first
        }
        return first
    }

    /// - Parameters:
    ///   - kind: what the armour of a car makes of it.
    ///   - kinds: how scenery takes it.
    ///   - isScaled: the difficulty is already in `damage`.
    private mutating func answer(to hit: ShotHit, at place: SIMD3<Double>, _ damage: Int, _ kind: Blow.Kind, _ kinds: DamageKinds, by who: Actor = .nothing,
                                 isScaled: Bool = false) {
        var damage = damage
        if case .car(let shooter) = who, kind != .pistol, !isScaled { damage = scaled(damage, by: shooter) }
        switch hit.thing {
        case .ground: break
        case .car(let j):
            // A shot's damage is shared evenly among its kinds, in whole points (0x4a7741 to 0x4a77c1); a car's armour then
            // takes every share alike (0x465862), so a shot of two kinds loses what the halving rounds off.
            let count = [DamageKinds.bullets, .explosive, .fire, .impact].count { kinds.contains($0) }
            if count > 1 { damage = damage / count * count }
            hurt(j, Blow(kind, damage, at: vehicles[j].car.pose.inside(place)), by: who)
        case .flyer(let j): hurt(flyer: j, damage, by: who)
        case .object(let entry, _, let part):
            if let script { objectContacts[obstacles.instance(entry), default: Contacts()].note(.shot, by: who, at: script.runs) }
            var events: [Obstacles.Event] = []
            obstacles.strike(entry, part: part, by: damage, kinds: kinds, events: &events)
            answer(events, by: who)
        }
    }

    /// Missiles that find their way (0x4aa620 and 0x4aa9f0).
    private mutating func guide(_ shot: inout Shot) {
        switch shot.projectile.kind {
        case .heatSeeker:
            // It sees the heat only from the front or from behind.
            func glows(_ j: Int, _ way: SIMD3<Float>) -> Bool { abs(simd_dot(way, vehicles[j].car.pose.forward)) > 0.94 }
            func way(to j: Int) -> SIMD3<Float> { simd_normalize(SIMD3<Float>(vehicles[j].car.box.middle - shot.position)) }
            if let target = shot.target, !isAlive(target) || !glows(target, way(to: target)) { shot.target = nil }
            if shot.target == nil { shot.target = nearest(from: shot.position, along: shot.forward, cosine: 0.9397, except: shot.shooter, where: glows) }
            if let target = shot.target { shot.point(to: way(to: target)) }
        case .radarSeeker:
            if let target = shot.target, !isAlive(target) || vehicles[target].car.extras.runs(.radarJammer) { shot.target = nil }
            if let target = shot.target { shot.turn(to: SIMD3<Float>(vehicles[target].car.box.middle - shot.position), Drive.step) }
            shot.rise(to: ground.contact(shot.position).height + 0.5)
        case .forgetMeNot:
            // It flies like the radar missile but never lets go of its car: no jammer and no wreck shakes it off (0x4ab1c0
            // leaves out the first part of 0x4aa9f0).
            if let target = shot.target { shot.turn(to: SIMD3<Float>(vehicles[target].car.box.middle - shot.position), Drive.step) }
            shot.rise(to: ground.contact(shot.position).height + 0.5)
        default: break
        }
    }

    /// The player's shots do more or less damage by the difficulty, the handgun's excepted (0x4a76a0, 0x4443a8).
    func scaled(_ damage: Int, by shooter: Int) -> Int {
        shooter == 0 ? Int(Float(damage) * options.difficulty.damageFactor) : damage
    }

    /// What the difficulty makes of the damage of a car's weapons: the player's only (0x4a76e7, 0x4443a8).
    func factor(of shooter: Int) -> Float { shooter == 0 ? options.difficulty.damageFactor : 1 }

    // MARK: Cluster bombs

    private mutating func scatter(_ shot: Shot) {
        for _ in 0...(8 + min(Int(chance.even() * 4), 3)) {
            let place = shot.position + SIMD3(Double(chance.even() * 20 - 10), 0, Double(chance.even() * 20 - 10))
            gunfire.bomblets.append(Gunfire.Bomblet(look: shot.look, sounds: shot.projectile.sounds, damage: scaled(shot.damage, by: shot.shooter), place: place,
                                                         delay: chance.even() * 1.8))
        }
    }

    private mutating func dropBomblets() {
        let bomblets = gunfire.bomblets
        gunfire.bomblets = []
        for var bomblet in bomblets {
            bomblet.delay -= Drive.step
            guard bomblet.delay <= 0 else { gunfire.bomblets.append(bomblet); continue }
            var place = bomblet.place
            place.y = ground.contact(place).height
            if let effect = bomblet.look.effects[Projectile.Target.ground.rawValue] { setOff(effect, at: place, isShot: true) }
            make(bomblet.sounds[Projectile.Target.ground.rawValue], .place(place))
            // Onto whatever stands there.
            let above = place + SIMD3(0, 4, 0)
            if let hit = firstHit(from: above, way: SIMD3(0, -4, 0), except: nil) { answer(to: hit, at: above, bomblet.damage, .blast, .explosive) }
        }
    }

    // MARK: Mines, oil and fire

    private mutating func moveTraps() {
        let traps = gunfire.traps
        gunfire.traps = []
        for var trap in traps {
            let frame = Int(trap.age / originalFrame)
            guard trap.step(Drive.step, on: ground) else { continue }
            var stays = true
            for j in vehicles.indices where !vehicles[j].isGone && !(trap.sparesShooter && j == trap.shooter) && isOver(trap.position, j) {
                switch trap.projectile.kind {
                case .oil: vehicles[j].car.slip()
                case .caltrops:
                    // Every frame of the original that a car stands on them (0x4aa2d0, 0x466eb0).
                    if Int(trap.age / originalFrame) > frame, vehicles[j].car.puncture(at: trap.position) { make("tblow.wav", .car(j)) }
                case .chemical:
                    // Like a mine that does not go away: every frame of the original that a car touches it (0x4aca7c).
                    guard Int(trap.age / originalFrame) > frame else { break }
                    if let effect = trap.look.effects[Projectile.Target.car.rawValue] { setOff(effect, at: trap.position, isShot: true, by: .car(trap.shooter)) }
                    make(trap.projectile.sounds[Projectile.Target.car.rawValue], .place(trap.position))
                    hurt(j, Blow(Blow.Kind(trap.projectile.damage), scaled(trap.damage, by: trap.shooter), at: vehicles[j].car.pose.inside(trap.position)), by: .car(trap.shooter))
                    hits += 1
                case .flames:
                    // As often as the original looks.
                    if Int(trap.age / originalFrame) > frame { hurt(j, Blow(.fire, scaled(trap.damage, by: trap.shooter), at: vehicles[j].car.pose.inside(trap.position)), by: .car(trap.shooter)) }
                default:
                    if let effect = trap.look.effects[Projectile.Target.car.rawValue] { setOff(effect, at: trap.position, isShot: true, by: .car(trap.shooter)) }
                    make(trap.projectile.sounds[Projectile.Target.car.rawValue], .place(trap.position))
                    hurt(j, Blow(Blow.Kind(trap.projectile.damage), scaled(trap.damage, by: trap.shooter), at: vehicles[j].car.pose.inside(trap.position)), by: .car(trap.shooter))
                    hits += 1
                    stays = false
                }
                if !stays { break }
            }
            if stays { gunfire.traps.append(trap) }
        }
    }

    /// Cars do not reach down to the ground with their boxes, so the place may lie below.
    private func isOver(_ place: SIMD3<Double>, _ j: Int) -> Bool {
        let car = vehicles[j].car, p = car.pose.inside(place)
        return p.x > car.spec.low.x && p.x < car.spec.high.x && p.z > car.spec.low.z && p.z < car.spec.high.z && p.y > -1 && p.y < car.spec.high.y
    }

    /// Something that has left a weapon.
    public struct Missile: Sendable {
        public let kind: Projectile.Kind
        public let position: SIMD3<Double>
    }

    /// Parts of cluster bombs that have not gone off yet.
    public var falling: Int { gunfire.bomblets.count }

    /// Where a weapon of the player's car points, in the space of the car.
    public struct Muzzle: Sendable {
        public let name: String
        public let aim: FittedWeapon.Aim
        public let place: SIMD3<Float>
        public let forward: SIMD3<Float>
    }

    public var muzzles: [Muzzle] {
        vehicles[0].car.armament.weapons.map { Muzzle(name: $0.definition.name, aim: $0.fitted.aim, place: $0.muzzlePlace.origin, forward: $0.muzzlePlace.direction(SIMD3(0, 0, 1))) }
    }

    /// What flies through the air now.
    public var flying: [Missile] { gunfire.shots.map { Missile(kind: $0.projectile.kind, position: $0.position) } }
    /// What lies around and waits for cars.
    public var lying: [Missile] { gunfire.traps.map { Missile(kind: $0.projectile.kind, position: $0.position) } }

    // MARK: Drawing

    /// Shots that are pictures, not models.
    var shotSprites: [Sprite] { gunfire.shots.compactMap { $0.sprite(ahead: remainder) } }

    /// Mines and missiles as models. Oil and fire too, flat on the ground.
    func shotInstances(ahead: Float) -> [MovingInstance] {
        gunfire.shots.compactMap { shot in
            guard let model = shot.look.model else { return nil }
            let right = simd_normalize(simd_cross(abs(shot.forward.y) < 0.99 ? SIMD3(0, 1, 0) : SIMD3(0, 0, 1), shot.forward))
            let axes = Transform(SIMD4(right, 0), SIMD4(simd_cross(shot.forward, right), 0), SIMD4(shot.forward, 0), SIMD4(0, 0, 0, 1))
            return MovingInstance(model: model, position: shot.position + SIMD3<Double>(shot.velocity * ahead), turn: axes)
        } + gunfire.traps.compactMap { trap in trap.look.model.map { MovingInstance(model: $0, position: trap.position, turn: trap.axes) } }
    }

    /// Bright traces, smoke behind missiles, and flames.
    public var streaks: [Streak] {
        let ahead = remainder
        var streaks = gunfire.shots.flatMap { $0.streaks(ahead: ahead) } + gunfire.trails.flatMap { $0.streaks() }
        for vehicle in vehicles where !vehicle.isGone {
            for weapon in vehicle.car.armament.weapons where weapon.stream >= 1 {
                let muzzle = Pose(weapon.muzzlePlace, in: vehicle.shown(ahead / Drive.step).pose)
                streaks += Flames.streaks(Flames.places(weapon.stream, from: muzzle), weapon.fitted.shots.flames, time: time)
            }
        }
        return streaks
    }
}

extension Projectile.Kind {
    /// Bullets, shells, plain rockets and the 4Get-U-Not go for the car in front of the weapon, everything else for the chosen
    /// target (0x4a6f98).
    fileprivate var aimsAhead: Bool { [.bullet, .pistolBullet, .shell, .rocket, .forgetMeNot].contains(self) }
}

extension WeaponDefinition {
    /// Fixed weapons that tilt a little towards the car ahead of them (0x4a5780).
    fileprivate var canLift: Bool { kind == .gun || kind == .missile && (number == 0 || number == 5) }
}
