import I76Formats
import I76World
import Testing
import simd

/// What is heard: the names of the sounds in the files, the rules by which the drive makes them, and the music.
struct SoundTests {
    private static func parts() throws -> PartsCatalogue {
        let files = try TestData.files()
        return try PartsCatalogue(components: try files.read("compnent.cdf"), engineTable: try files.read("engsnd.dat"))
    }

    private static func place(_ x: Float, _ y: Float, _ z: Float, yaw: Float = 0) -> Transform {
        var place = Transform(aboutY: yaw * .pi / 180)
        place.columns.3 = SIMD4(x, y, z, 1)
        return place
    }

    private static func car(_ weapons: [FittedWeapon] = [], z: Float = 2000, yaw: Float = 0, engine: Int = 0) throws -> SceneCar {
        var spec = try DrivingTests.spec()
        spec.engineSound = try parts().engineSound(number: engine)
        return SceneCar(name: "test", spec: spec, weapons: weapons, specials: [], start: place(2000, 100, z, yaw: yaw))
    }

    private static func run(_ drive: inout Drive, _ seconds: Float, _ controls: Controls = Controls()) -> [Noise] {
        var noises: [Noise] = []
        for _ in 0..<Int((seconds / Drive.step).rounded()) {
            drive.step(controls)
            noises += drive.takeNoises()
        }
        return noises
    }

    // MARK: Files

    @Test func theEngineTableNamesTheSounds() throws {
        let parts = try Self.parts(), first = try #require(parts.engineSound(number: 0))
        #expect(first.loop == "einp1.wav" && first.revs && first.horn == "vhorn1.wav")
        #expect(first.starts.map(\.sound) == ["esnp1.wav", "esnp2.wav", "esnp3.wav"] && first.starts.map(\.seconds) == [0.4, 1.2, 4])
        // The tank does not rev, and nothing is heard of number 99.
        #expect(parts.engineSound(number: 4)?.loop == "eitank.wav" && parts.engineSound(number: 4)?.revs == false)
        #expect(parts.engineSound(number: 99)?.loop == nil && parts.engineSound(number: 99)?.horn == "vhorn6.wav")
    }

