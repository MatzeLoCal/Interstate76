import I76Formats
import I76World
import Testing
import simd

@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct CockpitTests {
    private static func run(_ seat: inout DriversSeat, _ drive: inout Drive, _ seconds: Float, _ controls: Controls = Controls(), glance: DriversView.Glance = DriversView.Glance()) {
        for _ in 0..<Int((seconds * 60).rounded()) {
            drive.step(controls)
            seat.advance(Drive.step, glance: glance, in: drive)
        }
    }

    private static func instruments(_ car: String = "vppirna1") throws -> Instruments {
        let files = try TestData.files()
        let (instruments, missing) = try Instruments.load(try Equipment(car, files: files), files: files, palette: try Palette(try files.read("t01.act")))
        #expect(missing.isEmpty)
        return instruments
    }

    /// The expected numbers were counted by a separate reader in Python.
    @Test func weaponsAndInteriorsAreRead() throws {
        let files = try TestData.files()
        var weapons = 0, specials = 0, interiors = 0, mounts = 0, ammunition = 0, missing: Set<String> = []
        for name in files.names {
            switch name.suffix(4) {
            case ".vcf":
                let car = try CarConfiguration(try files.read(name))
                weapons += car.weapons.count
                specials += car.specials.count
                for weapon in car.weapons.values where !files.contains(weapon) { missing.insert(weapon) }
                for special in car.specials { #expect(Special(rawValue: special) != nil, "special \(special) of \(name)") }
            case ".vdf":
                let body = try CarBody(try files.read(name))
                mounts += body.mounts.count
                if !body.interior.isEmpty {
                    interiors += 1
                    #expect(body.place(of: .driversEye) != nil, "\(name)")
                }
            case ".gdf": ammunition += try WeaponDefinition(try files.read(name)).ammunition
            default: continue
            }
        }
        #expect(weapons == 846)
        #expect(specials == 115)
        #expect(missing == ["gsball.gdf"], "the release itself lacks this weapon of the milk truck vxmilk1")
        #expect(interiors == 47)
        #expect(mounts == 149)
        #expect(ammunition == 28736)
    }

    @Test func everyCarHasACockpit() throws {
        let files = try TestData.files()
        var builder = ModelBuilder(files: files), count = 0, withoutWheel: Set<String> = []
        for name in files.names where name.hasSuffix(".vcf") {
            let car = try CarConfiguration(try files.read(name))
            guard files.contains(car.body), let cockpit = try builder.cockpit(String(name.dropLast(4))) else { continue }
            count += 1
            let bounds = try #require(cockpit.inside.bounds), eye = cockpit.eye.origin
            if car.body.lowercased() != "vxturret.vdf" {
                #expect(all(eye .> bounds.low) && all(eye .< bounds.high), "the eye of \(name) at \(eye) is outside of \(bounds)")
            }
            guard car.body.lowercased() != "varmdilo.vdf" else { continue }
            for panel in Instruments.Panel.allCases where cockpit.inside.meshes[panel.rawValue] == nil {
                #expect(panel == .wheel || panel == .gear || panel == .damage || panel == .leftHand || panel == .rightHand, "\(name) has no \(panel)")
                if panel == .wheel { withoutWheel.insert(car.body.lowercased()) }
            }
        }
        print("measured: \(count) cockpits, none has a wheel in \(withoutWheel.sorted()), missing \(builder.missing.sorted())")
        #expect(count > 250)
        #expect(withoutWheel.isSubset(of: ["vstank.vdf", "vuacobra.vdf", "vuhuey.vdf", "vuphantm.vdf", "vxufo.vdf"]))
        #expect(builder.missing == ["xk51dash.geo"], "the release itself lacks the dashboard of the tractor")
    }

    @Test func theDialsFollowTheCar() throws {
        let scene = try MissionScene("T01", files: try TestData.files())
        var drive = try #require(Drive(scene, isTold: false)), seat = try #require(DriversSeat(scene))
        Self.run(&seat, &drive, 0.1)
        #expect(seat.instruments.speedNeedle == 0)
        #expect(abs(seat.instruments.engineNeedle - 1050 * 0.028125) < 0.01)
        #expect(Set(seat.instruments.shown.keys) == Set(Instruments.Panel.allCases))
        let before = seat.instruments.shown
        Self.run(&seat, &drive, 5, Controls(throttle: 1, steering: 0))
        #expect(abs(seat.instruments.speedNeedle - drive.car.speed * 2.23694 * 1.85333) < 0.01 && seat.instruments.speedNeedle > 90)
        for panel in [Instruments.Panel.damage, .gear, .weapons, .specials, .wheel, .leftHand, .rightHand] {
            #expect(seat.instruments.shown[panel]?.version == before[panel]?.version, "\(panel) has no reason to change")
        }
        #expect(seat.instruments.shown[.radar]!.version > before[.radar]!.version + 20, "its line moves five times per second")

        drive.reverse()
        drive.hit(car: 0, with: Blow(.collision, 60, at: SIMD3(-1, 0, 0)))
        Self.run(&seat, &drive, 1, Controls(throttle: 0, steering: 1))
        for panel in [Instruments.Panel.damage, .gear, .compass, .wheel] { #expect(seat.instruments.shown[panel]!.version > before[panel]!.version, "\(panel)") }
        // Only the lamp of the left chassis, which lies at 127, 42.
        let old = before[.damage]!.picture, new = seat.instruments.shown[.damage]!.picture
        let changed = (0..<old.width * old.height).filter { old.pixels[$0 * 4..<$0 * 4 + 4] != new.pixels[$0 * 4..<$0 * 4 + 4] }.map { ($0 % old.width, old.height - 1 - $0 / old.width) }
        #expect(!changed.isEmpty && changed.allSatisfy { (127...142).contains($0.0) && (42...85).contains($0.1) })
    }

    /// Two kilometres of flat ground, with the other car 300 m away in different directions.
    @Test func theRadarShowsWhereCarsAre() throws {
        let ground = try DrivingTests.ground()
        func radar(_ others: [SceneCar]) throws -> Picture {
            var instruments = try Self.instruments()
            instruments.update(Drive(try CollisionTests.sceneCar(at: 2000), others: others, on: ground), seconds: 0)
            return try #require(instruments.shown[.radar]).picture
        }
        let empty = try radar([])
        for (x, z, spot) in [(Float(2000), Float(2300), SIMD2(99, 90)), (2300, 2000, SIMD2(124, 65)), (2000, 1700, SIMD2(99, 39))] {
            let picture = try radar([try CollisionTests.sceneCar(at: z, x: x)])
            let changed = (0..<empty.width * empty.height).filter { empty.pixels[$0 * 4..<$0 * 4 + 4] != picture.pixels[$0 * 4..<$0 * 4 + 4] }
                .map { SIMD2($0 % empty.width, $0 / empty.width) }.filter { $0.x < 150 }
            #expect(changed.count == 4 && changed.contains { simd_distance(SIMD2<Float>($0), SIMD2<Float>(spot)) <= 1 }, "a car at \(x), \(z) shows at \(changed)")
        }
        let far = try radar([try CollisionTests.sceneCar(at: 2700)])
        #expect(far.pixels == empty.pixels, "600 m is as far as it sees")
    }

    @Test func theHeadTurnsAsInTheOriginal() {
        var view = DriversView(track: 1.6, wheelbase: 2.8)
        func look(_ glance: DriversView.Glance, _ seconds: Int = 2) { for _ in 0..<seconds * 60 { view.advance(1 / 60, glance: glance, acceleration: .zero) } }
        #expect(view.yaw == 0 && view.pitch == -13, "at first the road and what hangs under the roof")
        func points(_ yaw: Float, _ pitch: Float) -> Bool { abs(view.yaw - yaw) < 0.2 && abs(view.pitch - pitch) < 0.2 }
        look(DriversView.Glance(down: true))
        #expect(points(0, 6), "the dials")
        #expect(view.turn.direction(SIMD3(0, 0, 1)).y < 0)
        look(DriversView.Glance(right: true))
        #expect(points(93, -3) && view.aimsRight && view.turn.direction(SIMD3(0, 0, 1)).x > 0.9)
        look(DriversView.Glance(left: true), 3)
        #expect(points(-88, -3) && view.aimsLeft && !view.aimsRight)
        look(DriversView.Glance(back: true), 3)
        #expect(points(160, -2))
        look(DriversView.Glance(), 3)
        #expect(points(0, -13))
    }

    /// The head stays level while the car sinks on its springs.
    @Test func theHeadLeansWithTheCar() {
        func forward(_ acceleration: SIMD3<Float>) -> (along: SIMD3<Float>, up: SIMD3<Float>) {
            var view = DriversView(track: 1.6, wheelbase: 2.8)
            for _ in 0..<300 { view.advance(1 / 60, glance: DriversView.Glance(), acceleration: acceleration) }
            return (view.turn.direction(SIMD3(0, 0, 1)), view.turn.direction(SIMD3(0, 1, 0)))
        }
        let still = forward(.zero)
        #expect(forward(SIMD3(0, 0, 6)).along.y < still.along.y - 0.03, "speeding up lifts the bonnet into view")
        #expect(forward(SIMD3(0, 0, -6)).along.y > still.along.y + 0.03)
        #expect(forward(SIMD3(8, 0, 0)).up.x > still.up.x + 0.01, "it leans into the turn")
    }

    @Test func theEyeSitsInTheCar() throws {
        let scene = try MissionScene("T01", files: try TestData.files())
        var drive = try #require(Drive(scene, isTold: false)), seat = try #require(DriversSeat(scene))
        Self.run(&seat, &drive, 3, Controls(throttle: 1, steering: 0.5))
        let pose = drive.shown.pose, eye = seat.eye(in: drive), mirror = seat.mirror(in: drive)
        #expect(simd_distance(SIMD3<Float>(eye.position - pose.position), pose.right * -0.41 + pose.up * 1.25 + pose.forward * 0.03) < 0.02)
        #expect(simd_dot(eye.turn.direction(SIMD3(0, 0, 1)), pose.forward) > 0.9)
        #expect(simd_dot(mirror.turn.direction(SIMD3(0, 0, 1)), pose.forward) < -0.99)
        let all = drive.instances.count, others = drive.instances(withPlayer: false).count
        #expect(others < all)
        #expect(seat.instances(in: drive).count == 4, "inside, mirror and two needles")
        seat.showsMirror = false
        #expect(seat.instances(in: drive).count == 3)
    }
}
