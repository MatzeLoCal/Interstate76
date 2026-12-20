import I76Formats

/// A part that Skeeter can take off a wrecked car, keep in his van, repair and fit to the player's car: an item of the
/// original's shell. It is named as the game names it in the field salvage (`i76.exe` 0x4b10e0, 0x4b16e0).
public struct CarPart: Codable, Sendable, Hashable {
    public enum Kind: Int, Codable, Sendable, CaseIterable {
        // The order of the salvage table (0x4ffc28).
        case wheel, weapon, engine, suspension, brakes, special
    }

    /// "wauto_0b.wdf" (a wheel of the second kind), "gmlight.gdf", "eng02", "sus01", "bra03" or "spc05".
    public var name: String
    /// The points it has left, counted as on a car that is not the player's. Nil when it is whole.
    public var condition: Int?

    public init(_ name: String, condition: Int? = nil) {
        self.name = name.lowercased()
        self.condition = condition
    }

    /// What it is, from its name as at 0x4b16e0. Nil for names the game does not know.
    public var kind: Kind? { CarPart.kind(of: name) }
    public var isWhole: Bool { condition == nil }

    static func kind(of name: String) -> Kind? {
        if name.hasSuffix(".wdf") { return .wheel }
        if name.hasSuffix(".gdf") { return .weapon }
        guard !name.contains(".") else { return nil }
        if name.hasPrefix("eng") { return .engine }
        if name.hasPrefix("sus") { return .suspension }
        if name.hasPrefix("bra") { return .brakes }
        if name.hasPrefix("spc") { return .special }
        return nil
    }

    /// The number in "eng02", "sus01", "bra03" or "spc05": 2, 1, 3, 5.
    public var number: Int? { kind.flatMap { [.engine, .suspension, .brakes, .special].contains($0) ? Int(name.dropFirst(3)) : nil } }

    /// For a wheel: "a" to "d", the letter in its name that says which kind it is.
    public var wheelKind: Character? { kind == .wheel && name.count > 7 ? name[name.index(name.startIndex, offsetBy: 7)] : nil }

    static func points(_ health: Condition.Health, of stock: Int) -> Int? {
        health.left >= health.new ? nil : health.points(of: stock)
    }
}

/// Which parts a car is built from, by the names of `CarPart`: what Skeeter finds on it when it is wrecked.
public struct CarFit: Sendable, Equatable {
    public var engine = "eng01"
    public var suspension = "sus01"
    public var brakes = "bra01"
    /// The six places of `CarSpec.wheels`, by the car's own .WDF file.
    public var wheels: [String?] = Array(repeating: nil, count: 6)
    /// The .GDF file of each weapon, by its mount.
    public var weapons: [Int: String] = [:]
    public var specials: [Int] = []

    public init() {}

    public init(_ configuration: CarConfiguration, catalogue: PartsCatalogue) {
        func name(_ prefix: String, _ number: Int) -> String { prefix + (number < 9 ? "0" : "") + String(number + 1) }
        engine = name("eng", catalogue.component(ofEngine: configuration.engine) ?? configuration.engine)
        suspension = name("sus", configuration.suspension)
        brakes = name("bra", configuration.brakes)
        wheels = (0..<6).map { configuration.wheels.indices.contains($0 / 2) ? configuration.wheels[$0 / 2]?.lowercased() : nil }
        weapons = configuration.weapons
        specials = configuration.specials
    }
}

