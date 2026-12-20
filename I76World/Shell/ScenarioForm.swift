import I76Formats

/// The Nitro Pack's Scenario Driver Entry Form, picture 20 of `database.tvf`, as `nitshell.dll` draws it (0x100191c0)
/// and works it (0x10019750, hot areas from the table at 0x10043438). Everything it writes comes from the game's own
/// files: the drivers and missions from `scenario.dat`, the cars from their `.vcf` files. Claude/Docs/NITRO.md.
public struct ScenarioForm: Sendable {
    /// A car the form can offer: one variant of one of the shell's numbered cars (`NitroCars`).
    public struct Car: Sendable, Equatable {
        public let number: Int
        public let variant: Int
        /// The car's file without ".vcf", such as "vgoon1".
        public let file: String
        /// MAKE / MODEL: the name of the car's body (`.vdf`).
        public let make: String
        /// VARIANT: the name in the `.vcf`.
        public let name: String
        public let weapons: [String]
        public let parts: [String]

        public init(number: Int, variant: Int, file: String, make: String, name: String, weapons: [String], parts: [String]) {
            (self.number, self.variant, self.file, self.make, self.name, self.weapons, self.parts) = (number, variant, file, make, name, weapons, parts)
        }

        /// Reads a car of the game's files; nil if it has no such file.
        public static func read(_ number: Int, variant: Int, garage: PartsBook) -> Car? {
            guard let file = NitroCars.file(number, variant: variant), garage.files.contains(file),
                  let configuration = try? CarConfiguration(garage.files.read(file)),
                  let body = try? CarBody(garage.files.read(configuration.body)) else { return nil }
            func code(_ prefix: String, _ number: Int) -> String { prefix + (number < 10 ? "0" : "") + String(number) }
            let weapons = configuration.weapons.sorted { $0.key < $1.key }.map { garage.label($0.value) }
            let parts = [garage.label(code("eng", configuration.engine)), garage.label(code("sus", configuration.suspension)),
                         garage.label(code("bra", configuration.brakes))] + configuration.specials.filter { $0 > 0 }.map { garage.label(code("spc", $0)) }
            return Car(number: number, variant: variant, file: String(file.dropLast(4)), make: body.name, name: configuration.name,
                       weapons: weapons, parts: parts)
        }

        /// Every car of the shell's table that the game's files have, by number, its variants in order.
        public static func all(garage: PartsBook) -> [Int: [Car]] {
            var cars: [Int: [Car]] = [:]
            for number in NitroCars.numbers {
                let variants = (1...9).compactMap { read(number, variant: $0, garage: garage) }
                if !variants.isEmpty { cars[number] = variants }
            }
            return cars
        }
    }

    /// What the form is drawn with: picture 20, the marks of set 28 (frame 5 is the mark of a won mission) and the
    /// lettering of the lists (61, the original's 68).
    public struct Art: Sendable {
        public let picture: ShellPicture
        public let marks: [ShellDrawing]
        public let font: ShellFont

        public init(_ database: ShellDatabase) throws(FormatError) {
            picture = try database.picture(20)
            marks = try database.drawings(28)
            font = try database.font(61)
            guard marks.count > 5 else { throw .corrupt("database.tvf has too few marks for the scenario form") }
        }
    }

    public enum Outcome: Sendable, Equatable {
        /// ENTER AREA (0x10019ba7, message 0xc010): the mission in the car.
        case play(mission: String, car: String, title: String)
        /// CANCEL: the main menu again.
        case cancel
        /// CONFIGURE CHASSIS, which this version does not have yet.
        case notHere(String)
    }

    public let art: Art
    public let scenarios: Scenarios
    public let won: Set<String>
    public let lastIsOpen: Bool
    public let cars: [Int: [Car]]
    public private(set) var driver: Int
    /// The mission chosen in the list ([0x10136524]); the first when the form opens (0x100190e6).
    public private(set) var mission = 0
    /// The first mission shown in the list ([0x101365d8]).
    public private(set) var first = 0
    public private(set) var car: Car?

    // Where things are on the 640 x 480 form (0x100191c0, 0x1001abd0, 0x10019cc1).
    static let rowHeight = 17, missionRows = 6, carRows = 5
    static let characterAt = (x: 12, y: 45), driverAt = (x: 288, y: 58), chosenAt = (x: 35, y: 109)
    static let missionsAt = (x: 35, y: 149), markAt = 15, carsAt = (x: 10, y: 306)
    static let weaponsAt = (x: 470, y: 58), partsAt = (x: 470, y: 177), makeAt = (x: 333, y: 399), variantAt = (x: 295, y: 421)

    /// The hot areas (id, left, right, top, bottom) of the table at 0x10043438.
    enum Area: Int, CaseIterable {
        case nextDriver, missions, up, down, carList, nextMake, nextVariant, chassis, enter, cancel
        var box: (left: Int, right: Int, top: Int, bottom: Int) {
            switch self {
            case .nextDriver: (200, 215, 44, 58)
            case .missions: (31, 216, 150, 270)
            case .up: (9, 27, 128, 144)
            case .down: (9, 27, 250, 268)
            case .carList: (9, 216, 306, 390)
            case .nextMake: (610, 621, 400, 415)
            case .nextVariant: (437, 449, 419, 434)
            case .chassis: (456, 616, 422, 435)
            case .enter: (229, 369, 453, 471)
            case .cancel: (489, 630, 453, 471)
            }
        }
        static func at(_ x: Int, _ y: Int) -> Area? {
            allCases.first { let b = $0.box; return x >= b.left && x <= b.right && y >= b.top && y <= b.bottom }
        }
    }

