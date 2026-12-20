import Foundation
import I76Formats

/// The story: seventeen missions played in order, with the player's car going on from one to the next, and Skeeter
/// following with his van. The rules are in Claude/Docs/FLOW.md.
public struct Trip: Codable, Sendable, Equatable {
    public static let lastScene = 17
    /// The car a new trip starts with: "Stock (Orange)" (`i76shell.dll` 0x10016b50). The missions themselves name Jade's car.
    public static let firstCar = "vppt01"
    /// The name under which the trip's car is handed to the game, as the shell names it (`addon\vehscn.vcf`).
    public static let carFile = "vehscn"

    /// The mission that is played next, 1 to 17; 18 once the last one is won.
    public private(set) var scene: Int
    /// The .VCF file the player's car is built on, without its extension.
    public private(set) var car: String
    /// The player's car with its parts. Nil until `prepare(_:)`, which builds it as the game has it.
    public private(set) var build: TripCar?
    /// The parts in Skeeter's van.
    public private(set) var van: [CarPart] = []
    /// What Skeeter repairs during the next mission. They come back whole into the van once it is won.
    public private(set) var repairs: [CarPart] = []
    /// What Skeeter took from the field in the mission that was won last. Whatever is not taken into the van stays
    /// behind when the trip drives on.
    public private(set) var salvage: [CarPart] = []

    public init() { (scene, car) = (1, Trip.firstCar) }

    /// "T01" to "T17".
    public var mission: String { "T" + (scene < 10 ? "0" : "") + String(scene) }
    public var isOver: Bool { scene > Trip.lastScene }

    /// Builds the car if it has not been built yet.
    public mutating func prepare(_ book: PartsBook) throws {
        if build == nil { build = try TripCar(base: car, book: book) }
    }

    /// The game's files with the trip's car among them, called `carFile`. The missions are played with that car.
    public func files(_ files: GameFiles, _ book: PartsBook) throws -> GameFiles {
        guard let build else { return files }
        return files.adding([Trip.carFile + ".vcf": try build.configuration(book)])
    }

    /// The mission is won.
    /// - The car goes on as it is now. After T04 the original keeps what the car had before it (0x404151 writes no
    ///   state file then).
    /// - The repairs are done.
    /// - Skeeter offers what he found: the parts of the cars that were wrecked and those the mission leaves for him,
    ///   held back by the trip and thinned out (`Salvage.field`). Nothing after T04, and nothing after T12, where the
    ///   original writes no salvage (0x5dd2f0).
    /// - Parameters:
    ///   - found: `Drive.salvage`.
    ///   - missionParts: what the mission's .FSI file names (`Salvage.missionParts`).
    ///   - seed: for the choice of what Skeeter keeps.
    ///   - salvages: false with No Salv. Manag., where `i76.exe` writes no field salvage (0x4b1a20).
    public mutating func won(with car: Car, found: [CarPart] = [], missionParts: [CarPart] = [], seed: UInt32 = 1, salvages: Bool = true) {
        guard !isOver else { return }
        if scene != 4 { build?.update(from: car) }
        van += repairs.map { CarPart($0.name) }
        repairs = []
        salvage = !salvages || scene == 4 || scene == 12 ? [] : Salvage.field(found + missionParts, scene: scene, seed: seed)
        scene += 1
    }

    /// The car with which the trip's car of this scene begins without salvage management: "vppt01" to "vppt17".
    public var sceneCar: String { "vppt" + (scene < 10 ? "0" : "") + String(min(scene, Trip.lastScene)) }

    /// With No Salv. Manag. every mission begins in a new car of its own: NEXT MISSION copies `vpptNN.vcf` to
    /// `addon\vehscn.vcf` and clears the car's state (0x10024760, also when such a bookmark is loaded, 0x1001346a).
    /// The van and the repairs stay as they are; nobody can get at them.
    public mutating func beginAfresh() {
        car = sceneCar
        build = nil
        salvage = []
    }

    // MARK: Between missions

    /// Takes a part of the field salvage into the van.
    public mutating func take(salvage i: Int) {
        guard salvage.indices.contains(i) else { return }
        van.append(salvage.remove(at: i))
    }

    /// Puts a part of the van back into the field salvage ("Click to move parts to/from inventory").
    public mutating func leave(van i: Int) {
        guard van.indices.contains(i) else { return }
        salvage.append(van.remove(at: i))
    }

    /// Shares the car's plating out as the DEFENSE panel left it.
    public mutating func arrange(_ defense: Defense) { build?.defense = defense }

    /// Leaves what is left of the field salvage behind ("anything still in 'Field Salvage' gotta be left behind").
    public mutating func driveOn() { salvage = [] }

    /// Fits a part from the van; the part it replaces goes into the van.
    /// - Returns: false if it does not fit there.
    @discardableResult
    public mutating func fit(van i: Int, to slot: TripCar.Slot, _ book: PartsBook) -> Bool {
        guard van.indices.contains(i), var build, let mounts = try? book.mounts(of: car), book.fits(van[i], slot, on: mounts) else { return false }
        if case .tyre(let place) = slot, !build.tyres.indices.contains(place) || build.tyres[place] == nil { return false }
        if case .weapon(let number) = slot, !mounts.contains(where: { $0.number == number }) { return false }
        let old = build[slot]
        build[slot] = van.remove(at: i)
        if let old { van.append(old) }
        self.build = build
        return true
    }

    /// Takes a weapon or a special off the car into the van. Engine, suspension, brakes and tyres can only be
    /// replaced.
    @discardableResult
    public mutating func takeOff(_ slot: TripCar.Slot) -> Bool {
        guard var build, let part = build[slot] else { return false }
        switch slot {
        case .weapon, .special: build[slot] = nil
        default: return false
        }
        van.append(part)
        self.build = build
        return true
    }

    /// How much of Skeeter's time the repairs take.
    public func repairTime(_ book: PartsBook) -> Int { repairs.reduce(0) { $0 + (book.repairCost($1) ?? 0) } }

    /// Leaves a part of the van with Skeeter to be repaired during the next mission.
    /// - Returns: false if it is whole, or if he has no time left for it (0x1000ab10).
    @discardableResult
    public mutating func repair(van i: Int, _ book: PartsBook) -> Bool {
        guard van.indices.contains(i), let cost = book.repairCost(van[i]), repairTime(book) + cost <= PartsBook.repairTime else { return false }
        repairs.append(van.remove(at: i))
        return true
    }

    /// Takes a part back from repair into the van.
    public mutating func unrepair(_ i: Int) {
        guard repairs.indices.contains(i) else { return }
        van.append(repairs.remove(at: i))
    }

    // MARK: Kept as JSON

    private enum CodingKeys: String, CodingKey { case scene, car, build, van, repairs, salvage }

    /// Trips kept by an earlier version, without van and salvage, are read with an empty van and the car whole.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        scene = try values.decode(Int.self, forKey: .scene)
        car = try values.decode(String.self, forKey: .car)
        build = try values.decodeIfPresent(TripCar.self, forKey: .build)
        van = try values.decodeIfPresent([CarPart].self, forKey: .van) ?? []
        repairs = try values.decodeIfPresent([CarPart].self, forKey: .repairs) ?? []
        salvage = try values.decodeIfPresent([CarPart].self, forKey: .salvage) ?? []
    }
}
