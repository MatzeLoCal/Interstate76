import I76Formats
import I76World
import Testing
import simd

/// Drives on made-up ground, where the right answer can be worked out from the original's formulas.
struct DrivingTests {
    /// One zone of ground whose height depends on z only. All of it is kind 0.
    static func ground(grip: Float = 1.9, _ height: (Int) -> Float = { _ in 100 }) throws -> Ground {
        var bytes: [UInt8] = []
        for z in 0..<TerrainBlocks.side {
            let h = UInt16((height(z) * 10).rounded())
            for _ in 0..<TerrainBlocks.side { bytes += [UInt8(h & 0xFF), UInt8(h >> 8)] }
        }
        let blocks = try TerrainBlocks(bytes)
        let zones = [Int?](repeating: 0, count: Mission.mapSize * Mission.mapSize)
        return Ground(terrain: try Terrain(zones: zones, blocks: blocks),
                      surfaces: Array(repeating: Mission.Surface(grip: grip, rollingResistance: 0.03, bumpiness: 0), count: 8))
    }

    /// - Parameter weight: multiplies mass and power, so the car drives as before and hits harder.
    static func spec(weight: Float = 1) throws -> CarSpec {
        func wheel(_ x: Float, _ z: Float) -> CarSpec.Wheel { CarSpec.Wheel(place: SIMD3(x, 0.34, z), grip: 1) }
        return try CarSpec(mass: 1700 * weight, drag: 0.0003, power: 194_000 * weight, stiffness: 1.5,
                           wheels: [wheel(0.8, 1.4), wheel(-0.8, 1.4), nil, nil, wheel(0.8, -1.4), wheel(-0.8, -1.4)],
                           low: SIMD3(-1, 0.2, -2.4), high: SIMD3(1, 1.4, 2.4))
    }

    static func car(on ground: Ground, x: Float = 2000, z: Float = 2000, heading: SIMD3<Float> = SIMD3(0, 0, 1)) throws -> Car {
        let place = Placement(right: SIMD3(heading.z, 0, -heading.x), up: SIMD3(0, 1, 0), forward: heading, origin: SIMD3(x, 100, z))
        return Car(try spec(), at: Transform(place), on: ground)
    }

    private static func run(_ car: inout Car, _ seconds: Float, _ controls: Controls, on ground: Ground, step: Float = 1 / 60, _ each: (Car) -> Void = { _ in }) {
        for _ in 0..<Int((seconds / step).rounded()) {
            car.step(step, controls, on: ground)
            each(car)
        }
    }

    @Test func aCarLeftAloneStandsStill() throws {
        let ground = try Self.ground()
        var car = try Self.car(on: ground)
        Self.run(&car, 10, Controls(), on: ground)
        #expect(simd_distance(car.pose.position, SIMD3(2000, 100, 2000)) < 0.001)
        #expect(car.pose.up.y > 0.9999 && car.speed == 0 && !car.skidding && !car.airborne)
    }

    @Test func itGoesThroughTheGearsToItsTopSpeed() throws {
        let ground = try Self.ground()
        var car = try Self.car(on: ground), to100: Float?, time: Float = 0, gears: [Int] = []
        Self.run(&car, 120, Controls(throttle: 1, steering: 0), on: ground) { car in
            time += 1 / 60
            if to100 == nil, car.speed * 3.6 > 100 { to100 = time }
            if gears.last != car.engine.gear { gears.append(car.engine.gear) }
        }
        print("measured: 0 to 100 km/h in \(to100 ?? -1) s, \(car.speed * 3.6) km/h after two minutes, gears \(gears), \(car.engine.rpm) rpm")
        #expect(gears == [1, 2, 3, 4] || gears == [2, 3, 4])
        #expect(abs(car.pose.position.x - 2000) < 0.01, "it goes straight")
        // Where the power left over by the curve equals air and rolling resistance.
        let v = car.speed, rpm = 0.67 * v * 0.5973836 * 60 * 3.538 + 850, off = (rpm - 3500) / 3500
        let left = 194_000 * (1 - off * off) / 1700 / v - 0.1 * 0.0003 * v * v - 4 * 0.03 * 9.8 / 4
        #expect(abs(left) < 0.02)
    }

