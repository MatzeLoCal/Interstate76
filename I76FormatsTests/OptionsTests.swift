import Foundation
import I76Formats
import I76World
import Testing
import simd

/// The Play Options page of the pad and what each option does in the game (Claude/Docs/OPTIONS.md).
struct OptionsTests {
    // MARK: The player file and the page

    @Test func thePlayerFileIsReadAsTheShellReadsIt() throws {
        // As installed: no switches, Wimp.
        var bytes = [UInt8](repeating: 0, count: 0x60)
        #expect(PlayOptions(playerFile: bytes) == PlayOptions(switches: [], difficulty: .wimp))
        bytes[0x58] = 0x1d
        bytes[0x5c] = 2
        let options = try #require(PlayOptions(playerFile: bytes))
        #expect(options.switches == [.arcade, .ammunition, .armour, .chassis] && options.difficulty == .badass && options.isCheating)
        // Arcade physics, salvage and wiper fluid are no cheats.
        #expect(!PlayOptions(switches: [.arcade, .noSalvage, .wiperFluid]).isCheating)
        #expect(PlayOptions(playerFile: [UInt8](repeating: 0, count: 0x50)) == nil)
        #expect(PlayOptions.Difficulty.allCases.map(\.name) == ["Wimp", "Champion", "Badass"])
        #expect(PlayOptions.Difficulty.badass.next == .wimp)
        if let folder = TestData.folder {
            let installed = try #require(PlayOptions(playerFile: Array(try Data(contentsOf: folder.appending(path: "I76PLYR.DEF")))))
            print("measured: the installation's I76PLYR.DEF says \(installed.switches.rawValue), \(installed.difficulty.name)")
            #expect(try TestData.files().read("i76plyr.def").count == 0x60)
        }
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func thePageWorksAsTheShells() throws {
        let store = MenuTests.store()
        let art = try MenuTests.art()
        #expect(art.playOptions.width == 640 && art.playOptions.height == 480)
        var menus = Menus(art: art, store: store, place: .trip(Trip()), options: PlayOptions(difficulty: .wimp))
        // The pad's first line between missions.
        #expect(menus.click(x: 210, y: 125) == nil && menus.page == .playOptions)
        let plain = menus.draw()
        // A click on a row turns its switch over; its x is written at 205, 140.
        _ = menus.click(x: 300, y: 145)
        #expect(menus.options.switches == [.arcade])
        let marked = menus.draw()
        let mark = (0..<12).flatMap { y in (205..<215).map { x in marked.pixels[(140 + y) * 640 + x] } }
        // The printed letters are value 15, which the pad's table leaves as it is.
        let x = try #require(art.print.glyph(UInt8(ascii: "x")))
        #expect(Set(x.pixels.compactMap(\.self)) == [15] && mark.contains(15) && marked.pixels != plain.pixels)
        // The difficulty goes round.
        _ = menus.click(x: 450, y: 420)
        #expect(menus.options.difficulty == .champion)
        // Cancel brings them back as they were, and nothing is written.
        _ = menus.click(x: 410, y: 444)
        #expect(menus.page == .options && menus.options == PlayOptions(difficulty: .wimp) && store.playOptions == nil)

        // Done keeps them.
        _ = menus.click(x: 210, y: 125)
        _ = menus.click(x: 300, y: 145)
        _ = menus.click(x: 300, y: 191)
        _ = menus.click(x: 355, y: 444)
        #expect(menus.page == .options && store.playOptions == PlayOptions(switches: [.arcade, .noSalvage], difficulty: .wimp))

        // With a cheat Tad's card asks first: No stays on the page, Yes keeps them.
        _ = menus.click(x: 210, y: 125)
        _ = menus.click(x: 300, y: 237)
        let before = menus.draw().pixels
        _ = menus.click(x: 355, y: 444)
        #expect(menus.page == .playOptions && menus.draw().pixels != before)
        _ = menus.click(x: 440, y: 255)
        #expect(menus.page == .playOptions && menus.draw().pixels == before)
        _ = menus.click(x: 355, y: 444)
        _ = menus.click(x: 390, y: 255)
        #expect(menus.page == .options && store.playOptions?.switches == [.arcade, .noSalvage, .ammunition])
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func bookmarksBringNoSalvageManagementAlong() throws {
        let store = MenuTests.store()
        var trip = Trip()
        let files = try TestData.files()
        let (first, _) = try TripTests.scene(&trip, files)
        trip.won(with: try #require(Drive(first, isTold: false)).car, salvages: false)
        #expect(trip.salvage.isEmpty && trip.scene == 2 && trip.sceneCar == "vppt02")
        try store.save(trip, as: "Without", switches: [.noSalvage])
        try store.save(trip, as: "With")
        var menus = Menus(art: try MenuTests.art(), store: store, options: PlayOptions(switches: [.arcade]))
        // Saved in the same thousandth of a second, either can be listed first.
        func load(_ name: String) throws -> Trip? {
            let row = try #require(store.bookmarks.firstIndex { $0.name == name })
            menus.open(.loadBookmark)
            _ = menus.click(x: 300, y: 190 + row * (menus.art.hand.height + 8))
            guard case .load(let trip) = menus.click(x: 335, y: 425) else { return nil }
            return trip
        }
        let with = try #require(try load("With"))
        #expect(menus.options.switches == [.arcade] && with.car == Trip.firstCar && with.build != nil)
        let without = try #require(try load("Without"))
        #expect(menus.options.switches == [.arcade, .noSalvage] && store.playOptions?.switches == [.arcade, .noSalvage])
        // The scene's own car, new.
        #expect(without.car == "vppt02" && without.build == nil && without.scene == 2)
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func withoutSalvageManagementOnlyTheNoticeShows() throws {
        let files = try TestData.files()
        var trip = Trip()
        let (first, book) = try TripTests.scene(&trip, files)
        trip.won(with: try #require(Drive(first, isTold: false)).car, salvages: false)
        let art = try ShellArt(try ShellTests.database())
        var shop = try Workshop(trip: trip, book: book, art: art, strokes: [0, 0, 0], managed: false)
        #expect(shop.page == .unmanaged && shop.draw().pixels == ShellCanvas(art.unmanaged).pixels)
        #expect(shop.click(x: 100, y: 280) == nil)
        #expect(shop.click(x: 380, y: 282) == .saveBookmark)
        #expect(shop.click(x: 240, y: 282) == .driveOn)
        #expect(shop.trip.car == "vppt02" && shop.trip.build == nil)
        // The trip goes on in it.
        var next = shop.trip
        let (second, _) = try TripTests.scene(&next, files)
        let weapons = second.player?.weapons.filter { $0.row != nil }.count ?? 0
        print("measured: vppt02 carries \(weapons) weapons")
        #expect(next.build != nil && weapons > 0)
    }

    // MARK: In the game

    private static func place(_ x: Float, _ y: Float, _ z: Float, upsideDown: Bool = false) -> Transform {
        let up: SIMD3<Float> = upsideDown ? SIMD3(0, -1, 0) : SIMD3(0, 1, 0), right: SIMD3<Float> = upsideDown ? SIMD3(-1, 0, 0) : SIMD3(1, 0, 0)
        return Transform(Placement(right: right, up: up, forward: SIMD3(0, 0, 1), origin: SIMD3(x, y, z)))
    }

    private static func car(_ weapons: [FittedWeapon] = [], z: Float = 2000, upsideDown: Bool = false) throws -> SceneCar {
        SceneCar(name: "test", spec: try DrivingTests.spec(), weapons: weapons, start: place(2000, upsideDown ? 102 : 100, z, upsideDown: upsideDown))
    }

    private static func gun() throws -> FittedWeapon {
        FittedWeapon(try WeaponDefinition(try TestData.files().read("gmmedium.gdf")), row: 0, aim: .front, mount: place(0, 1, 1))
    }

    private static func run(_ drive: inout Drive, _ seconds: Float, _ controls: Controls = Controls(), _ each: (Drive) -> Void = { _ in }) {
        for _ in 0..<Int((seconds / Drive.step).rounded()) {
            drive.step(controls)
            each(drive)
        }
    }

    private static func lost(_ car: Car) -> Int {
        let c = car.condition
        return (c.armour + c.chassis + [c.engine, c.suspension, c.brakes] + c.tyres.compactMap(\.self)).reduce(0) { $0 + $1.new - $1.left }
    }

    /// Full lock at 20 m/s on ground of grip 1: the original lets the car turn up to wheel grip x 7.84, more than twice
    /// the limit of grip here, so it skids; in arcade mode it turns no tighter than the limit and never even drifts.
    @Test func arcadePhysicsTurnsNoTighterThanTheWheelsHold() throws {
        let ground = try DrivingTests.ground(grip: 1)
        func turn(_ options: PlayOptions) throws -> (angle: Float, skids: Bool) {
            var drive = Drive(try Self.car(), on: ground)
            drive.apply(options)
            // Gently, so that the wheels do not spin for long, then rolling until they grip.
            for _ in 0..<3600 where simd_length(drive.car.velocity) < 20 { drive.step(Controls(throttle: 0.2, steering: 0)) }
            Self.run(&drive, 1)
            #expect(!drive.car.skidding && simd_length(drive.car.velocity) > 18)
            let before = drive.car.pose.forward
            var skids = false
            Self.run(&drive, 0.5, Controls(throttle: 0, steering: 1)) { skids = skids || $0.car.skidding }
            return (acos(min(simd_dot(drive.car.pose.forward, before), 1)), skids)
        }
        let plain = try turn(PlayOptions()), arcade = try turn(PlayOptions(switches: .arcade))
        print("measured: at full lock from 20 m/s the car turns by \(plain.angle) and skids \(plain.skids); in arcade mode \(arcade.angle), \(arcade.skids)")
        #expect(plain.skids && !arcade.skids)
    }

    @Test func onItsRoofACarIsWreckedUnlessInArcadeMode() throws {
        let ground = try DrivingTests.ground()
        for arcade in [false, true] {
            var drive = Drive(try Self.car(upsideDown: true), on: ground)
            drive.apply(PlayOptions(switches: arcade ? .arcade : []))
            Self.run(&drive, 3)
            print("measured: upside down \(arcade ? "in arcade mode" : "") the car ends \(String(describing: drive.car.condition.end)), up \(drive.car.pose.up.y)")
            #expect(arcade ? drive.car.pose.up.y > 0.9 && drive.car.condition.end == nil : drive.car.condition.end == .exploded)
        }
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func unlimitedAmmunitionIsNeverUsedUp() throws {
        let ground = try DrivingTests.ground()
        for unlimited in [false, true] {
            var drive = Drive(try Self.car([try Self.gun()]), on: ground)
            drive.apply(PlayOptions(switches: unlimited ? .ammunition : []))
            var fire = Controls()
            fire.fire = true
            Self.run(&drive, 2, fire)
            let left = drive.car.armament.weapons[0].ammunition
            #expect(drive.shotsFired >= 19 && (unlimited ? left == 2000 : left < 2000))
        }
    }

    /// One bullet of 25 into the other car's armour.
    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func theDifficultyChangesWhatThePlayersShotsDo() throws {
        let ground = try DrivingTests.ground()
        var done: [PlayOptions.Difficulty: Int] = [:]
        for difficulty in PlayOptions.Difficulty.allCases {
            var drive = Drive(try Self.car([try Self.gun()]), others: [try Self.car(z: 2020)], on: ground)
            drive.apply(PlayOptions(difficulty: difficulty))
            var fire = Controls()
            fire.fire = true
            Self.run(&drive, 3 * Drive.step, fire)
            Self.run(&drive, 1)
            done[difficulty] = Self.lost(drive.otherCars[0])
        }
        print("measured: one bullet does \(done)")
        #expect(done == [.wimp: 50, .champion: 25, .badass: 18])
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func unlimitedArmourLetsNothingThrough() throws {
        let ground = try DrivingTests.ground()
        let dropper = try WeaponDefinition(try TestData.files().read("gfirdrop.gdf"))
        for armoured in [false, true] {
            var drive = Drive(try Self.car([FittedWeapon(dropper, row: 0, aim: .back, mount: Self.place(0, 0.4, -2.5))]), on: ground)
            drive.apply(PlayOptions(switches: armoured ? .armour : []))
            var fire = Controls()
            fire.fire = true
            Self.run(&drive, 1, fire)
            Self.run(&drive, 3)
            drive.reverse()
            Self.run(&drive, 3, Controls(throttle: 0.5, steering: 0))
            #expect(armoured ? Self.lost(drive.car) == 0 : Self.lost(drive.car) > 0)
        }
    }

    @Test func unlimitedChassisReinforcementTakesCollisions() throws {
        for reinforced in [false, true] {
            var drive = Drive(try CollisionTests.sceneCar(at: 1900), others: [try CollisionTests.sceneCar(at: 2000)], on: try DrivingTests.ground())
            drive.apply(PlayOptions(switches: reinforced ? .chassis : []))
            _ = try CollisionTests.crash(&drive, from: 25)
            #expect(reinforced ? Self.lost(drive.car) == 0 : Self.lost(drive.car) > 0)
            // The other car is hurt all the same.
            #expect(Self.lost(drive.otherCars[0]) > 0)
        }
    }
}
