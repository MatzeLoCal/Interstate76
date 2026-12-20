import I76Formats
import I76World
import Testing
import simd

/// Damage on made-up ground. The expected values follow from the original's formulas. The test car has 100 points of
/// armour and chassis on each side; the player's has 200.
struct DamageTests {
    private static let points: [Condition.Side: SIMD3<Float>] = [.front: SIMD3(0.1, 0.5, 2), .back: SIMD3(0.1, 0.5, -2), .left: SIMD3(-1, 0.5, 0.2), .right: SIMD3(1, 0.5, 0.2),
                                                                  .top: SIMD3(0, 1.4, 0)]

    /// The explosion of a car, with made-up models: 2 is the wreck.
    private static func fireworks() -> Fireworks {
        var fireworks = Fireworks()
        fireworks.pictures = ["fire"]
        fireworks.explosions = [Explosion(duration: 2, damage: 25, radius: 5, frames: [Int](repeating: 0, count: 20))]
        fireworks.car = 0
        return fireworks
    }

    private static func drive(others: [Float] = [], fireworks: Fireworks = fireworks(), obstacles: Obstacles = Obstacles()) throws -> Drive {
        Drive(try CollisionTests.sceneCar(at: 2000), others: try others.map { try CollisionTests.sceneCar(at: $0) }, obstacles: obstacles, fireworks: fireworks,
              on: try DrivingTests.ground())
    }

    @Test func eachSideTakesItsOwnDamage() throws {
        for side in Condition.Side.allCases where side != .top {
            var drive = try Self.drive()
            drive.hit(car: 0, with: Blow(.collision, 60, at: Self.points[side]!))
            drive.hit(car: 0, with: Blow(.blast, 120, at: Self.points[side]!))
            let condition = drive.car.condition
            for other in Condition.Side.allCases {
                #expect(condition.chassis[other.rawValue].share == (other == side ? 0.7 : 1))
                #expect(condition.armour[other.rawValue].share == (other == side ? 0.4 : 1))
                #expect(condition.look(of: other) == (other == side ? 2 : 0))
            }
            #expect(condition.engine.share == 1 && condition.suspension.share == 1 && condition.brakes.share == 1)
        }
    }

    @Test func whatTheShellCannotStopHitsTheParts() throws {
        var drive = try Self.drive()
        drive.hit(car: 0, with: Blow(.collision, 200, at: Self.points[.front]!))
        #expect(drive.car.condition.chassis[0].left == 0 && drive.car.condition.look(of: .front) == 3)
        func inside(_ c: Condition) -> Int { [c.engine, c.suspension, c.brakes].reduce(0) { $0 + $1.left } + c.tyres.compactMap(\.self).reduce(0) { $0 + $1.left } }
        let whole = inside(drive.car.condition)
        for _ in 0..<20 { drive.hit(car: 0, with: Blow(.collision, 50, at: Self.points[.front]!)) }
        let condition = drive.car.condition, lost = whole - inside(condition)
        print("measured: \(lost) of 1000 points reached the parts behind the front: engine \(condition.engine.left), suspension \(condition.suspension.left), brakes \(condition.brakes.left), tyres \(condition.tyres.map { $0?.left ?? -1 })")
        #expect(lost > 400 && lost <= 1000)
        // The rear tyres are out of reach from the front.
        #expect(condition.tyres[4]?.share == 1 && condition.tyres[5]?.share == 1)
    }

    /// As in the original a tyre bursts at a quarter of its points, not only when it has none left (0x465e4f, 0x466010).
    @Test func aTyreBurstsAtAQuarterOfItsPoints() throws {
        var drive = try Self.drive(others: [2100]), early = false
        for _ in 0..<200 where drive.otherCars[0].condition.end == nil {
            drive.hit(car: 1, with: Blow(.collision, 40, at: Self.points[.back]!))
            let condition = drive.otherCars[0].condition
            for (i, tyre) in condition.tyres.enumerated() {
                guard let tyre else { continue }
                #expect(condition.isFlat(i) == (tyre.share <= 0.25), "tyre \(i): \(tyre.left) of \(tyre.new)")
                if condition.isFlat(i), tyre.left > 0 { early = true }
            }
        }
        #expect(early, "some tyre burst with points left")
    }