    /// The original's result changes with the frame rate. This one must not.
    @Test func theStepLengthHardlyMatters() throws {
        let ground = try Self.ground { z in 100 + 2 * (1 + sin(Float(z) * 0.3)) }
        var results: [(Float, Double)] = []
        for step: Float in [1 / 30, 1 / 60, 1 / 120] {
            var car = try Self.car(on: ground)
            Self.run(&car, 8, Controls(throttle: 1, steering: 0), on: ground, step: step)
            results.append((car.speed, car.pose.position.z))
        }
        print("measured: speed and place after 8 s at 30, 60 and 120 steps: \(results)")
        #expect(abs(results[0].0 - results[2].0) < 0.02 * results[2].0)
        #expect(abs(results[1].1 - results[2].1) < 0.02 * (results[2].1 - 2000))
    }

    @Test func itBrakesToAHalt() throws {
        let ground = try Self.ground()
        var car = try Self.car(on: ground)
        Self.run(&car, 6, Controls(throttle: 1, steering: 0), on: ground)
        let speed = car.speed, start = car.pose.position.z
        Self.run(&car, 6, Controls(throttle: -1, steering: 0), on: ground)
        let distance = Float(car.pose.position.z - start), expected = speed * speed / (2 * (2300 / 1700 * 8 + 0.3))
        print("measured: from \(speed * 3.6) km/h to a halt in \(distance) m")
        #expect(car.speed == 0)
        // The dipping nose brakes a little too, as in the original.
        #expect(distance < expected && distance > 0.9 * expected)
    }

    @Test func steeringLeftTurnsLeft() throws {
        let ground = try Self.ground()
        for steering: Float in [1, -1] {
            var car = try Self.car(on: ground)
            Self.run(&car, 1, Controls(throttle: 1, steering: 0), on: ground)
            let before = car.pose.forward
            Self.run(&car, 0.5, Controls(throttle: 0, steering: steering), on: ground)
            let turn = simd_cross(before, car.pose.forward).y  // positive turns right
            #expect(turn * steering < -0.1)
            #expect(car.pose.up.y > 0.95)
        }
    }

    @Test func itDrivesBackwards() throws {
        let ground = try Self.ground()
        var car = try Self.car(on: ground)
        car.reverse()
        Self.run(&car, 3, Controls(throttle: 1, steering: 0), on: ground)
        #expect(car.forwardSpeed < -5 && car.pose.position.z < 1990)
        Self.run(&car, 5, Controls(throttle: -1, steering: 0), on: ground)
        #expect(car.speed == 0)
    }

    @Test func theHandbrakeMakesItSkid() throws {
        let ground = try Self.ground()
        var car = try Self.car(on: ground), skidded = false, sideways: Float = 0
        Self.run(&car, 5, Controls(throttle: 1, steering: 0), on: ground)
        Self.run(&car, 1.5, Controls(throttle: 0, steering: 1, handbrake: true), on: ground) { car in
            skidded = skidded || car.skidding
            sideways = max(sideways, abs(simd_dot(car.pose.right, car.velocity)))
        }
        print("measured: up to \(sideways) m/s sideways with the handbrake")
        #expect(skidded && sideways > 3)
        Self.run(&car, 6, Controls(throttle: -1, steering: 0), on: ground)
        #expect(car.speed == 0 && !car.skidding)
    }

    @Test func itJumpsOffAnEdgeAndLands() throws {
        // A plain 8 m above another one, with a cliff 5 m wide.
        let ground = try Self.ground { z in z <= 60 ? 108 : 100 }
        var car = try Self.car(on: ground, x: 2000, z: 640 * 3 + 100), air: Float = 0, lowest = 1000.0
        Self.run(&car, 14, Controls(throttle: 1, steering: 0), on: ground) { car in
            if car.airborne { air += 1 / 60 }
            lowest = min(lowest, car.pose.position.y)
        }
        print("measured: \(air) s in the air after a drop of 8 m")
        #expect(abs(air - 1.28) < 0.25, "a fall of 8 m takes 1.28 s")
        #expect(!car.airborne && lowest > 99.5 && car.pose.up.y > 0.99)
    }

