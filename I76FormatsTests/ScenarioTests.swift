import Foundation
import I76Formats
import I76World
import Testing

/// The Nitro Pack's campaign file and its main menu. The made-up file is this test's own; the real one is read from the
/// installed Nitro Pack and checked only for its shape.
struct ScenarioTests {
    /// Lines end in CR LF as in the game's file, a comment is passed over, and "_" in a name is a space.
    @Test func aScenarioFileIsRead() throws {
        let text = "# made up\r\nCHARACTER\tFirst_One\r\nMISSION_COUNT\t2\r\nOne,\tp01.msn,\t0,\t2,\t20-1, 07-2\r\n"
            + "Two,\tP03.MSN,\t1,\t1,\t05-2\r\nCHARACTER\tSecond\r\nMISSION_COUNT\t1\r\nThree,\tp02.msn,\t0,\t3,\t01-1, 02-3, 04-1\r\n"
        let scenarios = try Scenarios(Array(text.utf8))
        #expect(scenarios.drivers.map(\.name) == ["First One", "Second"])
        #expect(scenarios.drivers[0].missions.map(\.mission) == ["P01", "P03"])
        #expect(scenarios.drivers[0].missions.map(\.won) == [false, true])
        #expect(scenarios.drivers[0].missions[0].cars.elementsEqual([(20, 1), (7, 2)]) { $0 == $1 })
        #expect(scenarios.drivers[1].missions[0].cars.count == 3)
        // The last driver opens once the others' missions are won, in the file or in the port's own record.
        #expect(!scenarios.lastIsOpen(won: []))
        #expect(scenarios.lastIsOpen(won: ["P01"]))
    }

    @Test func carsHaveFiles() {
        #expect(NitroCars.file(20, variant: 1) == "vgoon1.vcf")
        #expect(NitroCars.file(10, variant: 2) == "vcpolic2.vcf")
        #expect(NitroCars.file(99, variant: 1) == nil)
    }

    @Test(.enabled(if: TestData.nitroFolder != nil, "needs the Nitro Pack in I76_NITRO"))
    func theNitroPackHasFourDrivers() throws {
        let files = try TestData.nitroFiles()
        let scenarios = try Scenarios(files.read("scenario.dat"))
        #expect(scenarios.drivers.map(\.missions.count) == [6, 5, 4, 4])
        let missions = scenarios.drivers.flatMap(\.missions)
        // P01 to P19, each once, all in the game's files; B01 is the training.
        #expect(Set(missions.map(\.mission)) == Set((1...19).map { String(format: "P%02d", $0) }))
        #expect(missions.allSatisfy { files.contains($0.mission.lowercased() + ".msn") })
        // Every mission has a car to drive: its driver's own car comes first and is always there.
        for mission in missions {
            let first = try #require(mission.cars.first)
            #expect(NitroCars.file(first.number, variant: first.variant).map(files.contains) == true, "\(mission.mission)")
        }
        #expect(!scenarios.lastIsOpen(won: []))
        #expect(scenarios.lastIsOpen(won: Set(scenarios.drivers.dropLast().flatMap(\.missions).map(\.mission))))
    }

    @Test(.enabled(if: TestData.nitroFolder != nil, "needs the Nitro Pack in I76_NITRO"))
    func theNitroMenuOpensTheDrivers() throws {
        let files = try TestData.nitroFiles()
        let art = try MenuArt(ShellDatabase(files.read(files.edition.shellDatabase)), edition: .nitro)
        #expect(art.words.count == 50)
        let store = TripStore(folder: FileManager.default.temporaryDirectory.appending(path: "I76ScenarioTests-\(UUID().uuidString)", directoryHint: .isDirectory))
        var menus = Menus(art: art, store: store)
        // SCENARIOS, then the second driver; "?" does nothing until the last driver is open.
        #expect(menus.click(x: 197, y: 311) == nil)
        #expect(menus.click(x: 290, y: 351) == nil)
        menus = Menus(art: art, store: store)
        _ = menus.click(x: 197, y: 311)
        guard case .scenario(1) = menus.click(x: 148, y: 351) else { Issue.record("the second driver was not chosen"); return }
        menus = Menus(art: art, store: store)
        menus.lastDriverIsOpen = true
        _ = menus.click(x: 197, y: 311)
        guard case .scenario(3) = menus.click(x: 290, y: 351) else { Issue.record("the last driver was not chosen"); return }
        menus = Menus(art: art, store: store)
        _ = menus.click(x: 197, y: 311)
        guard case .training = menus.click(x: 196, y: 379) else { Issue.record("TRAINING was not chosen"); return }
    }

