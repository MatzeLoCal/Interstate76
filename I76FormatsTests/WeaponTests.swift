import I76Formats
import I76World
import Testing
import simd

/// The weapons of the game on made-up ground, against cars with 100 points of armour on each side.
struct WeaponTests {
    private static func weapon(_ file: String) throws -> WeaponDefinition { try WeaponDefinition(try TestData.files().read(file + ".gdf")) }

    private static func place(_ x: Float, _ y: Float, _ z: Float, yaw: Float = 0) -> Transform {
        var place = Transform(aboutY: yaw * .pi / 180)
        place.columns.3 = SIMD4(x, y, z, 1)
        return place
    }

    private static func car(_ weapons: [FittedWeapon] = [], specials: [Special] = [], x: Float = 2000, z: Float = 2000, yaw: Float = 0) throws -> SceneCar {
        SceneCar(name: "test", spec: try DrivingTests.spec(), weapons: weapons, specials: specials, start: place(x, 100, z, yaw: yaw))
    }

    private static func fitted(_ file: String, row: Int = 0, aim: FittedWeapon.Aim? = nil) throws -> FittedWeapon {
        let weapon = try weapon(file), aim = aim ?? (weapon.isTurret ? .turret : weapon.kind == .dropper ? .back : .front)
        let mount = weapon.kind == .dropper ? place(0, 0.4, -2.5, yaw: 180) : place(0, 1, 1, yaw: aim == .back ? 180 : 0)
        return FittedWeapon(weapon, row: row, aim: aim, mount: mount)
    }

    private static func run(_ drive: inout Drive, _ seconds: Float, _ controls: Controls = Controls(), until: (Drive) -> Bool = { _ in false }) {
        for _ in 0..<Int((seconds / Drive.step).rounded()) where !until(drive) { drive.step(controls) }
    }

    private static func trigger(throttle: Float = 0) -> Controls {
        var controls = Controls(throttle: throttle, steering: 0)
        controls.fire = true
        return controls
    }

    /// What a car has lost altogether.
    private static func lost(_ car: Car) -> Int {
        let c = car.condition
        return (c.armour + c.chassis + [c.engine, c.suspension, c.brakes] + c.tyres.compactMap(\.self)).reduce(0) { $0 + $1.new - $1.left }
    }

    // MARK: Files

    @Test func theFilesDescribeTheWeapons() throws {
        let machineGun = try Self.weapon("gmmedium"), rocket = try Self.weapon("gdumb"), mine = try Self.weapon("glandmin"), turret = try Self.weapon("tcmedium")
        #expect(machineGun.kind == .gun && machineGun.damage == 25 && machineGun.ammunition == 2000 && machineGun.rate == 10 && machineGun.speed == 150)
        #expect(machineGun.projectile.kind == .bullet && machineGun.projectile.damage == .bullets && machineGun.flash == "xmuzz1.xdf")
        #expect(rocket.kind == .missile && rocket.burst == 3 && rocket.projectile.topSpeed == 450 && rocket.projectile.damage == .explosive)
        #expect(mine.kind == .dropper && mine.life == 1000 && mine.projectile.kind == .mine && mine.projectile.gravity == 1)
        #expect(turret.isTurret && !machineGun.isTurret && turret.model(.turret).count == 2 && machineGun.model(.top).count == 1)
        #expect(WeaponDefinition.handgun.projectile.damage == .fire)
    }