    @Test func itLeansWithTheSlope() throws {
        let ground = try Self.ground { z in 100 + Float(z) * 1 }  // one in five
        var car = try Self.car(on: ground, z: 1920 + 300)
        Self.run(&car, 1.5, Controls(throttle: 0.3, steering: 0), on: ground)
        #expect(abs(car.pose.forward.y / car.pose.forward.z - 0.2) < 0.03)
        // Out of gear it rolls back down.
        car.shiftDown()
        Self.run(&car, 8, Controls(), on: ground)
        #expect(car.forwardSpeed < -3)
    }

    @Test func itStandsOnABridge() throws {
        let terrain = try Self.ground()
        // A deck 4 m above the ground, 10 m wide and 60 m long, and its underside.
        let deck: [SIMD3<Float>] = [SIMD3(1995, 104, 1970), SIMD3(1995, 104, 2030), SIMD3(2005, 104, 2030), SIMD3(2005, 104, 1970)]
        let ground = Ground(terrain: terrain.terrain, surfaces: terrain.surfaces, decks: [Ground.Deck(instance: 0, intact: [deck, deck.reversed()])])
        #expect(ground.floorCount == 1)
        #expect(ground.contact(SIMD3(2000, 104.5, 2000)).height == 104)
        #expect(ground.contact(SIMD3(2000, 100, 2000)).height == 100, "one can drive underneath")
        #expect(ground.contact(SIMD3(2006, 104, 2000)).height == 100)
        let place = Placement(right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0), forward: SIMD3(0, 0, 1), origin: SIMD3(2000, 104, 1980))
        var car = Car(try Self.spec(), at: Transform(place), on: ground)
        Self.run(&car, 2, Controls(throttle: 0.5, steering: 0), on: ground)
        #expect(abs(car.pose.position.y - 104) < 0.01 && car.pose.position.z > 1985)
        Self.run(&car, 8, Controls(throttle: 1, steering: 0), on: ground)
        #expect(abs(car.pose.position.y - 100) < 0.01, "and fall off its end")
    }

    /// Only with Arcade Phys.; otherwise it is wrecked (`OptionsTests.onItsRoofACarIsWreckedUnlessInArcadeMode`).
    @Test func anOverturnedCarIsPutOnItsWheelsInArcadeMode() throws {
        let place = Placement(right: SIMD3(-1, 0, 0), up: SIMD3(0, -1, 0), forward: SIMD3(0, 0, 1), origin: SIMD3(2000, 101.4, 2000))
        var drive = Drive(SceneCar(name: "test", spec: try Self.spec(), start: Transform(place)), on: try Self.ground())
        drive.apply(PlayOptions(switches: .arcade))
        for _ in 0..<Int(3 / Drive.step) { drive.step(Controls()) }
        #expect(drive.car.pose.up.y > 0.99 && abs(drive.car.pose.position.y - 100) < 0.05 && drive.car.condition.end == nil)
    }

    @Test func keysWorkLikePedals() {
        var driver = KeyboardDriver(), keys = KeyboardDriver.Keys()
        keys.up = true
        keys.left = true
        var controls = Controls()
        for _ in 0..<30 { controls = driver.update(keys, dt: 1 / 60) }
        #expect(controls.throttle == 1)
        #expect(abs(controls.steering - (0.5 / 3 as Float).squareRoot()) < 0.001)
        keys = KeyboardDriver.Keys()
        controls = driver.update(keys, dt: 1 / 60)
        #expect(controls.throttle == 0 && controls.steering == 0)
        keys.down = true
        for _ in 0..<30 { controls = driver.update(keys, dt: 1 / 60) }
        #expect(controls.throttle == -1)
    }
}

