import Foundation
import I76Formats
import I76World
import Testing

/// Field salvage, Skeeter's van, repairs and fitting parts by the original's rules (Claude/Docs/FLOW.md).
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct SalvageTests {
    /// 0x4b1cb0 with the table at 0x4ffc28: a part better than the trip allows becomes the best of its line that it
    /// allows, the plainest at least; parts not in the table are not taken.
    @Test func theTripHoldsBackWhatIsFound() {
        func allowed(_ name: String, _ scene: Int) -> String? { Salvage.allowed(CarPart(name, condition: 7), in: scene)?.name }
        #expect(allowed("gcheavy.gdf", 1) == "gmlight.gdf")
        // gmheavy stands below gcheavy in the table.
        #expect(allowed("gcheavy.gdf", 10) == "gmheavy.gdf")
        #expect(allowed("gcheavy.gdf", 11) == "gcheavy.gdf")
        #expect(allowed("GCHADES.GDF", 13) == "gcheavy.gdf")
        // The plainest of a line is always allowed, even a turret in the first mission.
        #expect(allowed("tmlight.gdf", 1) == "tmlight.gdf")
        #expect(allowed("tfpyro.gdf", 1) == "tflight.gdf")
        // Every wheel becomes that of an ordinary car of its kind.
        #expect(allowed("wctnk_1d.wdf", 1) == "wauto_0a.wdf")
        #expect(allowed("wctnk_1d.wdf", 6) == "wauto_0c.wdf")
        #expect(allowed("wauto_1b.wdf", 2) == "wauto_0b.wdf")
        #expect(allowed("eng04", 4) == "eng02")
        #expect(allowed("bra02", 1) == "bra02")
        #expect(allowed("spc08", 1) == "spc05")
        #expect(allowed("spc03", 10) == "spc03")
        // Not in the table: T10 and T15 name "gheat.gdf", which the game drops.
        #expect(allowed("gheat.gdf", 9) == nil && allowed("spc10", 17) == nil && allowed("gpistol.gdf", 17) == nil && allowed("gceracer.gdf", 17) == "gceracer.gdf")
        #expect(Salvage.allowed(CarPart("eng03", condition: 7), in: 1)?.condition == 7)
    }

    /// 0x4b1b90: four of each wheel, one of each special, and one to three of the others, picked at random.
    @Test func skeeterKeepsSomeOfEach() {
        let found = Array(repeating: CarPart("wauto_1a.wdf", condition: 50), count: 6) + Array(repeating: CarPart("spc05"), count: 3)
            + (1...6).map { CarPart("gmlight.gdf", condition: $0) } + [CarPart("eng01", condition: 3), CarPart("gheat.gdf")]
        var counts: Set<Int> = []
        for seed in UInt32(1)...40 {
            let kept = Salvage.field(found, scene: 1, seed: seed)
            #expect(kept.filter { $0.name == "wauto_0a.wdf" }.count == 4 && kept.filter { $0.name == "spc05" }.count == 1)
            #expect(kept.filter { $0.name == "eng01" }.count == 1 && !kept.contains { $0.name == "gheat.gdf" })
            let guns = kept.filter { $0.name == "gmlight.gdf" }
            counts.insert(guns.count)
            // Each one once at most.
            #expect(Set(guns.compactMap(\.condition)).count == guns.count)
            // In the order the parts first turned up.
            #expect(kept.map(\.name).uniqued() == ["wauto_0a.wdf", "spc05", "gmlight.gdf", "eng01"])
            #expect(Salvage.field(found, scene: 1, seed: seed) == kept)
        }
        #expect(counts == [1, 2, 3])
    }

    /// 0x4b1a20: what each mission leaves for Skeeter.
    @Test func missionsLeavePartsBehind() throws {
        let files = try TestData.files()
        let t01 = Salvage.missionParts(try files.read("t01.fsi"))
        print("measured: t01.fsi \(t01.map(\.name))")
        #expect(t01.allSatisfy(\.isWhole) && t01.allSatisfy { $0.kind != nil })
        #expect(t01.filter { $0.kind == .wheel }.count == 4 && t01.contains { $0.name == "eng01" })
        #expect(Salvage.missionParts(Array("# a note\r\ngmlight.gdf  whatever\r\n\r\n  \r\neng02\r\n".utf8)).map(\.name) == ["gmlight.gdf", "eng02"])
        let names = files.names.filter { $0.hasSuffix(".fsi") }.sorted()
        #expect(names.count == 13 && !names.contains("t04.fsi") && !names.contains("t12.fsi"))
    }

    /// 0x4b1610: a wrecked car that is not the player's leaves its parts as the fight left them; the player's car leaves
    /// nothing.
    @Test func aWreckLeavesItsParts() throws {
        let files = try TestData.files()
        var drive = try #require(Drive(try MissionScene("T01", files: files), isTold: false))
        let other = try #require(drive.otherCars.firstIndex { $0.armament.weapons.contains { $0.fitted.file != nil } }) + 1
        drive.hit(car: other, with: Blow(.blast, 150, at: SIMD3(0, 0, 1)))
        let before = drive.otherCars[other - 1]
        drive.blowUp(car: other)
        drive.blowUp(car: 0)
        let found = drive.salvage
        print("measured: car \(other) of T01 leaves \(found.map { "\($0.name) \($0.condition.map(String.init) ?? "whole")" })")
        #expect(found.contains { $0.kind == .engine } && found.contains { $0.kind == .suspension } && found.contains { $0.kind == .brakes })
        #expect(found.filter { $0.kind == .weapon }.count == before.armament.weapons.filter { $0.fitted.file != nil && $0.health.left > 0 }.count)
        #expect(found.filter { $0.kind == .wheel }.count == before.condition.tyres.compactMap(\.self).filter { $0.left > 0 }.count)
        #expect(found.allSatisfy { $0.kind != nil })
        // Blowing up breaks the parts, but they were taken before.
        #expect(drive.otherCars[other - 1].condition.engine.left == 0)
        let engine = try #require(found.first { $0.kind == .engine })
        #expect(engine.condition.map { $0 > 0 } ?? true)
    }

    /// 0x10007720 and 0x1000ab10: Skeeter has 32 units of time; a part takes its kind's cost once, twice or three
    /// times as it is less than two thirds or less than a third whole. Whole parts are not repaired.
    @Test func repairsTakeSkeetersTime() throws {
        let files = try TestData.files(), book = try PartsBook(files: files)
        let engine = try #require(book.whole("eng01"))
        #expect(engine == 300 && book.whole("bra01") == 150 && book.whole("sus01") == 200 && book.whole("wauto_0a.wdf") == 100)
        #expect(book.repairCost(CarPart("eng01")) == nil)
        #expect(book.repairCost(CarPart("eng01", condition: 250)) == 4)
        #expect(book.repairCost(CarPart("eng01", condition: 150)) == 8)
        #expect(book.repairCost(CarPart("eng01", condition: 50)) == 12)
        #expect(book.repairCost(CarPart("sus02", condition: 10)) == 9)
        #expect(book.repairCost(CarPart("bra03", condition: 149)) == 2)
        #expect(book.repairCost(CarPart("wauto_0c.wdf", condition: 1)) == 3)
        #expect(book.repairCost(CarPart("gmlight.gdf", condition: 1)) == 6)
        #expect(book.label("eng02").contains("305ci") && book.label("spc02") == "NitrousOxide" && book.label("wauto_0d.wdf").contains("16in"))

        var trip = Trip()
        let car = try #require(Drive(try TripTests.scene(&trip, files).0, isTold: false)).car
        // One of each, so that Skeeter keeps them all.
        trip.won(with: car, missionParts: [CarPart("eng01", condition: 50), CarPart("sus01", condition: 10), CarPart("bra01", condition: 10),
                                           CarPart("gmlight.gdf", condition: 1), CarPart("bra02")], seed: 3)
        while !trip.salvage.isEmpty { trip.take(salvage: 0) }
        #expect(trip.van.count == 5)
        // Damaged engine 12, suspension 9, brakes 6: 27. The gun would take 6 more.
        for name in ["eng01", "sus01", "bra01"] { #expect(trip.repair(van: try #require(trip.van.firstIndex { $0.name == name }), book)) }
        #expect(trip.repairTime(book) == 27)
        #expect(!trip.repair(van: try #require(trip.van.firstIndex { $0.name == "gmlight.gdf" }), book))
        #expect(!trip.repair(van: try #require(trip.van.firstIndex { $0.name == "bra02" }), book))
        // The brakes go back; now the gun fits in.
        trip.unrepair(2)
        #expect(trip.repair(van: try #require(trip.van.firstIndex { $0.name == "gmlight.gdf" }), book) && trip.repairTime(book) == 27)
        // Done once the next mission is won: whole, in the van.
        let waiting = trip.repairs.map(\.name)
        trip.won(with: car)
        #expect(trip.repairs.isEmpty && waiting.allSatisfy { name in trip.van.contains { $0.name == name && $0.isWhole } })
    }

    /// The Build and Repair Form: parts from the van go where they fit, what they replace goes into the van, and the
    /// game drives the car built from them.
    @Test func partsFromTheVanAreFitted() throws {
        let files = try TestData.files()
        var trip = Trip()
        let (first, book) = try TripTests.scene(&trip, files)
        let mounts = try book.mounts(of: trip.car)
        print("measured: vppt01 mounts \(mounts.map { "\($0.number) \($0.kind) \($0.direction)" })")
        let dropper = try #require(mounts.first { $0.kind == .dropper }), top = try #require(mounts.first { $0.kind != .dropper })
        // In T08 the trip allows all of these.
        let unhurt = try #require(Drive(first, isTold: false)).car
        for _ in 1...7 { trip.won(with: unhurt); trip.driveOn() }
        trip.won(with: unhurt, missionParts: [CarPart("eng02", condition: 120), CarPart("wauto_0c.wdf"), CarPart("gblox.gdf"), CarPart("gmmedium.gdf", condition: 20),
                                              CarPart("spc02")])
        #expect(trip.salvage.count == 5)
        while !trip.salvage.isEmpty { trip.take(salvage: 0) }
        func van(_ name: String) throws -> Int { try #require(trip.van.firstIndex { $0.name == name }) }

        #expect(!trip.fit(van: try van("eng02"), to: .brakes, book))
        #expect(!trip.fit(van: try van("gblox.gdf"), to: .weapon(top.number), book))
        #expect(!trip.fit(van: try van("gmmedium.gdf"), to: .weapon(dropper.number), book))
        #expect(trip.fit(van: try van("eng02"), to: .engine, book))
        #expect(trip.build?.engine == CarPart("eng02", condition: 120) && trip.van.contains(CarPart("eng01")))
        #expect(trip.fit(van: try van("wauto_0c.wdf"), to: .tyre(0), book))
        #expect(trip.fit(van: try van("gblox.gdf"), to: .weapon(dropper.number), book))
        #expect(trip.fit(van: try van("gmmedium.gdf"), to: .weapon(top.number), book))
        #expect(trip.fit(van: try van("spc02"), to: .special(1), book))
        #expect(!trip.takeOff(.engine) && trip.takeOff(.special(0)) && trip.van.contains(CarPart("spc05")))

        let made = try CarConfiguration(try trip.files(files, book).read("vehscn.vcf"))
        #expect(made.engine == 1 && made.wheels[0]?.hasSuffix("c.wdf") == true && made.wheels[0]?.hasPrefix("wauto_1") == true && made.specials == [2])
        #expect(made.weapons[dropper.number] == "gblox.gdf" && made.weapons[top.number] == "gmmedium.gdf")

        // Driven with those parts, as damaged as they are.
        let scene = try MissionScene(trip.mission, files: try trip.files(files, book), car: Trip.carFile)
        var drive = try #require(Drive(scene, isTold: false))
        drive.carry(try #require(trip.build))
        let car = drive.car, catalogue = book.catalogue
        #expect(car.spec.toughness.engine == catalogue.engines[1].health && car.condition.engine.share < 0.5)
        #expect(car.armament.weapons.contains { $0.fitted.file == "gblox.gdf" && $0.fitted.mountNumber == dropper.number })
        let medium = try #require(car.armament.weapons.first { $0.fitted.file == "gmmedium.gdf" })
        #expect(medium.health.share < 1)
        #expect(car.extras.slots.map(\.special) == [.nitrous])
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
