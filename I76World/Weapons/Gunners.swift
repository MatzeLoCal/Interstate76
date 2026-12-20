import simd

// How the other drivers pull their triggers (0x414ef0 and 0x418200). The rules are in Claude/Docs/FIGHTING.md.
extension Drive {
    /// The way a car fights now, by the number of the original's state, or nil if it does not attack. For tests.
    public func tactic(of car: Int) -> String? {
        guard vehicles[car].driver.isOrdered, case .attack = vehicles[car].driver.order, isAlive(car) else { return nil }
        let fight = vehicles[car].driver.fight
        return fight.waits ? "waits" : "tactic \(fight.tactic)"
    }

    /// Something that a driver shoots at.
    struct Mark {
        var middle: SIMD3<Double>
        var velocity: SIMD3<Float>
        /// A car or a thing of the scenery, so that a shot that would hit it first does not stop the trigger.
        var car: Int?
        var instance: Int?
        var isCar: Bool { car != nil }
    }

    /// What a driver with orders shoots at: whom it attacks or guards against (the end of 0x412830).
    func mark(of i: Int) -> Mark? {
        guard i > 0, vehicles[i].driver.isOrdered else { return nil }
        let actor: Actor
        switch vehicles[i].driver.order {
        case .attack(let other), .protect(let other): actor = other
        default: return nil
        }
        switch actor {
        case .car(let j):
            guard j != i, vehicles.indices.contains(j), isAlive(j) else { return nil }
            return Mark(middle: vehicles[j].car.box.middle, velocity: vehicles[j].car.velocity, car: j)
        case .flyer(let j):
            guard flyers.indices.contains(j), !flyers[j].isGone else { return nil }
            return Mark(middle: flyers[j].box.middle, velocity: flyers[j].velocity)
        case .object(let instance):
            guard !isDead(actor), let place = middle(of: actor) else { return nil }
            return Mark(middle: place, velocity: .zero, instance: instance)
        case .nothing: return nil
        }
    }

    /// One pull for each weapon whose rule says that it hits now. Asked once per picture of the original.
    mutating func triggers(of i: Int, at mark: Mark) -> UInt8 {
        var rows: UInt8 = 0
        for n in vehicles[i].car.armament.weapons.indices {
            let weapon = vehicles[i].car.armament.weapons[n]
            guard let row = weapon.fitted.row, weapon.works, weapon.ammunition > 0, wouldHit(i, with: weapon, mark) else { continue }
            rows |= 1 << UInt8(row)
        }
        return rows
    }

    /// 0x418200 by the class of the weapon.
    private mutating func wouldHit(_ i: Int, with weapon: Armament.Weapon, _ mark: Mark) -> Bool {
        switch weapon.definition.kind {
        case .pistol, .gun: meetsShots(i, weapon, mark, share: 1)
        case .missile: Driver.isFiredFromAfar(weapon.definition) ? isInFront(i, weapon, mark) : meetsShots(i, weapon, mark, share: 0.7)
        case .mortar: canLob(i, weapon, mark)
        case .flamethrower: canBurn(i, weapon, mark)
        case .dropper: willRunOver(i, mark)
        }
    }

    /// Guns and rockets: with a chance by the skill, if the shots would pass the target closely when it gets there.
    /// Where it will be is guessed with an error by the accuracy (0x41850a).
    private mutating func meetsShots(_ i: Int, _ weapon: Armament.Weapon, _ mark: Mark, share: Float) -> Bool {
        let driver = vehicles[i].driver
        var dice = driver.dice
        defer { vehicles[i].driver.dice = dice }
        guard dice.roll(1000) + dice.roll(1000) + dice.roll(1000) <= Int(6000 * driver.fireSkill) else { return false }
        let muzzle = Pose(weapon.muzzlePlace, in: vehicles[i].car.pose), projectile = weapon.definition.projectile
        let speed = max(projectile.topSpeed, 1), distance = Float(simd_distance(mark.middle, muzzle.position))
        let time = distance / speed + Float(dice.roll(1000) - 500) * (1 - driver.accuracy) * 1.1 * 0.0005
        guard time >= 0, time < 4 else { return false }
        let there = mark.middle + SIMD3<Double>(mark.velocity * time)
        let fall = 0.5 * projectile.gravity * Shot.gravity * time * time
        let shot = muzzle.position + SIMD3<Double>(muzzle.forward * speed * time - SIMD3(0, fall, 0))
        let me = vehicles[i].car.pose.position, level = Float(simd_distance_squared(SIMD2(me.x, me.z), SIMD2(mark.middle.x, mark.middle.z)))
        let near: Float = mark.isCar ? (level < 144 ? 3 : level < 625 ? 6 : 10) * share : 20
        return Float(simd_distance(shot, there)) < near && isClear(from: muzzle.position, to: mark, except: i)
    }