/// Drives in the real missions.
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct MissionDrivingTests {
    @Test func thePlayersCarHasTheValuesOfItsFiles() throws {
        let scene = try MissionScene("T01", files: try TestData.files())
        let car = try #require(scene.player).spec
        // Body 1320, engine 275, brakes 15, suspension 41, four wheels of 10 kg.
        #expect(car.mass == 1691 && car.power == 193_960 && abs(car.stiffness - 1.55) < 0.001)
        #expect(car.drag == 0.0003 && car.wheels.compactMap(\.self).reduce(0) { $0 + $1.grip } == 4)
        #expect((2...3.5).contains(car.wheelbase) && (1.2...2).contains(car.track))
        #expect(scene.ground.surfaces[2] == Mission.Surface(grip: 2.3, rollingResistance: 0.01, bumpiness: 0))
        print("measured: wheelbase \(car.wheelbase), track \(car.track), wheels at \(car.wheels.compactMap { $0?.place })")
    }

    private func drive(_ mission: String, from x: Float, _ y: Float, _ z: Float, heading: Float) throws -> Drive {
        let scene = try MissionScene(mission, files: try TestData.files())
        var start = Transform(aboutY: heading * .pi / 180)
        start.columns.3 = SIMD4(x, y, z, 1)
        return try #require(Drive(scene, start: start, isTold: false))
    }

    @Test func theBridgeInT03LeadsOverTheGorge() throws {
        var drive = try drive("T03", from: 1200, 40.9, 48560, heading: -90), deepest: Float = 1000
        while drive.car.pose.position.x > 1080, drive.car.speed < 60 {
            drive.step(Controls(throttle: 1, steering: 0))
            let p = drive.car.pose.position
            try #require(!drive.car.airborne && p.y > 40.5 && p.x < 1201, "at \(p)")
            deepest = min(deepest, drive.ground.terrain.height(x: p.x, z: p.z) ?? 1000)
        }
        #expect(deepest < 26, "the gorge is 16 m deep")
    }

    @Test func theRampInT02MakesTheCarFly() throws {
        var drive = try drive("T02", from: 7985, 33, 44100, heading: 33), highest = 0.0
        for _ in 0..<600 {
            drive.step(Controls(throttle: 1, steering: 0))
            if drive.car.airborne { highest = max(highest, drive.car.pose.position.y - drive.ground.contact(drive.car.pose.position).height) }
        }
        print("measured: \(highest) m above the ground after the ramp in T02")
        #expect(highest > 1)
    }

    /// A minute of driving in every mission, with a driver who does not look where the car goes.
    @Test func theCarStaysInOnePieceEverywhere() throws {
        let files = try TestData.files()
        var floors: [String] = []
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            if scene.ground.floorCount > 0 { floors.append("\(name) \(scene.ground.floorCount)") }
            guard let player = scene.player else { Issue.record("\(name) has no car to drive"); continue }
            var drive = try #require(Drive(scene, isTold: false))
            var top: Float = 0, air = 0, skid = 0, tilt: Float = 1, deepest = 0.0, jump = 0.0
            for i in 0..<3600 {
                let t = Float(i) / 60
                let before = drive.car.pose.position, speed = drive.car.speed
                drive.step(Controls(throttle: sin(t * 0.7) > -0.8 ? 1 : -1, steering: 0.5 * sin(t * 0.9), handbrake: i % 900 > 870))
                let car = drive.car
                guard car.pose.position.x.isFinite, car.pose.position.y.isFinite, car.speed.isFinite, car.pose.up.y.isFinite else {
                    Issue.record("\(name): no number after \(t) s")
                    break
                }
                top = max(top, car.speed)
                if car.airborne { air += 1 }
                if car.skidding { skid += 1 }
                tilt = min(tilt, car.pose.up.y)
                deepest = max(deepest, drive.ground.contact(car.pose.position).height - car.pose.position.y)
                jump = max(jump, simd_distance(before, car.pose.position) - Double(max(speed, car.speed)) / 60)
            }
            print("measured: \(name) \(player.name): top \(Int(top * 3.6)) km/h, \(air / 60) s in the air, \(skid / 60) s skidding, "
                + "lowest up.y \(tilt), \(deepest) m under the ground, jumps \(jump) m, "
                + "\(drive.impacts) impacts, \(drive.changes.broken.count) things broken, \(drive.changes.gone.count) signs flew off")
            #expect(top > 8, "\(name) does not get going")
            #expect(jump < 1 && deepest < 5, "\(name)")
            #expect(top < 120, "\(name)")
        }
        print("measured: faces to drive on: \(floors)")
    }
}