    public init(art: Art, scenarios: Scenarios, won: Set<String>, cars: [Int: [Car]], driver: Int) {
        self.art = art
        self.scenarios = scenarios
        self.won = won
        self.cars = cars
        lastIsOpen = scenarios.lastIsOpen(won: won)
        self.driver = min(max(driver, 0), scenarios.drivers.count - 1)
        chooseMission(0)
    }

    var missions: [Scenarios.Mission] { scenarios.drivers[driver].missions }

    public func isWon(_ mission: Scenarios.Mission) -> Bool { mission.won || won.contains(mission.mission) }

    /// The recommended cars of the chosen mission that the game's files have.
    public var recommended: [Car] {
        guard missions.indices.contains(mission) else { return [] }
        return missions[mission].cars.compactMap { choice in cars[choice.number]?.first { $0.variant == choice.variant } }
    }

    private mutating func chooseMission(_ index: Int) {
        guard missions.indices.contains(index) else { return }
        mission = index
        car = recommended.first
    }

    public mutating func click(x: Int, y: Int) -> Outcome? {
        guard let area = Area.at(x, y) else { return nil }
        switch area {
        case .nextDriver:
            // The next driver, the last only once it is open.
            let count = scenarios.drivers.count - (lastIsOpen ? 0 : 1)
            driver = count > 0 ? (driver + 1) % count : 0
            first = 0
            chooseMission(0)
        case .missions:
            let row = (y - 151) / ScenarioForm.rowHeight
            guard row >= 0, row < ScenarioForm.missionRows else { return nil }
            chooseMission(first + row)
        case .up: first = max(0, first - 1)
        case .down: first = min(max(0, missions.count - ScenarioForm.missionRows), first + 1)
        case .carList:
            let row = (y - ScenarioForm.carsAt.y) / ScenarioForm.rowHeight, offered = recommended
            if offered.indices.contains(row) { car = offered[row] }
        case .nextMake:
            let numbers = cars.keys.sorted()
            guard !numbers.isEmpty else { return nil }
            let next = car.flatMap { numbers.firstIndex(of: $0.number) }.map { (numbers.index(after: $0)) % numbers.count } ?? 0
            car = cars[numbers[next]]?.first
        case .nextVariant:
            guard let car, let variants = cars[car.number], let at = variants.firstIndex(of: car) else { return nil }
            self.car = variants[(at + 1) % variants.count]
        case .chassis: return .notHere("CONFIGURE CHASSIS")
        case .enter:
            guard missions.indices.contains(mission), let car else { return nil }
            let chosen = missions[mission]
            return .play(mission: chosen.mission, car: car.file, title: "\(scenarios.drivers[driver].name) – \(chosen.title)")
        case .cancel: return .cancel
        }
        return nil
    }

    public func draw() -> ShellCanvas {
        var canvas = ShellCanvas(art.picture)
        let font = art.font, name = scenarios.drivers[driver].name
        canvas.write(name, font: font, x: ScenarioForm.characterAt.x, y: ScenarioForm.characterAt.y)
        canvas.write(name, font: font, x: ScenarioForm.driverAt.x, y: ScenarioForm.driverAt.y)
        if missions.indices.contains(mission) {
            canvas.write(missions[mission].title, font: font, x: ScenarioForm.chosenAt.x, y: ScenarioForm.chosenAt.y)
        }
        for (row, index) in (first..<min(missions.count, first + ScenarioForm.missionRows)).enumerated() {
            let y = ScenarioForm.missionsAt.y + row * ScenarioForm.rowHeight
            if isWon(missions[index]) { canvas.draw(art.marks[5], x: ScenarioForm.markAt, y: y) }
            canvas.write(missions[index].title, font: font, x: ScenarioForm.missionsAt.x, y: y)
        }
        for (row, offered) in recommended.prefix(ScenarioForm.carRows).enumerated() {
            canvas.write(offered.make, font: font, x: ScenarioForm.carsAt.x, y: ScenarioForm.carsAt.y + row * ScenarioForm.rowHeight)
        }
        if let car {
            for (row, weapon) in car.weapons.enumerated() {
                canvas.write(weapon, font: font, x: ScenarioForm.weaponsAt.x, y: ScenarioForm.weaponsAt.y + row * ScenarioForm.rowHeight)
            }
            for (row, part) in car.parts.enumerated() {
                canvas.write(part, font: font, x: ScenarioForm.partsAt.x, y: ScenarioForm.partsAt.y + row * ScenarioForm.rowHeight)
            }
            canvas.write(car.make, font: font, x: ScenarioForm.makeAt.x, y: ScenarioForm.makeAt.y)
            canvas.write(car.name, font: font, x: ScenarioForm.variantAt.x, y: ScenarioForm.variantAt.y)
        }
        return canvas
    }
}