    /// Every weapon of every car points where it should, and its shots begin close to the car.
    @Test func everyWeaponFitsItsCar() throws {
        let files = try TestData.files()
        var count = 0, turrets = 0
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            for car in scene.others + (scene.player.map { [$0] } ?? []) {
                let drive = Drive(car, on: scene.ground)
                for muzzle in drive.muzzles {
                    count += 1
                    let way = muzzle.forward
                    switch muzzle.aim {
                    case .front: #expect(way.z > 0.95, "\(car.name) \(muzzle.name) \(way)")
                    // One car drops its mines to the side.
                    case .back: #expect(way.z < (muzzle.name == "Landmines" ? -0.4 : -0.95), "\(car.name) \(muzzle.name) \(way)")
                    case .turret: (turrets, _) = (turrets + 1, #expect(way.z > 0.95, "\(car.name) \(muzzle.name) \(way)"))
                    case .leftHand: #expect(way.x < -0.9)
                    case .rightHand: #expect(way.x > 0.9)
                    }
                    let box = (car.spec.low - 1.5, car.spec.high + SIMD3(1.5, 2, 7))
                    #expect(all(muzzle.place .> box.0) && all(muzzle.place .< box.1), "\(car.name) \(muzzle.name) \(muzzle.place)")
                }
            }
        }
        print("measured: \(count) weapons on the cars of all missions, \(turrets) of them turrets")
        #expect(count > 1000)
    }

    private func all(_ mask: SIMDMask<SIMD3<Int32>>) -> Bool { mask[0] && mask[1] && mask[2] }

    // MARK: Firing

    /// All 43 weapon files: the number of shots in ten seconds, and what happens when nothing is left.
    @Test func everyWeaponFiresAtItsRateUntilItIsEmpty() throws {
        let files = try TestData.files(), ground = try DrivingTests.ground()
        var count = 0
        for name in files.names where name.hasSuffix(".gdf") {
            let file = String(name.dropLast(4)), weapon = try Self.weapon(file)
            var drive = Drive(try Self.car([try Self.fitted(file)]), on: ground)
            Self.run(&drive, 10, Self.trigger())
            // Oil and fire drop slowly while the car stands.
            let interval = weapon.name == "Oil Slick" || weapon.name == "Fire-Dropper" ? 1 : 1 / weapon.rate
            let burst = Float(weapon.burst - 1) * interval + max(interval, weapon.pause), whole = (10 / burst).rounded(.down)
            let rest = min(Int((10 - whole * burst) / interval) + 1, weapon.burst), expected = min(Int(whole) * weapon.burst + rest, weapon.ammunition)
            #expect(abs(drive.shotsFired - expected) <= 1, "\(name): \(drive.shotsFired) shots instead of \(expected)")
            #expect(drive.car.armament.weapons[0].ammunition == weapon.ammunition - drive.shotsFired)
            count += 1
            guard weapon.ammunition < 100 else { continue }
            Self.run(&drive, Float(weapon.ammunition) * burst + 5, Self.trigger())
            #expect(drive.car.armament.weapons[0].ammunition == 0 && drive.shotsFired == weapon.ammunition, "\(name)")
        }
        #expect(count == 43)
    }

    @Test func aBurstGoesOnWithoutTheTrigger() throws {
        var drive = Drive(try Self.car([try Self.fitted("gdumb")]), on: try DrivingTests.ground())
        drive.step(Self.trigger())
        #expect(drive.shotsFired == 1)
        Self.run(&drive, 3)
        #expect(drive.shotsFired == 3)
    }

    @Test func eachLineHasItsOwnTrigger() throws {
        var drive = Drive(try Self.car([try Self.fitted("gmmedium"), try Self.fitted("gcmedium", row: 1)]), on: try DrivingTests.ground())
        var controls = Controls()
        controls.rows = 2
        Self.run(&drive, 1, controls)
        let weapons = drive.car.armament.weapons
        #expect(weapons[0].ammunition == 2000 && weapons[1].ammunition < 300)
    }

    // MARK: Hitting

