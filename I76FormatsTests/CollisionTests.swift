import I76Formats
import I76World
import Testing
import simd

/// Crashes on made-up ground. The expected speeds follow from the original's formulas.
struct CollisionTests {
    static func sceneCar(at z: Float, x: Float = 2000) throws -> SceneCar {
        var start = matrix_identity_float4x4
        start.columns.3 = SIMD4(x, 100, z, 1)
        return SceneCar(name: "test", spec: try DrivingTests.spec(), start: start)
    }

    /// A block 2 m thick whose front is at z = 2100.
    static func block(kind: Int, health: Int = .max, width: Float = 20, height: Float = 6) -> Obstacles.Object {
        var place = matrix_identity_float4x4
        place.columns.3 = SIMD4(2000, 100, 2101, 1)
        return Obstacles.Object(kind: kind, instance: 7, place: place, intact: [Solid(low: SIMD3(-width / 2, 0, -1), high: SIMD3(width / 2, height, 1))], health: health)
    }

    /// Drives until something happens. Returns the speed before and after.
    static func crash(_ drive: inout Drive, throttle: Float = 1, from speed: Float) throws -> (before: Float, after: SIMD3<Float>) {
        for _ in 0..<3600 {
            // Coasting loses a little speed on the last metres.
            drive.step(Controls(throttle: drive.car.speed < speed ? throttle : 0, steering: 0))
            if drive.impacts > 0 {
                let before = drive.car.speed
                drive.step(Controls())
                return (before, drive.car.velocity)
            }
        }
        throw FormatError.corrupt("no crash")
    }

    @Test func aWallThrowsTheCarBack() throws {
        let ground = try DrivingTests.ground()
        for speed: Float in [8, 30] {
            var drive = Drive(try Self.sceneCar(at: 1940), obstacles: Obstacles([Self.block(kind: 2)]), on: ground)
            let (before, after) = try Self.crash(&drive, from: speed)
            print("measured: \(before) m/s against a wall, then \(after)")
            // A quarter of the speed is left, at least 4 m/s.
            #expect(abs(after.z + max(before / 4, 4)) < 0.3 && abs(after.x) < 0.1)
            // Half a minute against the wall at full throttle, with steering.
            var deepest = 0.0
            for i in 0..<1800 {
                drive.step(Controls(throttle: 1, steering: i % 300 < 150 ? 0.5 : -0.5))
                let pose = drive.car.pose
                guard abs(pose.position.x - 2000) < 8, pose.position.z < 2101 else { continue }
                for corner: SIMD3<Float> in [SIMD3(-1, 0.8, 2.4), SIMD3(1, 0.8, 2.4), SIMD3(-1, 0.8, -2.4), SIMD3(1, 0.8, -2.4)] {
                    deepest = max(deepest, pose.point(corner).z - 2100)
                }
            }
            print("measured: \(deepest) m into the wall at most")
            #expect(deepest < 0.4 && drive.changes.broken.isEmpty)
        }
    }

    @Test func aGlancingHitCostsLittleSpeed() throws {
        let ground = try DrivingTests.ground()
        var wall = Self.block(kind: 2, width: 400)
        // Ten degrees between the car's way and the wall.
        let origin = wall.place.origin
        wall.place = Transform(aboutY: 80 * .pi / 180)
        wall.place.columns.3 = SIMD4(origin, 1)
        var drive = Drive(try Self.sceneCar(at: 1990), obstacles: Obstacles([wall]), on: ground)
        let (before, after) = try Self.crash(&drive, from: 30)
        print("measured: \(before) m/s along a wall, then \(simd_length(after))")
        #expect(simd_length(after) > 0.9 * before)
    }

    @Test func thingsBreakWhenHitHardEnough() throws {
        let ground = try DrivingTests.ground()
        // 1700 kg x v² x 0.0000667 against a health of 50: 21 m/s. Buildings take four times as much.
        for (kind, speed, breaks) in [(3, 18, false), (3, 24, true), (2, 24, false), (2, 45, true)] as [(Int, Float, Bool)] {
            var drive = Drive(try Self.sceneCar(at: 1650), obstacles: Obstacles([Self.block(kind: kind, health: 50)]), on: ground)
            let (before, _) = try Self.crash(&drive, from: speed)
            #expect(drive.changes.broken == (breaks ? [7] : []), "kind \(kind) at \(before) m/s")
            guard breaks else { continue }
            // Nothing is left of it, so the way is free.
            for _ in 0..<1800 where drive.car.pose.position.z < 2110 {
                let pose = drive.car.pose, way = SIMD3<Float>(SIMD3(2000, 100, 2150) - pose.position), aside = simd_dot(pose.right, simd_normalize(way))
                drive.step(Controls(throttle: drive.car.speed < 12 ? 1 : 0, steering: simd_dot(pose.forward, way) > 0 ? -2 * aside : aside > 0 ? -1 : 1))
            }
            #expect(drive.car.pose.position.z > 2110 && drive.impacts == 1, "\(drive.car.pose.position)")
        }
    }