/// What Skeeter takes from the field: the parts of wrecked cars, held back by the trip, and the parts each mission
/// leaves for him. The rules are in Claude/Docs/FLOW.md, "Salvage".
public enum Salvage {
    /// What the game puts in the field salvage when a car that is not the player's is wrecked (0x4b1610): every part
    /// with points left, wheels first, then the engine, suspension, brakes, weapons and specials.
    public static func parts(of car: Car, fit: CarFit) -> [CarPart] {
        var found: [CarPart] = []
        let condition = car.condition, toughness = car.spec.toughness
        for (i, tyre) in condition.tyres.enumerated() {
            guard let tyre, tyre.left > 0, let file = fit.wheels.indices.contains(i) ? fit.wheels[i] : nil, let wheel = car.spec.wheels[i] else { continue }
            found.append(CarPart(file, condition: CarPart.points(tyre, of: wheel.health)))
        }
        for (name, health, stock) in [(fit.engine, condition.engine, toughness.engine), (fit.suspension, condition.suspension, toughness.suspension),
                                      (fit.brakes, condition.brakes, toughness.brakes)] where health.left > 0 {
            found.append(CarPart(name, condition: CarPart.points(health, of: stock)))
        }
        for weapon in car.armament.weapons {
            guard let file = weapon.fitted.file, weapon.health.left > 0 else { continue }
            found.append(CarPart(file, condition: weapon.definition.health == .max ? nil : CarPart.points(weapon.health, of: weapon.definition.health)))
        }
        for special in fit.specials { found.append(CarPart("spc" + (special < 10 ? "0" : "") + String(special))) }
        return found
    }