    @Test func bulletsTakeTheArmourOfTheSideTheyHit() throws {
        let ground = try DrivingTests.ground()
        for (yaw, side) in [(Float(0), Condition.Side.back), (180, .front), (90, .right), (-90, .left)] {
            var drive = Drive(try Self.car([try Self.fitted("gmmedium")]), others: [try Self.car(z: 2050, yaw: yaw)], on: ground)
            Self.run(&drive, 1, Self.trigger()) { $0.shotsFired == 3 }
            Self.run(&drive, 1)
            let condition = drive.otherCars[0].condition
            #expect(condition.armour[side.rawValue].left == 25, "\(side): \(condition.armour.map(\.left))")
            #expect(Self.lost(drive.otherCars[0]) == 75 && drive.hits == 3)
        }
    }

    /// The handgun only scratches a car in good condition. It kills the driver of one that is damaged inside or has lost
    /// the armour of one side, and the car stays whole.
    @Test func thePistolKillsTheDriverOfADamagedCar() throws {
        let pistol = FittedWeapon(.handgun, row: nil, aim: .rightHand, mount: Self.place(0.5, 1, 0, yaw: 90))
        var drive = Drive(try Self.car([pistol]), others: [try Self.car(x: 2010)], on: try DrivingTests.ground())
        var controls = Self.trigger()
        Self.run(&drive, 1, controls)
        #expect(drive.shotsFired == 0, "the hand is not out of the window")
        controls.hand = .rightHand
        Self.run(&drive, 3, controls) { $0.hits == 4 }
        #expect(drive.otherCars[0].condition.armour[Condition.Side.left.rawValue].left == 80 && Self.lost(drive.otherCars[0]) == 20)

        drive.hit(car: 1, with: Blow(.blast, 100, at: SIMD3(0, 0, -2)))
        Self.run(&drive, 1, controls) { $0.otherCars[0].condition.end != nil }
        #expect(drive.otherCars[0].condition.end == .driverKilled)
        #expect(Self.lost(drive.otherCars[0]) == 120, "nothing else was damaged")
    }

    /// A shot is shared evenly among its kinds in whole points (0x4a76a0): the phosphorus mortar's 45 are 22 explosive and
    /// 22 fire, and the armour takes both.
    @Test func aShotOfTwoKindsLosesWhatTheHalvingRoundsOff() throws {
        var drive = Drive(try Self.car([try Self.fitted("gwhiteph")]), others: [try Self.car(z: 2060)], on: try DrivingTests.ground())
        drive.targetNearest()
        drive.step(Self.trigger())
        Self.run(&drive, 10) { $0.hits > 0 }
        let armour = drive.otherCars[0].condition.armour.map(\.left)
        #expect(drive.hits == 1 && armour.contains(56) && !armour.contains(55), "\(armour)")
    }

    /// The flames of the player on Wimp, Champion and Badass, and of the others (0x4443a8).
    @Test func flamesCountTheDifficultyBeforeRounding() {
        #expect(Flames.damage(30, factor: 2) == 3 && Flames.damage(45, factor: 2) == 4 && Flames.damage(60, factor: 0.75) == 2)
        #expect(Flames.damage(15, factor: 1) == 1 && Flames.damage(15, factor: 0.75) == 1 && Flames.damage(60, factor: 1) == 3)
    }

    /// Nothing but the handgun reaches the driver.
    @Test func hitsOnTheRoofDoNotKillTheDriver() throws {
        var drive = Drive(try Self.car(), others: [try Self.car(x: 2010)], on: try DrivingTests.ground())
        for _ in 0..<500 { drive.hit(car: 1, with: Blow(.blast, 50, at: SIMD3(0, 1, 0))) }
        #expect(drive.otherCars[0].condition.end == nil)
    }