    /// The form opens from a driver, takes a recommended car and a mission, and ENTER AREA plays them; the driver's arrow
    /// passes over the last driver while it is closed, and CANCEL goes back to the main menu.
    @Test(.enabled(if: TestData.nitroFolder != nil, "needs the Nitro Pack in I76_NITRO"))
    func theFormChoosesMissionAndCar() throws {
        let files = try TestData.nitroFiles()
        let database = try ShellDatabase(files.read(files.edition.shellDatabase))
        let scenarios = try Scenarios(files.read("scenario.dat"))
        let cars = ScenarioForm.Car.all(garage: try PartsBook(files: files))
        #expect(cars.values.flatMap(\.self).count > 60)
        let store = TripStore(folder: FileManager.default.temporaryDirectory.appending(path: "I76ScenarioTests-\(UUID().uuidString)", directoryHint: .isDirectory))
        var menus = Menus(art: try MenuArt(database, edition: .nitro), store: store)
        menus.scenarios = (try ScenarioForm.Art(database), scenarios, ["P01"], cars)
        _ = menus.click(x: 197, y: 311)
        #expect(menus.click(x: 88, y: 351) == nil)
        #expect(menus.page == .scenarioForm)
        let form = try #require(menus.form)
        #expect(form.isWon(form.scenarios.drivers[0].missions[0]))
        #expect(form.recommended.count == 3)
        #expect(form.car == form.recommended.first)
        // The second mission, then its last recommended car, then ENTER AREA. Its third car is one the files lack
        // (vjdread2), so the list has two.
        _ = menus.click(x: 100, y: 151 + 17 + 8)
        let offered = try #require(menus.form?.recommended)
        #expect(offered.count == 2)
        let third = try #require(offered.last)
        _ = menus.click(x: 80, y: 306 + (offered.count - 1) * 17 + 8)
        guard case .playScenario(let mission, let car, _, let driver) = menus.click(x: 299, y: 462) else {
            Issue.record("ENTER AREA did not play"); return
        }
        #expect(mission == scenarios.drivers[0].missions[1].mission)
        #expect(car == third.file)
        #expect(driver == 0)
        #expect(files.contains(car + ".vcf"))
        // The driver's arrow: 0, 1, 2, then 0 again while the last driver is closed.
        var form2 = try #require(menus.form)
        for expected in [1, 2, 0] {
            _ = form2.click(x: 207, y: 50)
            #expect(form2.driver == expected)
        }
        // The variant's arrow keeps the make; CANCEL goes back.
        let make = form2.car?.number
        _ = form2.click(x: 443, y: 426)
        #expect(form2.car?.number == make)
        _ = menus.click(x: 560, y: 462)
        #expect(menus.page == .main)
    }

    @Test func wonMissionsAreKept() throws {
        let store = TripStore(folder: FileManager.default.temporaryDirectory.appending(path: "I76ScenarioTests-\(UUID().uuidString)", directoryHint: .isDirectory))
        #expect(store.wonMissions.isEmpty)
        try store.keepWon("p03")
        try store.keepWon("P01")
        #expect(store.wonMissions == ["P01", "P03"])
    }
}