    /// Missiles that find their way: with a chance by the skill, if the target is up to 250 metres away and in front of
    /// the weapon (0x418256).
    private mutating func isInFront(_ i: Int, _ weapon: Armament.Weapon, _ mark: Mark) -> Bool {
        let skill = vehicles[i].driver.fireSkill
        guard vehicles[i].driver.dice.roll(5000) <= Int(1000 * skill * skill) else { return false }
        let muzzle = Pose(weapon.muzzlePlace, in: vehicles[i].car.pose), way = SIMD3<Float>(mark.middle - muzzle.position)
        let squared = simd_length_squared(way)
        guard squared < 62_500, squared > 0.01 else { return false }
        let cosine = simd_dot(way, muzzle.forward) / squared.squareRoot()
        return cosine > (squared < 625 ? 0.95 : 0.85) && isClear(from: muzzle.position, to: mark, except: i)
    }

    /// Mortars: with a chance by the skill, when the turret faces the target and it is within reach (0x418e08).
    private mutating func canLob(_ i: Int, _ weapon: Armament.Weapon, _ mark: Mark) -> Bool {
        let skill = vehicles[i].driver.fireSkill
        guard vehicles[i].driver.dice.roll(1000) + vehicles[i].driver.dice.roll(1000) <= Int(3500 * skill), weapon.isOnTarget else { return false }
        let me = vehicles[i].car.pose.position, fall = weapon.definition.projectile.gravity * Shot.gravity
        let reach = fall > 0 ? weapon.definition.speed * weapon.definition.speed / fall : 250
        return Float(simd_distance(SIMD2(me.x, me.z), SIMD2(mark.middle.x, mark.middle.z))) < 0.95 * reach
    }

    /// Flamethrowers: when the target is within 20 metres in front (0x418c5a).
    private func canBurn(_ i: Int, _ weapon: Armament.Weapon, _ mark: Mark) -> Bool {
        let muzzle = Pose(weapon.muzzlePlace, in: vehicles[i].car.pose), way = SIMD3<Float>(mark.middle - muzzle.position)
        let squared = simd_length_squared(way)
        return squared < 400 && squared > 0.01 && simd_dot(way, muzzle.forward) / squared.squareRoot() > 0.85
    }

    /// Mines, oil and the like: going forwards, when a car behind will be within 2.5 metres of where the car is now in
    /// less than seven seconds (0x41929e).
    private func willRunOver(_ i: Int, _ mark: Mark) -> Bool {
        let car = vehicles[i].car
        guard mark.isCar, car.selector != .reverse else { return false }
        let here = car.pose.position, way = SIMD3<Float>(mark.middle - here)
        guard simd_dot(way, car.pose.forward) < 0 else { return false }
        let pace = simd_length(mark.velocity), time = pace < 0.001 ? 9.9 : simd_length(way) / pace
        guard time < 7 else { return false }
        let there = mark.middle + SIMD3<Double>(mark.velocity * time)
        return simd_distance_squared(SIMD2(there.x, there.z), SIMD2(here.x, here.z)) < 6.25
    }

    /// Nothing but the target on the way to it: no scenery, no ground and no other car (0x417bf0 and 0x436750).
    private func isClear(from start: SIMD3<Double>, to mark: Mark, except own: Int) -> Bool {
        let way = SIMD3<Float>(mark.middle - start), length = simd_length(way)
        // Pieces short enough for the grid of the scenery.
        let pieces = max(Int((length / 20).rounded(.up)), 1)
        for k in 0..<pieces {
            let from = start + SIMD3<Double>(way * Float(k) / Float(pieces))
            guard let hit = firstHit(from: from, way: way / Float(pieces), except: own) else { continue }
            switch hit.thing {
            case .car(let j): return j == mark.car
            case .object(let entry, _, _): return obstacles.instance(entry) == mark.instance
            case .flyer: return mark.car == nil && mark.instance == nil
            case .ground: return false
            }
        }
        return true
    }
}