    /// The time that each weapon needs for a car with 100 points on every side, from 40 m behind it.
    @Test func carsAreShotToPieces() throws {
        let ground = try DrivingTests.ground()
        var report: [String] = []
        for (file, longest) in [("gmlight", Float(20)), ("gmheavy", 12), ("gcmedium", 12), ("gdumb", 12), ("gsheat", 12)] {
            var drive = Drive(try Self.car([try Self.fitted(file)]), others: [try Self.car(z: 2040)], on: ground)
            drive.targetNearest()
            Self.run(&drive, longest, Self.trigger()) { $0.otherCars[0].condition.end != nil }
            #expect(drive.otherCars[0].condition.end != nil, "\(file): \(Self.lost(drive.otherCars[0])) points in \(longest) s")
            report.append("\(file) \((drive.time * 10).rounded() / 10) s and \(drive.hits) hits of \(drive.shotsFired) shots")
        }
        print("measured: a car is destroyed by " + report.joined(separator: ", "))
    }

    /// Signs only fly off when something explodes or pushes them (0x46f9a0); bullets leave them standing.
    @Test func shotsBreakTheScenery() throws {
        let ground = try DrivingTests.ground()
        for kind in [2, 3, 4] {
            var drive = Drive(try Self.car([try Self.fitted("gmmedium")], z: 2040), obstacles: Obstacles([CollisionTests.block(kind: kind, health: 60)]), on: ground)
            Self.run(&drive, 2, Self.trigger()) { $0.hits == 2 }
            #expect(drive.changes.broken.isEmpty && drive.changes.gone.isEmpty)
            Self.run(&drive, 2, Self.trigger()) { !$0.changes.broken.isEmpty || !$0.changes.gone.isEmpty }
            if kind == 4 {
                #expect(drive.changes.gone.isEmpty && drive.hits > 3)
                drive.blast(at: SIMD3(2000, 100, 2101), radius: 1, damage: 1)
                #expect(drive.changes.gone == [7])
            } else {
                #expect(drive.changes.broken == [7], "kind \(kind)")
                #expect(drive.hits == 3)
            }
        }
    }

    @Test func shotsEndAtTheGround() throws {
        let hill = try DrivingTests.ground { (28..<60).contains($0) ? 130 : 100 }
        var drive = Drive(try Self.car([try Self.fitted("gcheavy")]), on: hill)
        Self.run(&drive, 1.5, Self.trigger())
        #expect(drive.hits >= 1)
        #expect(drive.flying.allSatisfy { $0.position.z < 2070 })
    }

    /// Rockets, mortars, cannons and the rest against a car 60 m away. All of them have to do some damage.
    @Test func everyWeaponThatShootsHurtsItsTarget() throws {
        let files = try TestData.files(), ground = try DrivingTests.ground()
        var report: [String] = []
        for name in files.names where name.hasSuffix(".gdf") {
            let file = String(name.dropLast(4)), weapon = try Self.weapon(file)
            guard weapon.kind != .dropper else { continue }
            let distance: Float = weapon.kind == .flamethrower ? 15 : 60
            var drive = Drive(try Self.car([try Self.fitted(file)]), others: [try Self.car(z: 2000 + distance)], on: ground)
            drive.targetNearest()
            Self.run(&drive, 12, Self.trigger()) { Self.lost($0.otherCars[0]) > 0 }
            let lost = Self.lost(drive.otherCars[0])
            report.append("\(weapon.name) \(lost) after \((drive.time * 10).rounded() / 10) s")
            #expect(lost > 0 || drive.otherCars[0].condition.end != nil, "\(name)")
        }
        print("measured: " + report.joined(separator: ", "))
    }

    @Test func mortarsReachTheirTarget() throws {
        let ground = try DrivingTests.ground()
        for file in ["ggrenade", "gwhiteph", "gezkill"] {
            var misses: [Float] = []
            for distance in stride(from: Float(40), through: 200, by: 40) {
                var drive = Drive(try Self.car([try Self.fitted(file)]), others: [try Self.car(z: 2000 + distance)], on: ground)
                drive.targetNearest()
                drive.step(Self.trigger())
                var last = SIMD3<Double>.zero
                Self.run(&drive, 8) { drive in
                    if let shot = drive.flying.first { last = shot.position }
                    return drive.flying.isEmpty
                }
                misses.append(abs(Float(last.z - 2000) - distance))
                #expect(Self.lost(drive.otherCars[0]) > 0, "\(file) at \(distance) m")
            }
            print("measured: \(file) lands within \(misses.map { ($0 * 10).rounded() / 10 }) m of targets 40 to 200 m away")
            #expect(misses.max()! < 6, "\(file): \(misses)")
        }
    }