    /// As in the original: nobody is destroyed by ramming alone.
    @Test func collisionsNeverDestroyACarButBlastsDo() throws {
        var drive = try Self.drive(others: [2100])
        for _ in 0..<500 {
            for side in Condition.Side.allCases { drive.hit(car: 1, with: Blow(.collision, 100, at: Self.points[side]!)) }
        }
        let other = drive.otherCars[0].condition
        #expect(other.end == nil && other.engine.left == 0 && other.suspension.left == 0 && other.brakes.left == 0)
        #expect(other.tyres.compactMap(\.self).allSatisfy { $0.left == 0 })
        var hits = 0
        while drive.otherCars[0].condition.end == nil, hits < 200 {
            drive.hit(car: 1, with: Blow(.blast, 25, at: Self.points[.back]!))
            hits += 1
        }
        print("measured: \(hits) hits of 25 points to the back destroy a car whose parts are all broken")
        #expect(drive.otherCars[0].condition.end != nil && hits < 30)
    }

    @Test func damageSlowsTheCar() throws {
        func speed(_ harm: (inout Drive) -> Void) throws -> Float {
            var drive = try Self.drive()
            harm(&drive)
            for _ in 0..<1200 { drive.step(Controls(throttle: 1, steering: 0)) }
            return drive.car.speed
        }
        let whole = try speed { _ in }
        let broken = try speed { drive in
            for _ in 0..<500 { for side: Condition.Side in [.left, .right, .back] { drive.hit(car: 0, with: Blow(.collision, 100, at: Self.points[side]!)) } }
        }
        print("measured: after 20 s \(whole) m/s when whole, \(broken) m/s with everything broken")
        #expect(broken < 0.8 * whole && broken > 5)
    }

    @Test func aWallDoesWhatTheFormulaSays() throws {
        for speed: Float in [10, 20, 30] {
            var drive = Drive(try CollisionTests.sceneCar(at: 1900), obstacles: Obstacles([CollisionTests.block(kind: 2)]), on: try DrivingTests.ground())
            let (before, _) = try CollisionTests.crash(&drive, from: speed)
            let taken = 200 - drive.car.condition.chassis[0].left, wanted = 1700 * before * before * 0.000100096
            print("measured: \(before) m/s against a wall takes \(taken) points off the front")
            #expect(abs(Float(taken) - wanted) < 1.5)
        }
    }

    @Test func polesDoNoHarm() throws {
        var drive = Drive(try CollisionTests.sceneCar(at: 1900), obstacles: Obstacles([CollisionTests.block(kind: 3)]), on: try DrivingTests.ground())
        _ = try CollisionTests.crash(&drive, from: 30)
        #expect(drive.car.condition.share(of: .front) == 1)
    }

    @Test func bothCarsAreDamagedWhenTheyMeet() throws {
        var drive = Drive(try CollisionTests.sceneCar(at: 1900), others: [try CollisionTests.sceneCar(at: 2000)], fireworks: Self.fireworks(), on: try DrivingTests.ground())
        let (before, _) = try CollisionTests.crash(&drive, from: 25), wanted = 1700 * before * before * 6.67304e-5
        let own = 200 - drive.car.condition.chassis[0].left, others = 100 - drive.otherCars[0].condition.chassis[3].left
        print("measured: \(before) m/s into the back of a parked car costs \(own) and \(others) points")
        #expect(abs(Float(own) - wanted) < 1.5 && abs(Float(others) - wanted) < 1.5)
    }