    @Test func everyMissionHasTheTrackOfItsCD() throws {
        let files = try TestData.files()
        let tracks = ["T01": 2, "T02": 3, "T03": 4, "T04": 5, "T05": 6, "T06": 7, "T07": 8, "T08": 9, "T09": 10, "T10": 11, "T11": 12, "T12": 13,
                      "T13": 3, "T14": 5, "T15": 2, "T16": 7, "T17": 4, "S01": 1, "S04": 4, "M09": 15, "M11": 14, "A01": 7]
        var read: [String: Int] = [:]
        for name in files.missions {
            read[String(name.prefix(3))] = try Mission(try files.read(name + ".msn")).world.musicTrack
        }
        for (mission, track) in tracks { #expect(read[mission] == track, "\(mission): \(read[mission] ?? -1)") }
        // Track 1 holds the game's data; the others are there as music.
        for (mission, track) in read where track != 1 { #expect(files.music(track: track) != nil, "\(mission): track \(track)") }
        #expect(files.music(track: 1) == nil)
    }

    /// Every sound that the files or the rules name can be read.
    @Test func everySoundThatIsNamedIsThere() throws {
        let files = try TestData.files(), parts = try Self.parts()
        var names: Set<String> = ["vexplode.wav", "vvch2.wav", "vvcre2.wav", "vvcbb3.wav", "vnvco3.wav", "vnvcs5.wav", "vnvcs3.wav", "vnvcs1.wav", "vtcoll.wav",
                                  "vskid.wav"]
        for number in [0, 1, 2, 3, 4, 5, 10, 20, 41, 50, 51, 99] {
            let sound = try #require(parts.engineSound(number: number))
            names.formUnion([sound.loop, sound.horn].compactMap(\.self) + sound.starts.compactMap(\.sound))
        }
        var weapons = 0, scenery = 0
        for name in files.names where name.hasSuffix(".gdf") {
            let weapon = try WeaponDefinition(try files.read(name))
            names.formUnion([weapon.sound].compactMap(\.self) + weapon.projectile.sounds.compactMap(\.self))
            weapons += 1
        }
        for name in files.names where name.hasSuffix(".sdf") {
            guard let definition = try? SceneryDefinition(try files.read(name)), let sound = definition.sound else { continue }
            names.insert(sound)
            scenery += 1
        }
        var rates: [Double: Int] = [:]
        for name in names.sorted() {
            let wave = try Wave(try files.sound(name))
            #expect(wave.samples.count > 100, "\(name)")
            rates[wave.rate, default: 0] += 1
        }
        print("measured: \(names.count) sounds, \(weapons) weapons, \(scenery) things that make a sound when they break, rates \(rates)")
        #expect(names.count > 60 && scenery > 10)
    }

    // MARK: Rules

    @Test func theEnginePitchFollowsTheRevolutions() throws {
        var drive = Drive(try Self.car(), on: try DrivingTests.ground())
        _ = Self.run(&drive, 3, Controls(throttle: 0.9999, steering: 0))
        let engine = try #require(drive.engineNoises.first), rpm = drive.car.engine.rpm
        #expect(engine.car == 0 && engine.sound.loop == "einp1.wav" && rpm > 1050)
        // 8268.75 Hz at 1050 revolutions, twice that at 6000, for a recording of 11025 Hz.
        #expect(abs(engine.pitch(recordedAt: 11025) - 0.75 * (1 + (rpm - 1050) / 4950)) < 0.0001)
        #expect(abs(engine.pitch(recordedAt: 22050) * 2 - engine.pitch(recordedAt: 11025)) < 0.0001)
        let tank = Drive(try Self.car(engine: 4), on: try DrivingTests.ground())
        #expect(tank.engineNoises.first?.pitch(recordedAt: 11025) == 1)
        #expect(abs(loudness(ofVolume: 50) - pow(10, -4 / 20)) < 0.0001 && loudness(ofVolume: 100) == 1 && loudness(ofVolume: 0) == 0)
    }

    @Test func gunsAreHeardWhereTheyFireAndWhereTheyHit() throws {
        let gun = try WeaponDefinition(try TestData.files().read("gmmedium.gdf"))
        let fitted = FittedWeapon(gun, row: 0, aim: .front, mount: Self.place(0, 1, 1))
        var drive = Drive(try Self.car([fitted]), others: [try Self.car(z: 2050)], on: try DrivingTests.ground())
        var trigger = Controls()
        trigger.fire = true
        let noises = Self.run(&drive, 1, trigger)
        print("measured: \(drive.shotsFired) shots, \(drive.hits) hits, heard \(Set(noises.map(\.name)).sorted())")
        let fired = noises.filter { $0.name == gun.sound && $0.source == .car(0) }
        #expect(gun.sound != nil && fired.count == drive.shotsFired && fired.allSatisfy { $0.repeats == .whileMade })
        let hitSound = try #require(gun.projectile.sounds[Projectile.Target.car.rawValue])
        #expect(noises.contains { $0.name == hitSound && $0.repeats == .never })
    }

    /// Guns, flamers, rockets and droppers have the mark for a sound that goes on while they fire (GDFC +128), cannons
    /// do not. It stops soon after the trigger is let go; before 2026-12-12 it played to its end and once more, up to 4 s.
    @Test func gunSoundsStopWithTheTrigger() throws {
        let files = try TestData.files()
        var marked: [String] = [], unmarked: [String] = []
        for name in files.names.filter({ $0.lowercased().hasSuffix(".gdf") }).sorted() {
            let weapon = try WeaponDefinition(try files.read(name))
            if weapon.soundGoesOn { marked.append(weapon.name) } else { unmarked.append(weapon.name) }
        }
        print("measured: sounds that go on \(marked.count), each shot by itself \(unmarked.sorted())")
        #expect(unmarked.count == 8 && unmarked.allSatisfy { $0.contains("Cannon") || $0.contains("Turret") })
        #expect(marked.contains("30cal MG") && marked.contains("FlameThrower") && marked.count == 35)
        // Made ten times a second it goes on; let go, it stops within 0.15 s.
        #expect(Noise.isKept(madeAt: 1, now: 1.1) && !Noise.isKept(madeAt: 1, now: 1.16))
        // A cannon's shots each sound by themselves.
        let cannon = try WeaponDefinition(try files.read("gclight.gdf"))
        let fitted = FittedWeapon(cannon, row: 0, aim: .front, mount: Self.place(0, 1, 1))
        var drive = Drive(try Self.car([fitted]), on: try DrivingTests.ground())
        var trigger = Controls()
        trigger.fire = true
        let fired = Self.run(&drive, 1, trigger).filter { $0.name == cannon.sound }
        #expect(!fired.isEmpty && fired.allSatisfy { $0.repeats == .never })
        // The horn goes on while it is held.
        var horn = Drive(try Self.car(), on: try DrivingTests.ground())
        var honk = Controls()
        honk.horn = true
        #expect(Self.run(&horn, 0.5, honk).contains { $0.repeats == .whileMade })
    }

    @Test func carsThatMeetAreHeardFarAway() throws {
        var drive = Drive(try Self.car(), others: [try Self.car(z: 2040, yaw: 180)], on: try DrivingTests.ground())
        let noises = Self.run(&drive, 4, Controls(throttle: 0.9999, steering: 0))
        let crashes = noises.filter { $0.name.hasPrefix("vvc") }
        print("measured: heard \(noises.map(\.name))")
        #expect(!crashes.isEmpty && crashes.allSatisfy { $0.near == 100 && $0.source == .car(0) })
    }
}