    /// The parts a mission leaves for Skeeter whatever happens (`t01.fsi` and so on, read at 0x4b1a20): one name a line,
    /// whatever follows a space is not read, lines starting with # are left out. They are whole.
    public static func missionParts(_ text: [UInt8]) -> [CarPart] {
        String(gameText: text).split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let name = line.prefix { !$0.isWhitespace }
            return name.isEmpty ? nil : CarPart(String(name))
        }
    }

    /// The field salvage of a won mission of the trip, as the game writes it for the shell (0x4b16e0, 0x4b1b90).
    /// - Parameters:
    ///   - found: the parts of the cars that were wrecked, in that order, then those of the mission.
    ///   - scene: the mission, 1 to 17.
    ///   - seed: for the choice of what Skeeter keeps.
    public static func field(_ found: [CarPart], scene: Int, seed: UInt32) -> [CarPart] {
        // Parts of the same name and kind are kept together, in the order they first turned up.
        var groups: [(kind: CarPart.Kind, name: String, parts: [CarPart])] = []
        for part in found {
            guard let part = allowed(part, in: scene), let kind = part.kind else { continue }
            if let i = groups.firstIndex(where: { $0.kind == kind && $0.name == part.name }) {
                groups[i].parts.append(part)
            } else { groups.append((kind, part.name, [part])) }
        }
        var chance = Chance(seed: seed), kept: [CarPart] = []
        for group in groups {
            let count: Int
            switch group.kind {
            case .wheel: count = 4
            case .special: count = 1
            default:
                let roll = chance.roll(0x8000)
                count = roll & 1 != 0 ? 3 : roll & 2 != 0 ? 1 : 2
            }
            var left = group.parts.map(Optional.some)
            for _ in 0..<min(count, left.count) {
                var i = chance.roll(left.count)
                while left[i] == nil { i = chance.roll(left.count) }
                kept.append(left[i]!)
                left[i] = nil
            }
        }
        return kept
    }

    private struct Entry {
        var name: String
        /// From which mission of the trip it may turn up.
        var scene: Int
        /// The plainest of its line, which may always turn up.
        var plain = false
    }

    /// The table at 0x4ffc28: for each kind of part, where its name is compared, and its lines from the plainest to the
    /// best. The second column of the original, for other campaigns, is left out.
    private static let table: [CarPart.Kind: (at: Int, entries: [Entry])] = [
        .wheel: (7, [Entry(name: "a", scene: 1, plain: true), Entry(name: "b", scene: 3), Entry(name: "c", scene: 7), Entry(name: "d", scene: 11)]),
        .weapon: (0, [
            Entry(name: "gmlight.gdf", scene: 1, plain: true), Entry(name: "gmmedium.gdf", scene: 3), Entry(name: "gclight.gdf", scene: 5),
            Entry(name: "gcmedium.gdf", scene: 7), Entry(name: "gmheavy.gdf", scene: 9), Entry(name: "gcheavy.gdf", scene: 12), Entry(name: "gchades.gdf", scene: 15),
            Entry(name: "tmlight.gdf", scene: 7, plain: true), Entry(name: "tmmedium.gdf", scene: 7), Entry(name: "tclight.gdf", scene: 14),
            Entry(name: "tcmedium.gdf", scene: 14), Entry(name: "tmheavy.gdf", scene: 9), Entry(name: "tcheavy.gdf", scene: 14), Entry(name: "tchades.gdf", scene: 15),
            Entry(name: "gdumb.gdf", scene: 1, plain: true), Entry(name: "gsheat.gdf", scene: 5), Entry(name: "gsradar.gdf", scene: 10), Entry(name: "gscherub.gdf", scene: 14),
            Entry(name: "tdumb.gdf", scene: 9, plain: true), Entry(name: "tsheat.gdf", scene: 9), Entry(name: "tsradar.gdf", scene: 10), Entry(name: "tscherub.gdf", scene: 14),
            Entry(name: "gflight.gdf", scene: 2, plain: true), Entry(name: "gfmedium.gdf", scene: 4), Entry(name: "gfheavy.gdf", scene: 8), Entry(name: "gfpyro.gdf", scene: 12),
            Entry(name: "tflight.gdf", scene: 14, plain: true), Entry(name: "tfmedium.gdf", scene: 14), Entry(name: "tfheavy.gdf", scene: 14), Entry(name: "tfpyro.gdf", scene: 14),
            Entry(name: "ggrenade.gdf", scene: 2, plain: true), Entry(name: "gwhiteph.gdf", scene: 6), Entry(name: "gcluster.gdf", scene: 10), Entry(name: "gezkill.gdf", scene: 13),
            Entry(name: "goilslck.gdf", scene: 1, plain: true), Entry(name: "gblox.gdf", scene: 4), Entry(name: "glandmin.gdf", scene: 9), Entry(name: "gfirdrop.gdf", scene: 13),
            Entry(name: "gceracer.gdf", scene: 16),
        ]),
        .engine: (3, [Entry(name: "01", scene: 1, plain: true), Entry(name: "02", scene: 5), Entry(name: "03", scene: 9), Entry(name: "04", scene: 13)]),
        .suspension: (3, [Entry(name: "01", scene: 1, plain: true), Entry(name: "02", scene: 4), Entry(name: "03", scene: 8), Entry(name: "04", scene: 12)]),
        .brakes: (3, [Entry(name: "01", scene: 1, plain: true), Entry(name: "02", scene: 2), Entry(name: "03", scene: 6), Entry(name: "04", scene: 10)]),
        .special: (3, [
            Entry(name: "05", scene: 1, plain: true), Entry(name: "02", scene: 3), Entry(name: "04", scene: 5), Entry(name: "07", scene: 6), Entry(name: "01", scene: 7),
            Entry(name: "06", scene: 8), Entry(name: "09", scene: 10), Entry(name: "03", scene: 11), Entry(name: "08", scene: 13),
        ]),
    ]

    /// The part as Skeeter may have it after a mission of the trip (0x4b1cb0, called with the mission's number + 1): a
    /// part that is better than the trip allows yet becomes the best of its line that it allows, the plainest at least.
    /// Wheels all become those of an ordinary car ("wauto_0"), keeping their kind. Nil for parts not in the table,
    /// which Skeeter does not take.
    public static func allowed(_ part: CarPart, in scene: Int) -> CarPart? {
        guard let kind = part.kind, let (at, entries) = table[kind] else { return nil }
        var part = part
        if kind == .wheel { part.name = "wauto_0" + part.name.dropFirst(min(7, part.name.count)) }
        let name = Array(part.name.utf8)
        guard name.count >= at, let found = entries.firstIndex(where: { name.dropFirst(at).starts(with: $0.name.utf8) }) else { return nil }
        var i = found
        while i > 0, !entries[i].plain, scene + 1 < entries[i].scene { i -= 1 }
        if i != found {
            // A weapon's name is copied whole; the others have their number or letter written over.
            let better = Array(entries[i].name.utf8)
            part.name = at == 0 ? entries[i].name : String(decoding: name[0..<at] + better + name.dropFirst(at + better.count), as: UTF8.self)
        }
        return part
    }
}