    /// Cliffs of different heights, 60 m ahead of the car.
    @Test func aFallOfMoreThan35MetresDestroysTheCar() throws {
        for (height, isLost) in [(20, false), (32, false), (45, true)] as [(Float, Bool)] {
            let ground = try DrivingTests.ground { z in (16..<36).contains(z) ? 100 + height : 100 }
            var drive = Drive(try CollisionTests.sceneCar(at: 2040), fireworks: Self.fireworks(), on: ground)
            for _ in 0..<1200 where drive.explosions == 0 { drive.step(Controls(throttle: drive.car.speed < 20 ? 1 : 0, steering: 0)) }
            #expect(drive.car.pose.position.z > 2100)
            print("measured: after a fall of \(height) m: \(drive.car.condition.end.map { "\($0)" } ?? "drives on"), worst side \(Condition.Side.allCases.map { drive.car.condition.share(of: $0) }.min()!)")
            #expect((drive.car.condition.end == .exploded) == isLost && drive.explosions == (isLost ? 1 : 0))
            guard !isLost else { continue }
            let worst = Condition.Side.allCases.map { drive.car.condition.share(of: $0) }.min()!
            // It lands with v² = 2 g h, nose first, and each side of its chassis has 200 points.
            let wanted = 1700 * 2 * 9.8 * height * 0.000100096 / 200
            #expect(abs(1 - worst - wanted) < 0.05)
        }
    }

    /// In single player games the player's armour and chassis count twice, the roof's as well (0x463665, 0x4636a8).
    @Test func thePlayersRoofIsTougherToo() throws {
        let drive = try Self.drive(others: [2010])
        #expect(drive.car.condition.armour[Condition.Side.top.rawValue].new == 200 && drive.car.condition.chassis[Condition.Side.top.rawValue].new == 200)
        #expect(drive.otherCars[0].condition.armour[Condition.Side.top.rawValue].new == 100)
    }

    /// The game keeps no kinds of an explosion (0x4b8d30): xgasx1, whose kinds are 0, does its 100 points within 85 m, as
    /// planes, propane tanks and garages blow up with it.
    @Test func explosionsWithoutKindsHurtToo() throws {
        let files = try TestData.files()
        var found: [String] = []
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            if scene.fireworks.explosions.contains(where: { $0.damage == 100 && $0.radius == 85 }) { found.append(name) }
        }
        print("measured: xgasx1 is in \(found.count) missions: \(found)")
        #expect(!found.isEmpty)
    }

    @Test func aCarExplodesHarmsItsNeighboursAndDisappears() throws {
        var drive = try Self.drive(others: [2006, 2100])
        drive.blowUp(car: 1)
        #expect(drive.otherCars[0].condition.end == .exploded && drive.explosions == 1)
        // The player's car stands 6 m away and takes 25 points on the side that faces the explosion.
        #expect(drive.car.condition.armour[0].left == 175 && drive.car.condition.chassis[0].left == 200)
        #expect(drive.otherCars[1].condition.share(of: .front) == 1 && drive.otherCars[1].condition.share(of: .back) == 1)
        #expect(drive.sprites.count == 1)
        var highest = 0.0
        for _ in 0..<(11 * 60) {
            drive.step(Controls())
            highest = max(highest, drive.otherCars[0].pose.position.y - 100)
        }
        print("measured: the wreck flies up \(highest) m")
        #expect(highest > 1.5 && highest < 15 && drive.sprites.isEmpty)
        // It has disappeared, so the way is free.
        for _ in 0..<600 where drive.car.pose.position.z < 2030 { drive.step(Controls(throttle: 1, steering: 0)) }
        #expect(drive.car.pose.position.z >= 2030 && drive.impacts == 0)
    }

    /// The explosion of one object breaks the next one.
    @Test func explosionsSpread() throws {
        func block(_ i: Int, at z: Float, health: Int) -> Obstacles.Object {
            var place = matrix_identity_float4x4
            place.columns.3 = SIMD4(2050, 100, z, 1)
            var object = Obstacles.Object(kind: 2, instance: i, place: place, intact: [Solid(low: SIMD3(-1, 0, -1), high: SIMD3(1, 2, 1))], health: health)
            object.explosions = [(0, .zero)]
            return object
        }
        // Each one is 6 m from the next. The fourth is too strong.
        let objects = [block(0, at: 2000, health: 20), block(1, at: 2006, health: 20), block(2, at: 2012, health: 20), block(3, at: 2018, health: 200), block(4, at: 2024, health: 20)]
        var drive = Drive(try CollisionTests.sceneCar(at: 1850, x: 2050), obstacles: Obstacles(objects), fireworks: Self.fireworks(), on: try DrivingTests.ground())
        _ = try CollisionTests.crash(&drive, from: 35)
        #expect(drive.changes.broken == [0, 1, 2] && drive.explosions == 3)
    }

    @Test func roughGroundWearsTheCarOut() throws {
        let flat = try DrivingTests.ground()
        let rough = Ground(terrain: flat.terrain, surfaces: Array(repeating: Mission.Surface(grip: 1.9, rollingResistance: 0.03, bumpiness: 0, wear: 12), count: 8))
        for (top, wears) in [(6, false), (20, true)] as [(Float, Bool)] {
            var drive = Drive(try CollisionTests.sceneCar(at: 2000), on: rough)
            for _ in 0..<1800 { drive.step(Controls(throttle: drive.car.speed < top ? 1 : 0, steering: 0)) }
            let lost = drive.car.condition.chassis[0..<4].reduce(0) { $0 + 200 - $1.left }
            print("measured: half a minute on rough ground at \(top) m/s costs \(lost) points")
            #expect(wears ? lost > 280 && lost < 360 : lost == 0)
        }
    }
}