    @Test func aSignFliesOffAndTheCarDrivesOn() throws {
        let ground = try DrivingTests.ground(), sign = Self.block(kind: 4, width: 0.5, height: 2), car = try Self.sceneCar(at: 2000)
        var drive = Drive(car, obstacles: Obstacles([sign]), loose: [7: Drive.Loose(model: 3, place: sign.place, middle: SIMD3(0, 1, 0))], on: ground)
        var free = Drive(car, on: ground), highest = 0.0
        for _ in 0..<600 {
            drive.step(Controls(throttle: 1, steering: 0))
            free.step(Controls(throttle: 1, steering: 0))
            for piece in drive.instances where piece.model == 3 { highest = max(highest, piece.position.y) }
        }
        #expect(drive.changes.gone == [7] && drive.impacts == 0)
        #expect(drive.car.pose.position == free.car.pose.position)
        print("measured: the sign flies up to \(highest - 100) m")
        #expect(highest > 100.5 && highest < 160)
        for _ in 0..<900 { drive.step(Controls()) }
        #expect(!drive.instances.contains { $0.model == 3 }, "it disappears after 15 s")
    }

    @Test func aParkedCarIsPushedAway() throws {
        let ground = try DrivingTests.ground()
        var drive = Drive(try Self.sceneCar(at: 1940), others: [try Self.sceneCar(at: 2050)], on: ground)
        #expect(drive.otherCars[0].speed == 0)
        let (before, after) = try Self.crash(&drive, from: 20), other = drive.otherCars[0].velocity
        print("measured: \(before) m/s against a parked car, then \(after.z) and \(other.z)")
        // Equal masses: a quarter and three quarters of the speed, less what the brakes of the parked one take in a step.
        #expect(abs(after.z - before / 4) < 0.5 && abs(other.z - before * 3 / 4) < 0.5)
        for _ in 0..<600 { drive.step(Controls(throttle: -1, steering: 0)) }
        #expect(drive.otherCars[0].speed == 0 && drive.otherCars[0].pose.position.z > 2055, "it slides and stops")
        #expect(drive.otherCars[0].pose.up.y > 0.99)
    }

    @Test func aHitOnTheCornerTurnsTheCar() throws {
        let ground = try DrivingTests.ground()
        var drive = Drive(try Self.sceneCar(at: 1940), others: [try Self.sceneCar(at: 2050, x: 2001.5)], on: ground)
        _ = try Self.crash(&drive, from: 20)
        for _ in 0..<30 { drive.step(Controls()) }
        print("measured: after half a second the noses point to \(drive.car.pose.forward) and \(drive.otherCars[0].pose.forward)")
        // Hit at the front right the car turns right, and so does the other one, which was hit at its rear left.
        #expect(drive.car.pose.forward.x > 0.02 && drive.otherCars[0].pose.forward.x > 0.02)
    }
}

/// Crashes in the real missions.
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct MissionCollisionTests {
    @Test func nothingHappensWhileAllCarsStand() throws {
        let files = try TestData.files()
        var cars = 0, objects = 0
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            var drive = try #require(Drive(scene, isTold: false))
            cars += scene.others.count
            objects += scene.obstacles.objects.count
            for _ in 0..<300 { drive.step(Controls()) }
            #expect(drive.impacts == 0 && drive.changes.broken.isEmpty && drive.changes.gone.isEmpty, "\(name)")
            for (car, other) in zip(drive.otherCars, scene.others) {
                #expect(car.speed == 0 && car.pose.up.y > 0.7, "\(name) \(other.name)")
            }
        }
        print("measured: \(cars) cars stand around, \(objects) objects can be hit")
        #expect(cars > 200 && objects > 1500)
    }

    /// Aims the car at every small object of every mission from four sides. The original lets a car through if a pole
    /// meets it between its corners; this version must not.
    @Test func smallThingsCannotBeDrivenThrough() throws {
        let files = try TestData.files()
        var runs = 0, missed: [String] = [], broken = 0, gone = 0
        for name in files.missions {
            let scene = try MissionScene(name, files: files), player = try #require(scene.player)
            for object in scene.obstacles.objects where [2, 3, 4].contains(object.kind) {
                let model = scene.models[scene.instances[object.instance].model]
                guard let (low, high) = model.bounds, max(high.x - low.x, high.z - low.z) < 6 else { continue }
                let middle = SIMD3<Double>(object.place.point((low + high) / 2)), half = Double(high.y - low.y) / 2, angle = [0.3, 1.9, 3.4, 5.0][runs % 4]
                let way = SIMD3(sin(angle), 0, cos(angle)), from = middle - way * 20
                var start = Transform(aboutY: Float(angle))
                start.columns.3 = SIMD4(Float(from.x), Float(scene.ground.contact(from).height), Float(from.z), 1)
                var drive = Drive(player, start: start, obstacles: Obstacles([object]), loose: scene.loose, on: scene.ground), through = false
                for _ in 0..<300 where drive.impacts == 0 && drive.changes.gone.isEmpty {
                    drive.step(Controls(throttle: 1, steering: 0))
                    // Some things hang in the air or lie under the ground, and some cars jump over them.
                    let offset = middle - drive.car.pose.point(SIMD3(0, 0.75, 0))
                    if simd_length(SIMD2(offset.x, offset.z)) < 0.4, abs(offset.y) < half { through = true }
                }
                runs += 1
                if !drive.changes.broken.isEmpty { broken += 1 }
                if !drive.changes.gone.isEmpty { gone += 1 }
                if through { missed.append("\(name) \(object.kind) \(middle)") }
            }
        }
        print("measured: \(runs) small things, \(broken) broken, \(gone) signs flew off, \(missed.count) missed: \(missed)")
        #expect(runs > 1000 && missed.isEmpty)
    }
}
