import Foundation
import I76Formats
import I76World
import Testing

/// The trip: the car it begins with and what of the car goes on from one mission to the next (Claude/Docs/FLOW.md).
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct TripTests {
    private static let front = SIMD3<Float>(0, 0, 1), left = SIMD3<Float>(-1, 0, 0)

    /// The trip's mission with its car, as the app opens it.
    static func scene(_ trip: inout Trip, _ files: GameFiles) throws -> (MissionScene, PartsBook) {
        let book = try PartsBook(files: files)
        try trip.prepare(book)
        return (try MissionScene(trip.mission, files: try trip.files(files, book), car: Trip.carFile), book)
    }

    /// Every trip mission names Jade's car; the shell gives the player "Stock (Orange)" instead.
    @Test func aTripBeginsInTheOrangePiranha() throws {
        let files = try TestData.files()
        var trip = Trip()
        #expect(trip.mission == "T01" && trip.scene == 1 && !trip.isOver && trip.build == nil && trip.van.isEmpty)
        let (scene, book) = try Self.scene(&trip, files)
        let car = try #require(scene.player)
        let fitted = car.weapons.filter { $0.row != nil }.map(\.definition.name).sorted()
        let expected = try ["goilslck", "gmlight", "gmlight", "gdumb"].map { try WeaponDefinition(try files.read($0 + ".gdf")).name }.sorted()
        print("measured: the trip's car carries \(fitted)")
        #expect(fitted == expected)
        // Not the car the mission names.
        #expect(try MissionScene("T01", files: files).player?.weapons.filter { $0.row != nil }.map(\.definition.name).sorted() != fitted)

        // Nothing changed: the file handed to the game says what vppt01.vcf says.
        let build = try #require(trip.build)
        let original = try CarConfiguration(try files.read("vppt01.vcf")), made = try CarConfiguration(try build.configuration(book))
        #expect(made.name == original.name && made.body == original.body && made.paint == original.paint)
        #expect(made.engine == original.engine && made.suspension == original.suspension && made.brakes == original.brakes)
        #expect(made.wheels.map { $0?.lowercased() } == original.wheels.map { $0?.lowercased() })
        #expect(made.weapons.mapValues { $0.lowercased() } == original.weapons.mapValues { $0.lowercased() } && made.specials == original.specials)
        print("measured: vppt01 is \(build.engine.name), \(build.suspension.name), \(build.brakes.name), tyres \(build.tyres.map { $0?.name ?? "-" }), weapons \(build.weapons.mapValues(\.name)), specials \(build.specials.map { $0?.name ?? "-" })")
        // The installation's own vehscn.vcf is hidden by the one made here.
        let made2 = try trip.files(files, book)
        #expect(try made2.read("VEHSCN.VCF") == build.configuration(book) && made2.contains("vehscn.vcf"))
    }

    /// Engine, suspension, brakes, tyres and weapons come out of a mission as they are; armour, chassis and ammunition are
    /// full again in the next one.
    @Test func theDamageInsideGoesOnToTheNextMission() throws {
        let files = try TestData.files()
        var trip = Trip()
        var drive = try #require(Drive(try Self.scene(&trip, files).0, isTold: false))
        for _ in 0..<12 { drive.hit(car: 0, with: Blow(.blast, 120, at: Self.front)) }
        for _ in 0..<12 { drive.hit(car: 0, with: Blow(.blast, 120, at: Self.left)) }
        drive.step(Controls())
        let hurt = drive.car
        #expect(hurt.condition.end == nil)
        let inside = [hurt.condition.engine, hurt.condition.suspension, hurt.condition.brakes] + hurt.condition.tyres.compactMap(\.self)
        #expect(inside.contains { $0.share < 1 } && hurt.condition.armour[0].share < 1)
        trip.won(with: hurt)
        #expect(trip.scene == 2 && trip.mission == "T02")
        let build = try #require(trip.build)
        // As on a car that is not the player's: the player's parts last four times as long. Whole parts are just whole.
        func points(_ health: Condition.Health) -> Int? { health.left < health.new ? health.left / 4 : nil }
        #expect(build.engine.condition == points(hurt.condition.engine) && build.brakes.condition == points(hurt.condition.brakes))
        #expect(build.suspension.condition == points(hurt.condition.suspension) && build.suspension.condition != nil)

        var next = try #require(Drive(try Self.scene(&trip, files).0, isTold: false))
        let fresh = next.car
        next.carry(build)
        let car = next.car, condition = car.condition
        var again = trip
        again.won(with: car)
        #expect(again.build?.engine == build.engine && again.build?.tyres == build.tyres && again.build?.weapons == build.weapons)
        #expect(condition.engine.left == build.engine.condition.map { $0 * 4 } ?? condition.engine.new)
        for i in 0..<6 { #expect(condition.tyres[i]?.left == build.tyres[i].map { $0.condition.map { $0 * 4 } ?? condition.tyres[i]!.new }, "tyre \(i)") }
        #expect(condition.armour.map(\.share).allSatisfy { $0 == 1 } && condition.chassis.map(\.share).allSatisfy { $0 == 1 })
        #expect(zip(car.armament.weapons, fresh.armament.weapons).allSatisfy { $0.ammunition == $1.ammunition })
        // A damaged engine pulls less.
        #expect(condition.engine.share < 1 ? car.engine.power < fresh.engine.power : true)
        print("measured: carried engine \(build.engine), suspension \(build.suspension), brakes \(build.brakes), tyres \(build.tyres), weapons \(build.weapons)")
    }

    /// 0x404151: after T04 the game writes no state file, so the car goes on as it came into T04. T04 and T12 leave
    /// no salvage.
    @Test func afterT04TheCarIsAsItCameIn() throws {
        let files = try TestData.files()
        var trip = Trip()
        var drive = try #require(Drive(try Self.scene(&trip, files).0, isTold: false))
        let wreck = [CarPart("eng02", condition: 100), CarPart("gmlight.gdf", condition: 10)]
        for _ in 0..<3 { trip.won(with: drive.car, found: wreck); trip.driveOn() }
        #expect(trip.mission == "T04")
        let before = trip.build
        for _ in 0..<12 { drive.hit(car: 0, with: Blow(.blast, 120, at: Self.front)) }
        trip.won(with: drive.car, found: wreck)
        #expect(trip.mission == "T05" && trip.build == before && trip.salvage.isEmpty)
        for _ in 5...11 { trip.won(with: drive.car, found: wreck) }
        #expect(trip.mission == "T12" && !trip.salvage.isEmpty)
        trip.won(with: drive.car, found: wreck)
        #expect(trip.salvage.isEmpty)
        for _ in 13...17 { trip.won(with: drive.car) }
        #expect(trip.isOver && trip.scene == 18)
        trip.won(with: drive.car)
        #expect(trip.scene == 18)
    }

    @Test func aTripIsKeptAndReadBackWhole() throws {
        let files = try TestData.files()
        var trip = Trip()
        var drive = try #require(Drive(try Self.scene(&trip, files).0, isTold: false))
        drive.hit(car: 0, with: Blow(.blast, 900, at: Self.front))
        trip.won(with: drive.car, found: [CarPart("gmlight.gdf", condition: 5)], missionParts: [CarPart("eng01")])
        trip.take(salvage: 0)
        #expect(!trip.van.isEmpty)
        let data = try JSONEncoder().encode(trip)
        #expect(try JSONDecoder().decode(Trip.self, from: data) == trip)
        // A trip kept by the version before, without van and parts.
        let old = try JSONDecoder().decode(Trip.self, from: Data(#"{"scene":3,"car":"vppt01","parts":{"engine":10}}"#.utf8))
        #expect(old.scene == 3 && old.build == nil && old.van.isEmpty && old.salvage.isEmpty)

        // The trip under way and the bookmarks, in a folder of their own.
        let folder = FileManager.default.temporaryDirectory.appending(path: "I76TripTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TripStore(folder: folder)
        #expect(store.current == nil && store.bookmarks.isEmpty)
        try store.keep(trip)
        #expect(store.current == trip)
        try store.save(Trip(), as: "Scene 1.")
        try store.save(trip, as: "Scene 2./with a slash")
        #expect(store.hasBookmark(named: "Scene 1.") && !store.hasBookmark(named: "Scene 3."))
        #expect(store.bookmarks.map(\.name) == ["Scene 2./with a slash", "Scene 1."])
        // The same name replaces the bookmark.
        try store.save(trip, as: "Scene 1.")
        #expect(store.bookmarks.count == 2 && store.bookmarks.allSatisfy { $0.trip == trip })
    }
}