/// Damage with the real cars in the real missions.
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct MissionDamageTests {
    @Test func everyEffectIsRead() throws {
        let files = try TestData.files(), archive = try TestData.archive()
        var builder = ModelBuilder(files: files), count = 0
        // Nothing uses these two. One has no picture, the other names a mesh that does not exist.
        for name in archive.names where name.hasSuffix(".xdf") && !["xcont1.xdf", "xcarx2.xdf"].contains(name) {
            let effect = try EffectDefinition(try files.read(name)), (low, high, pictures) = try builder.billboard(effect)
            #expect(low.x < high.x && low.y < high.y && !pictures.isEmpty, "\(name)")
            count += 1
        }
        print("measured: \(count) effects")
        #expect(count == 21)
    }

    @Test func everyCarCanBeDamagedAndBlownUp() throws {
        let files = try TestData.files()
        var cars = 0, explosions = 0, most = 0, missing: Set<String> = []
        for name in files.missions {
            let scene = try MissionScene(name, files: files), fireworks = scene.fireworks
            #expect(fireworks.car != nil && fireworks.small != nil && fireworks.splinters.count == 2 && fireworks.smoke.allSatisfy { $0.count == 12 }, "\(name)")
            missing.formUnion(fireworks.pictures.filter { !files.containsPicture($0) })
            for car in [scene.player].compactMap(\.self) + scene.others {
                #expect(car.look.sides.count == 5 && car.look.rest != nil || car.look.sides.allSatisfy { $0.count == 4 }, "\(car.name)")
                #expect(car.look.sides[0].allSatisfy { $0 != nil } && car.look.wreck != nil, "\(name) \(car.name)")
                // Every part of every car is whole at the start.
                #expect(car.spec.toughness.chassis.allSatisfy { $0 > 0 } && car.spec.wheels.compactMap(\.self).allSatisfy { $0.health > 0 })
            }
            var drive = try #require(Drive(scene, isTold: false))
            let count = scene.others.count
            for car in 0...count {
                for side: SIMD3<Float> in [SIMD3(0, 0, 1), SIMD3(0, 0, -1), SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0)] { drive.hit(car: car, with: Blow(.collision, 300, at: side)) }
            }
            for _ in 0..<60 { drive.step(Controls()) }
            most = max(most, drive.sprites.count)
            #expect(!drive.sprites.isEmpty, "\(name): damaged cars smoke")
            for car in 0...count { drive.blowUp(car: car) }
            #expect(drive.car.condition.end != nil && drive.otherCars.allSatisfy { $0.condition.end != nil })
            let before = drive.instances.count
            // Splinters live 15 s, and a wreck may break something when it comes down.
            for _ in 0..<(20 * 60) { drive.step(Controls(throttle: 1, steering: 1)) }
            #expect(drive.sprites.isEmpty && drive.instances.count < max(before, 8), "\(name)")
            #expect(drive.car.speed < 30, "\(name): a wreck does not drive")
            for model in drive.instances.map(\.model) { #expect(scene.models.indices.contains(model)) }
            cars += count + 1
            explosions += drive.explosions
        }
        print("measured: \(cars) cars blown up with \(explosions) explosions, at most \(most) pictures of smoke, missing pictures \(missing)")
        #expect(missing.isEmpty)
    }

    /// Each part of a building has its own health (SGEO +100), and the building breaks when a part breaks that stands on
    /// the world. In T01 the player shoots the fireworks shack, whose walls take 450, and three cars attack the diner, whose
    /// deck takes 400 and whose walls on it 7500. The 50 in the head of the files is not used.
    @Test func buildingsBreakWhereTheirPartsDo() throws {
        let files = try TestData.files(), scene = try MissionScene("T01", files: files)
        func building(_ part: String) throws -> Obstacles.Object {
            try #require(scene.obstacles.objects.first { $0.pieces.contains { $0.name == part } })
        }
        func solid(_ name: String, of object: Obstacles.Object) throws -> Solid {
            let part = try #require(object.pieces.firstIndex { $0.name == name })
            return try #require(object.intact.first { $0.part == part })
        }
        let shack = try building("CF1_BLD1"), diner = try building("DW1_DCK1")
        let walls = try solid("CF1_BLD1", of: shack)
        #expect(walls.health == 450 && shack.isRoot(walls))
        let body = try solid("DW1_BLD1", of: diner), deck = try solid("DW1_DCK1", of: diner)
        #expect(body.health == 7500 && !diner.isRoot(body) && diner.pieces[body.part!].parent == deck.part && diner.isRoot(deck))
        // Awnings and doors take nothing.
        #expect(shack.intact.filter { !$0.isHarmless }.count == 1)
        var report: [String] = []
        for (object, name) in [(shack, "shack"), (diner, "diner")] {
            let target = object.place.columns.3
            var start = Transform(aboutY: 0)
            start.columns.3 = SIMD4(target.x, target.y + 1, target.z - 30, 1)
            var drive = try #require(Drive(scene, start: start, isTold: false))
            var controls = Controls(throttle: 0, steering: 0)
            controls.fire = true
            for _ in 0..<Int(60 / Drive.step) where !drive.changes.broken.contains(object.instance) { drive.step(controls) }
            let parts = (drive.changes.brokenParts[object.instance] ?? []).sorted().map { object.pieces[$0].name }
            report.append("the \(name) at \(target.x), \(target.y), \(target.z) after \(drive.hits) hits of \(drive.shotsFired) shots in \((drive.time * 10).rounded() / 10) s, broken \(parts)")
            if name == "shack" { #expect(drive.changes.broken.contains(object.instance) && drive.hits > 5) }
        }
        print("measured: the player's guns break " + report.joined(separator: ", "))
    }

    /// A part breaks with all that hangs on it, and only those show their broken versions (0x46b220, 0x4465b0). When the
    /// diner's walls break, its awnings and roof go with them; the deck it stands on stays, and so does the diner.
    @Test func partsBreakOneByOne() throws {
        let files = try TestData.files(), scene = try MissionScene("T01", files: files)
        let diner = try #require(scene.obstacles.objects.first { $0.pieces.contains { $0.name == "DW1_DCK1" } })
        let walls = try #require(diner.pieces.firstIndex { $0.name == "DW1_BLD1" })
        let deck = try #require(diner.pieces.firstIndex { $0.name == "DW1_DCK1" })
        let below = Set(diner.pieces.indices.filter { diner.hangs($0, on: walls) })
        let names = below.sorted().map { diner.pieces[$0].name }
        print("measured: the diner's walls carry \(names)")
        #expect(below.count > 1 && !below.contains(deck))
        var obstacles = scene.obstacles, events: [Obstacles.Event] = []
        let solid = try #require(diner.intact.firstIndex { $0.part == walls })
        let entry = try #require(obstacles.objects.firstIndex { $0.instance == diner.instance })
        obstacles.strike(entry, part: solid, by: 7501, kinds: .bullets, events: &events)
        #expect(events.count == 1)
        guard case .cracked(let cracked, let parts) = try #require(events.first) else { Issue.record("\(events)"); return }
        #expect(cracked == diner.instance && Set(parts) == below)
        // What is broken takes no more.
        events = []
        obstacles.strike(entry, part: solid, by: 100_000, kinds: .bullets, events: &events)
        #expect(events.isEmpty && obstacles.health(of: diner.instance) == 1)
        // Drawn part by part: the broken pieces where they have them, the others as before.
        let instance = scene.instances[diner.instance]
        var changes = SceneryChanges(), drawn: [Int] = []
        changes.forEachModel(of: instance, at: diner.instance) { drawn.append($0) }
        #expect(drawn == instance.pieces.compactMap(\.intact))
        changes.brokenParts[diner.instance] = below
        drawn = []
        changes.forEachModel(of: instance, at: diner.instance) { drawn.append($0) }
        let expected = instance.pieces.enumerated().compactMap { below.contains($0) ? $1.broken : $1.intact }
        #expect(drawn == expected && drawn.contains { m in instance.pieces.contains { $0.broken == m } })
        // The deck breaks the diner, and what is on it is already broken.
        let deckSolid = try #require(diner.intact.firstIndex { $0.part == deck })
        events = []
        obstacles.strike(entry, part: deckSolid, by: 401, kinds: .bullets, events: &events)
        let rest = diner.pieces.indices.filter { diner.hangs($0, on: deck) && !below.contains($0) }
        print("measured: then the deck breaks \(rest.map { diner.pieces[$0].name })")
        #expect(events == [.cracked(diner.instance, parts: rest), .broke(diner.instance)])
    }

    /// Destroyed by the script, a building breaks where it stands on the world and leaves the rest standing.
    @Test func destroyingBreaksTheRoots() throws {
        let files = try TestData.files(), scene = try MissionScene("T01", files: files)
        let shack = try #require(scene.obstacles.objects.first { $0.pieces.contains { $0.name == "CF1_BLD1" } })
        var obstacles = scene.obstacles, events: [Obstacles.Event] = []
        obstacles.destroy(shack.instance, events: &events)
        let cracked = events.flatMap { event -> [Int] in if case .cracked(_, let parts) = event { parts } else { [] } }
        let roots = shack.pieces.indices.filter { shack.pieces[$0].parent == nil }
        print("measured: the shack's parts \(shack.pieces.map(\.name)), on the world \(roots.map { shack.pieces[$0].name }), broken \(cracked.map { shack.pieces[$0].name })")
        #expect(events.contains(.broke(shack.instance)) && events.filter { $0 == .broke(shack.instance) }.count == 1)
        // Roots that take damage at all; the others stay as they are.
        let breakable = roots.filter { root in shack.intact.contains { $0.part == root && !$0.isHarmless } }
        #expect(!breakable.isEmpty && breakable.count < roots.count)
        #expect(Set(cracked) == Set(shack.pieces.indices.filter { k in breakable.contains { shack.hangs(k, on: $0) } }))
    }

    @Test func ruinsBurn() throws {
        let files = try TestData.files(), scene = try MissionScene("T01", files: files)
        // Drawn part by part, the flames are parts of their own.
        let ruins = scene.instances.map { $0.pieces.compactMap(\.broken).map { scene.models[$0] } }.filter { $0.contains { !$0.facing.isEmpty } }
        let burning = ruins.flatMap { $0.filter { !$0.facing.isEmpty } }
        #expect(!burning.isEmpty)
        for part in burning.flatMap(\.facing) { #expect(Set(part.meshes.keys) == ["xfr1_401.tmt", "xsb1_101.tmt"]) }
        let fire = try #require(scene.films["xfr1_401.tmt"])
        #expect(fire.pictures.count == 17 && fire.speed == 10)
        #expect(fire.frame(at: 0) == 0 && fire.frame(at: 1.65) == 16 && fire.frame(at: 1.75) == 0)
        // Flames glow, walls do not.
        for model in burning { #expect(model.facing.flatMap { $0.meshes["xfr1_401.tmt"]?.vertices ?? [] }.allSatisfy { $0.color.w == 0 }) }
        for ruin in ruins { #expect(ruin.flatMap { $0.meshes.values.flatMap(\.vertices) }.contains { $0.color.w >= 254 }) }
    }

    /// Colour 255 is black. It is a hole only on faces that say so: the police car is solid except for its push bar, and
    /// a scorch mark is not.
    @Test func blackIsNotSeeThrough() throws {
        let files = try TestData.files()
        var builder = ModelBuilder(files: files)
        let car = try builder.carInPieces("t14cp05")
        func solid(_ model: Model, _ picture: String) -> Set<Bool> { Set(model.meshes[picture]?.vertices.map { (1...254).contains($0.color.w) } ?? []) }
        var painted = 0
        for side in car.sides {
            for (picture, mesh) in side[0].meshes where !picture.isEmpty {
                painted += mesh.vertices.count
                #expect(solid(side[0], picture) == [!picture.hasPrefix("cp11gm")], "\(picture)")
            }
        }
        #expect(painted > 100)
        let scorched = try builder.mesh("xs14bdym")
        #expect(solid(scorched, "blast") == [false])
    }

    @Test func onlyTwelveTablesPlayByThemselves() throws {
        let files = try TestData.files(), names = try TestData.archive().names.filter { $0.hasSuffix(".tmt") }
        let playing = try names.filter { try TextureTable(try files.read($0)).speed != nil }
        #expect(playing.count == 12 && playing.contains("cp11lbf1.tmt") && !playing.contains("xbd1_101.tmt"))
        for name in files.missions {
            for film in try MissionScene(name, files: files).films.values { #expect(film.pictures.allSatisfy(files.containsPicture), "\(name): \(film)") }
        }
    }

    /// Breaks everything that can be broken and has an explosion.
    @Test func sceneryExplodes() throws {
        let files = try TestData.files()
        var objects = 0, kinds: [Int: Int] = [:], chain = 0, tried = 0, stuck: [String] = []
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            /// The least that breaks it: what its weakest part on the world can take.
            func toughness(_ object: Obstacles.Object) -> Int? {
                object.intact.filter { object.isRoot($0) && !$0.isHarmless }.compactMap { $0.health ?? (object.health == .max ? nil : object.health) }.min()
            }
            for object in scene.obstacles.objects where !object.explosions.isEmpty && toughness(object) != nil {
                for (kind, _) in object.explosions { #expect(scene.fireworks.explosions.indices.contains(kind)) }
                kinds[object.kind, default: 0] += 1
                objects += 1
            }
            guard let first = scene.obstacles.objects.first(where: { !$0.explosions.isEmpty && toughness($0) ?? .max <= 50 && $0.kind == 2 }) else { continue }
            // A heavy car at a crazy speed goes into the first weak one. Buildings take a quarter of a crash (0x46ac50), so
            // one that takes 100 stands it.
            let model = scene.models[scene.instances[first.instance].model]
            guard let (low, high) = model.bounds else { continue }
            let middle = SIMD3<Double>(first.place.point((low + high) / 2)), reach = Double(simd_length(high - low)) / 2 + 60
            var start = matrix_identity_float4x4
            let from = middle - SIMD3(0, 0, reach)
            start.columns.3 = SIMD4(Float(from.x), Float(scene.ground.contact(from).height), Float(from.z), 1)
            let heavy = SceneCar(name: "heavy", spec: try DrivingTests.spec(weight: 1000), start: start)
            var drive = Drive(heavy, obstacles: scene.obstacles, loose: scene.loose, fireworks: scene.fireworks, on: scene.ground)
            for _ in 0..<600 where drive.explosions == 0 { drive.step(Controls(throttle: 1, steering: 0)) }
            // Where something else is in the way, the car does not get there.
            let way = drive.car.pose.position - middle
            guard drive.explosions > 0 || (way.x * way.x + way.z * way.z).squareRoot() < reach - 50 else { stuck.append(name); continue }
            chain += drive.explosions
            tried += 1
        }
        print("measured: \(objects) objects explode, by kind \(kinds); \(chain) explosions by driving into \(tried) of them, stuck on the way in \(stuck)")
        #expect(objects > 100 && tried >= 3 && chain >= tried)
    }
}
