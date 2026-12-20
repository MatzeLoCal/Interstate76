import Foundation
import I76Formats
import I76World
import Testing

/// The original's screens between missions, from DATABASE.MW2 (Claude/Docs/SHELL.md).
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct ShellTests {
    static func database() throws -> ShellDatabase { try ShellDatabase(try TestData.files().read("database.mw2")) }

    @Test func theDatabaseHoldsTheShellsScreens() throws {
        let database = try ShellTests.database()
        #expect(database.count == 83)
        let form = try database.picture(0)
        #expect(form.width == 640 && form.height == 480 && form.pixels.count == 640 * 480 && form.palette.count == 768)
        // The grey ramp the shaded lettering draws with, and white.
        #expect(Array(form.palette[3..<6]) == [189, 189, 189] && Array(form.palette[48..<51]) == [255, 255, 255])
        let smaller = try database.picture(16)
        #expect(smaller.width == 408 && smaller.height == 406)
        let engines = try database.drawings(36)
        #expect(engines.count == 4 && engines[0].width == 64 && engines[0].height == 92)
        let bar = try database.drawings(62)
        #expect(bar.count == 17 && bar[0].width == 12 && bar[0].height == 216)
        let dialogs = try database.drawings(35)
        #expect(dialogs.count == 34 && dialogs[6].width == 608 && dialogs[6].height == 288 && dialogs[11].width == 410)
        // Something of each drawing shows, and something is clear around the turned weapons.
        let droppers = try database.drawings(56)
        #expect(dialogs.allSatisfy { $0.pixels.contains { $0 != nil } } && droppers[0].pixels.contains(nil))
        let hand = try database.font(68), small = try database.font(70)
        #expect(hand.height == 15 && hand.glyphs.count == 256 && small.height == 10 && small.glyphs.count == 144)
        #expect(hand.width("A") > 0 && hand.width("AB") == hand.width("A") + hand.width("B"))
        // The signs for the car, the van and repair.
        #expect(["{", "|", "}"].allSatisfy { hand.width($0) > 0 })
    }

    /// The Field Salvage and the Build and Repair Form, clicked as a player would.
    @Test func theWorkshopWorksAsTheShell() throws {
        let files = try TestData.files()
        var trip = Trip()
        let (first, book) = try TripTests.scene(&trip, files)
        let unhurt = try #require(Drive(first, isTold: false)).car
        for _ in 1...7 { trip.won(with: unhurt); trip.driveOn() }
        trip.won(with: unhurt, missionParts: [CarPart("eng02", condition: 120), CarPart("gmmedium.gdf", condition: 20)])
        var shop = try Workshop(trip: trip, book: book, art: try ShellArt(try ShellTests.database()), strokes: [0, 0, 0])
        #expect(shop.page == .salvage && shop.trip.salvage.count == 2)
        let bare = shop.draw().pixels

        // Leaving without taking anything is asked first.
        #expect(shop.click(x: 400, y: 460) == nil)
        #expect(asks(shop, .leaveSalvage))
        _ = shop.click(x: 450, y: 255)
        #expect(shop.popup == nil && shop.page == .salvage)

        // The first row of the salvage's ENGINES goes into the van, and back from the inventory, where it is the second
        // row after the car's own engine.
        _ = shop.click(x: 60, y: 300)
        #expect(shop.trip.van.map(\.name) == ["eng02"] && shop.trip.salvage.map(\.name) == ["gmmedium.gdf"])
        #expect(shop.draw().pixels != bare)
        _ = shop.click(x: 60, y: 55)
        #expect(shop.trip.van.isEmpty && shop.trip.salvage.count == 2)
        _ = shop.click(x: 60, y: 300)
        _ = shop.click(x: 200, y: 300)
        #expect(shop.trip.van.count == 2 && shop.trip.salvage.isEmpty)
        _ = shop.click(x: 400, y: 460)
        #expect(shop.page == .build && shop.popup == nil)

        // The engine's list holds what the van has for it; the old engine goes into the van.
        _ = shop.click(x: 150, y: 45)
        var picking = false
        if case .picker(.engine) = shop.popup { picking = true }
        #expect(picking)
        // Nothing else is offered: the second row is empty, and a click there does nothing.
        _ = shop.click(x: 300, y: 225)
        #expect(shop.popup != nil && shop.trip.build?.engine.name == "eng01")
        _ = shop.click(x: 300, y: 208)
        #expect(shop.popup == nil && shop.trip.build?.engine.name == "eng02" && shop.trip.van.contains { $0.name == "eng01" })

        // Repairs: Cancel puts everything back, Done keeps it.
        let cars = shop.trip.build?.weapons.count ?? 0
        let gun = 146 + 17 * cars + 5
        _ = shop.click(x: 540, y: 250)
        _ = shop.click(x: 200, y: gun)
        #expect(shop.trip.repairs.map(\.name) == ["gmmedium.gdf"])
        _ = shop.click(x: 540, y: 366)
        #expect(shop.trip.repairs.isEmpty && shop.popup == nil)
        _ = shop.click(x: 540, y: 250)
        _ = shop.click(x: 200, y: gun)
        _ = shop.click(x: 380, y: 366)
        #expect(shop.trip.repairs.map(\.name) == ["gmmedium.gdf"] && shop.popup == nil)

        // Done drives on.
        #expect(shop.click(x: 400, y: 460) == .driveOn)
    }

    /// The DEFENSE panel and the total weight of the Build and Repair Form (i76shell.dll 0x100255a0, 0x10005cb0).
    @Test func theDefensePanelSharesThePlatingOut() throws {
        let files = try TestData.files()
        var trip = Trip()
        let (first, book) = try TripTests.scene(&trip, files)
        trip.won(with: try #require(Drive(first, isTold: false)).car)
        var shop = try Workshop(trip: trip, book: book, art: try ShellArt(try ShellTests.database()), strokes: [0, 0, 0])
        _ = shop.click(x: 400, y: 460)
        if asks(shop, .leaveSalvage) { _ = shop.click(x: 380, y: 255) }
        #expect(shop.page == .build && shop.popup == nil)
        // The plates of the player's car in the next mission: armour, then chassis, front, left, right, back.
        func plating(_ trip: Trip) throws -> [Int] {
            let scene = try MissionScene(trip.mission, files: try trip.files(files, book), car: Trip.carFile)
            let condition = try #require(Drive(scene, isTold: false)).car.condition
            return (condition.armour.prefix(4) + condition.chassis.prefix(4)).map(\.new)
        }
        let stock = try plating(shop.trip)

        // vppt01 as built: 600 on each plate. It weighs engine 200, suspension 35, brakes 12, four wheels of 10, the .45
        // 10, oil slick 46, two 30cal MGs of 32 and the FireRite rocket 94, 4800 tenths of plating, and 1320 kg of body: 3891.072.
        #expect(shop.defense == Defense(armour: [600, 600, 600, 600], chassis: [600, 600, 600, 600], spare: 0))
        #expect(shop.weight == 3891)
        let before = shop.draw().pixels

        // FRONT armour minus: a pound off the plate and the car, onto LBS. AVAILABLE. Then RIGHT armour plus, which is
        // the third side of the file.
        #expect(shop.repeats(x: 112, y: 360) && !shop.repeats(x: 130, y: 360))
        _ = shop.click(x: 112, y: 360)
        #expect(shop.defense.armour == [590, 600, 600, 600] && shop.defense.spare == 10 && shop.weight == 3890)
        #expect(shop.draw().pixels != before)
        _ = shop.click(x: 156, y: 377)
        #expect(shop.defense.armour == [590, 600, 610, 600] && shop.defense.spare == 0 && shop.weight == 3891)
        // Nothing spare is left to add; the buttons' edges are not theirs.
        _ = shop.click(x: 156, y: 377)
        _ = shop.click(x: 108, y: 360)
        #expect(shop.defense.armour == [590, 600, 610, 600] && shop.defense.spare == 0)

        // No plate goes below a 32nd of all the weight: 4800 / 32 = 150.
        for _ in 0..<50 { _ = shop.click(x: 212, y: 360) }
        #expect(shop.defense.chassis == [150, 600, 600, 600] && shop.defense.spare == 450 && shop.weight == 3846)

        // BALANCE shares all of it out again, the spare too.
        _ = shop.click(x: 215, y: 428)
        #expect(shop.defense == Defense(armour: [600, 600, 600, 600], chassis: [600, 600, 600, 600], spare: 0))

        // The car the game drives has the plating as the panel left it, and a bookmark keeps it.
        _ = shop.click(x: 258, y: 410)
        #expect(shop.defense.chassis == [600, 600, 600, 600] && shop.defense.spare == 0)
        _ = shop.click(x: 212, y: 411)
        let car = try CarConfiguration(try #require(shop.trip.build).configuration(book))
        #expect(car.armour == [600, 600, 600, 600] && car.chassis == [600, 600, 600, 590] && car.spare == 10)
        let kept = try JSONDecoder().decode(Trip.self, from: try JSONEncoder().encode(shop.trip))
        #expect(kept.build?.defense == shop.defense)
        let given = try plating(shop.trip)
        #expect(given.prefix(7) == stock.prefix(7) && given[7] < stock[7])
    }

    @Test func balanceSharesEvenlyAndGivesTheRestToTheFront() {
        var defense = Defense(armour: [600, 600, 600, 600], chassis: [600, 600, 600, 605], spare: 10)
        #expect(defense.total == 4815 && defense.least == 150)
        defense.balance()
        #expect(defense == Defense(armour: [608, 601, 601, 601], chassis: [601, 601, 601, 601], spare: 0))
        let added = defense.strengthen(.armour, side: 0)
        #expect(!added)
    }

    private func asks(_ shop: Workshop, _ question: Workshop.Question) -> Bool {
        if case .question(let asked) = shop.popup { return asked == question }
        return false
    }
}