    @Test func missilesFollowTheirTarget() throws {
        let ground = try DrivingTests.ground()
        // Straight ahead they would pass the car by 14 and 40 m.
        for (file, x) in [("gsheat", Float(14)), ("gsradar", 40), ("gscherub", 40)] {
            var drive = Drive(try Self.car([try Self.fitted(file)]), others: [try Self.car(x: 2000 + x, z: 2100)], on: ground)
            drive.targetNearest()
            drive.step(Self.trigger())
            Self.run(&drive, 8) { $0.hits > 0 }
            #expect(Self.lost(drive.otherCars[0]) > 0, "\(file)")
        }
        // Without a target the radar missile flies straight on.
        var drive = Drive(try Self.car([try Self.fitted("gsradar")]), others: [try Self.car(x: 2040, z: 2100)], on: ground)
        drive.step(Self.trigger())
        Self.run(&drive, 8)
        #expect(Self.lost(drive.otherCars[0]) == 0)
    }

    /// With the pictures of a real mission, because the small bombs do their damage by their explosions.
    @Test func aClusterBombScatters() throws {
        let scene = try MissionScene("T01", files: try TestData.files())
        var drive = Drive(try Self.car([try Self.fitted("gcluster")]), others: [try Self.car(z: 2080)], fireworks: scene.fireworks, on: try DrivingTests.ground())
        drive.targetNearest()
        drive.step(Self.trigger())
        Self.run(&drive, 10) { $0.hits > 0 }
        #expect(drive.shotsFired == 1 && drive.hits == 1)
        #expect((9...12).contains(drive.falling))
        Self.run(&drive, 2)
        #expect(drive.falling == 0)
    }

    // MARK: Droppers

    @Test func minesWaitForCars() throws {
        // The mine lies between two cars; the player drives back onto it.
        var drive = Drive(try Self.car([try Self.fitted("glandmin")]), on: try DrivingTests.ground())
        drive.step(Self.trigger())
        Self.run(&drive, 5)
        #expect(drive.lying.count == 1 && Self.lost(drive.car) == 0)
        let mine = try #require(drive.lying.first)
        #expect(abs(mine.position.y - 100) < 0.01, "it rests on the ground")
        drive.reverse()
        Self.run(&drive, 5, Controls(throttle: 0.5, steering: 0)) { $0.lying.isEmpty }
        #expect(drive.lying.isEmpty && Self.lost(drive.car) == 240)
    }

    /// On oil the car may turn about itself, but its way bends no more: past twice the limit of grip it slides.
    @Test func oilTakesTheGrip() throws {
        let ground = try DrivingTests.ground()
        func turn(oil: Bool) throws -> (heading: Float, way: Float) {
            var drive = Drive(try Self.car([try Self.fitted("goilslck")]), on: ground)
            // Backwards over the own oil and around a curve.
            Self.run(&drive, 3, oil ? Self.trigger() : Controls())
            #expect(drive.lying.count == (oil ? 3 : 0))
            drive.reverse()
            Self.run(&drive, 1.5, Controls(throttle: 1, steering: 0))
            let before = (drive.car.pose.forward, simd_normalize(drive.car.velocity))
            Self.run(&drive, 0.5, Controls(throttle: 0, steering: 1))
            return (acos(min(simd_dot(drive.car.pose.forward, before.0), 1)), acos(min(simd_dot(simd_normalize(drive.car.velocity), before.1), 1)))
        }
        let dry = try turn(oil: false), oily = try turn(oil: true)
        print("measured: in half a second the car turns by \(dry.heading) and its way by \(dry.way) on the dry road, by \(oily.heading) and \(oily.way) on oil")
        #expect(oily.way < dry.way / 10)
    }

    @Test func fireOnTheRoadBurnsThroughTheArmour() throws {
        var drive = Drive(try Self.car([try Self.fitted("gfirdrop")]), on: try DrivingTests.ground())
        Self.run(&drive, 1, Self.trigger())
        Self.run(&drive, 3)
        #expect(drive.lying.count == 1)
        drive.reverse()
        Self.run(&drive, 3, Controls(throttle: 0.5, steering: 0))
        #expect(Self.lost(drive.car) > 0 && drive.car.condition.armour.allSatisfy { $0.share == 1 })
        Self.run(&drive, 20)
        #expect(drive.lying.isEmpty, "it burns for 20 seconds")
    }

    // MARK: Flames

    @Test func flamesReachNineteenMetres() throws {
        let ground = try DrivingTests.ground()
        for (file, reach) in [("gflight", Float(19)), ("gfmedium", 19), ("gfheavy", 19), ("gfpyro", 19)] {
            func burns(at distance: Float) throws -> Bool {
                let weapon = FittedWeapon(try Self.weapon(file), row: 0, aim: .front, mount: Self.place(0, 1, 0))
                // The back of the other car is 2.4 m nearer than its middle.
                var drive = Drive(try Self.car([weapon]), others: [try Self.car(z: 2002.4 + distance)], on: ground)
                Self.run(&drive, 3, Self.trigger())
                return Self.lost(drive.otherCars[0]) > 0
            }
            #expect(try burns(at: reach - 2), "\(file)")
            #expect(try !burns(at: reach + 2), "\(file)")
        }
    }

    // MARK: Choosing

    @Test func theNextWeaponIsChosenAndOthersAreLinked() throws {
        let weapons = [try Self.fitted("gmlight"), try Self.fitted("gmmedium", row: 1), try Self.fitted("gdumb", row: 2), try Self.fitted("gmlight", row: 3, aim: .back)]
        var drive = Drive(try Self.car(weapons), on: try DrivingTests.ground())
        func selected() -> [Int] { drive.car.armament.weapons.indices.filter { drive.car.armament.weapons[$0].isSelected } }
        #expect(selected() == [0])
        drive.linkWeapons()
        #expect(selected() == [0, 1], "both machine guns that point forward")
        drive.linkWeapons()
        #expect(selected() == [0])
        for i in [1, 2, 3, 0] {
            drive.nextWeapon()
            #expect(selected() == [i])
        }
    }

    @Test func aBrokenWeaponIsPassedOver() throws {
        var drive = Drive(try Self.car([try Self.fitted("gmlight"), try Self.fitted("gcmedium", row: 1)]), on: try DrivingTests.ground())
        // Collisions break everything but never destroy the car. Both weapons sit in front.
        for _ in 0..<5000 where drive.car.armament.weapons.allSatisfy(\.works) { drive.hit(car: 0, with: Blow(.collision, 20, at: SIMD3(0, 0.5, 2))) }
        let weapons = drive.car.armament.weapons
        try #require(weapons.count(where: \.works) == 1)
        #expect(weapons.allSatisfy { $0.isSelected == $0.works })
        drive.nextWeapon()
        #expect(drive.car.armament.weapons.allSatisfy { $0.isSelected == $0.works })
        Self.run(&drive, 1, Self.trigger())
        #expect(drive.car.armament.weapons.allSatisfy { ($0.ammunition < $0.definition.ammunition) == $0.works })
    }

    @Test func turretsTurnToTheTarget() throws {
        var drive = Drive(try Self.car([try Self.fitted("tmmedium")]), others: [try Self.car(x: 1950, z: 2000)], on: try DrivingTests.ground())
        Self.run(&drive, 0.5, Self.trigger())
        #expect(drive.shotsFired > 0, "without a target it shoots straight ahead")
        let before = drive.shotsFired
        drive.targetNearest()
        Self.run(&drive, 0.5, Self.trigger())
        #expect(drive.shotsFired <= before + 1, "it waits until it points at the target")
        // The first shots reach the front corner of the car while the turret still turns.
        Self.run(&drive, 3, Self.trigger()) { $0.hits >= 6 }
        #expect(drive.shotsFired > before && Self.lost(drive.otherCars[0]) > 0)
        #expect(drive.otherCars[0].condition.armour[Condition.Side.right.rawValue].share < 1, "the car stands to the left, so its right side is hit")
        // A quarter turn at 1.7 radians per second.
        let muzzle = try #require(drive.muzzles.first)
        #expect(muzzle.forward.x < -0.99)
        drive.dropTarget()
        Self.run(&drive, 2)
        #expect(drive.muzzles.first!.forward.z > 0.99)
    }

    @Test func targetsAreChosenByDistance() throws {
        let others = [try Self.car(z: 2300), try Self.car(x: 1980, z: 1950), try Self.car(z: 2100), try Self.car(z: 2900)]
        var drive = Drive(try Self.car(), others: others, on: try DrivingTests.ground())
        #expect(drive.target == nil && drive.marks(seenFrom: .zero).isEmpty)
        drive.targetNearest()
        #expect(drive.target == 1)
        drive.targetNext()
        #expect(drive.target == 2)
        drive.targetNext()
        #expect(drive.target == 0)
        drive.targetNext()
        #expect(drive.target == 1, "the fourth is out of the radar's range")
        drive.targetAhead()
        #expect(drive.target == 2)
        drive.switchRadarRange()
        drive.step(Controls())
        #expect(drive.radarRange == 100 && drive.target == nil, "now it is too far away")
        drive.switchRadarRange()
        drive.targetAhead()
        drive.blowUp(car: 3)
        drive.step(Controls())
        #expect(drive.target == nil)
    }

    // MARK: Specials

    @Test func specialsDoWhatTheManualSays() throws {
        let ground = try DrivingTests.ground()
        func drive(_ specials: [Special]) throws -> Drive { Drive(try Self.car(specials: specials), on: ground) }
        let plain = try drive([])
        #expect(try drive([.structo]).car.condition.chassis[0].new == 2 * plain.car.condition.chassis[0].new)
        #expect(try drive([.structo]).car.condition.chassis[1].new == plain.car.condition.chassis[1].new)
        #expect(try drive([.curb]).car.condition.armour[2].new == 220)
        #expect(try abs(drive([.blower]).car.engine.power / plain.car.engine.power - 1.25) < 0.001)

        var nitrous = try drive([.nitrous])
        nitrous.useSpecial(0)
        #expect(nitrous.car.extras.slots[0].uses == 2 && nitrous.car.extras.slots[0].isOn && nitrous.car.engine.power > 4 * plain.car.engine.power)
        nitrous.useSpecial(0)
        #expect(nitrous.car.extras.slots[0].uses == 2, "not while it runs")
        Self.run(&nitrous, 15.1)
        #expect(!nitrous.car.extras.slots[0].isOn && nitrous.car.engine.power == plain.car.engine.power)

        func distance(_ special: Bool) throws -> Float {
            var car = try drive([.exhaust])
            if special { car.useSpecial(0) }
            Self.run(&car, 20, Controls(throttle: 1, steering: 0)) { $0.car.speed > 30 }
            let start = car.car.pose.position
            Self.run(&car, 20, Controls(throttle: -1, steering: 0)) { $0.car.speed < 1 }
            return Float(simd_distance(start, car.car.pose.position))
        }
        let (long, short) = (try distance(false), try distance(true))
        print("measured: from 30 m/s the car stops after \(long) m, with the exhaust brake after \(short) m")
        #expect(abs(short / long - 0.5) < 0.1)
    }
}
