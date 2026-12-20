import I76Formats

/// What the files say about the parts Skeeter handles: how many points a whole one has, what it is called, what
/// repairing it takes and where it can be fitted.
public struct PartsBook: Sendable {
    /// How much Skeeter can repair during one mission (`i76shell.dll` 0x10003806).
    public static let repairTime = 32

    public let files: GameFiles
    public let catalogue: PartsCatalogue

    public init(files: GameFiles) throws {
        self.files = files
        catalogue = try PartsCatalogue(components: try files.read("compnent.cdf"), engineTable: try files.read("engsnd.dat"))
    }

    public func weapon(_ name: String) -> WeaponDefinition? { try? WeaponDefinition(try files.read(name)) }

    /// The points of the part when it is whole, counted as on a car that is not the player's. Nil for unknown parts.
    public func whole(_ name: String) -> Int? {
        let part = CarPart(name)
        switch part.kind {
        case .wheel: return (try? WheelDefinition(try files.read(part.name)))?.health
        case .weapon: return weapon(part.name)?.health
        case .engine: return part.number.flatMap { catalogue.engines.indices.contains($0 - 1) ? catalogue.engines[$0 - 1].health : nil }
        case .suspension: return part.number.flatMap { catalogue.suspensions.indices.contains($0 - 1) ? catalogue.suspensions[$0 - 1].health : nil }
        case .brakes: return part.number.flatMap { catalogue.brakes.indices.contains($0 - 1) ? catalogue.brakes[$0 - 1].health : nil }
        case .special: return 1
        case nil: return nil
        }
    }

    /// What the part adds to the total weight of the Build and Repair Form (0x10005cb0): the weight its file gives, which
    /// the shell counts as pounds. Specials weigh nothing there, the shell makes them up without one (0x100332c0).
    public func weight(_ part: CarPart) -> Float {
        func listed<Part>(_ parts: [Part], _ weight: (Part) -> Float) -> Float {
            part.number.flatMap { parts.indices.contains($0 - 1) ? weight(parts[$0 - 1]) : nil } ?? 0
        }
        switch part.kind {
        case .engine: return listed(catalogue.engines, \.weight)
        case .suspension: return listed(catalogue.suspensions, \.weight)
        case .brakes: return listed(catalogue.brakes, \.weight)
        case .wheel: return (try? WheelDefinition(try files.read(part.name)))?.weight ?? 0
        case .weapon: return weapon(part.name)?.weight ?? 0
        case .special, nil: return 0
        }
    }

    /// What the game calls it, such as "305ci  V-8" or "30cal MG".
    public func label(_ name: String) -> String {
        let part = CarPart(name)
        func listed(_ names: [String]) -> String? { part.number.flatMap { names.indices.contains($0 - 1) ? names[$0 - 1] : nil } }
        let label: String? = switch part.kind {
        case .wheel: (try? WheelDefinition(try files.read(part.name)))?.name
        case .weapon: weapon(part.name)?.name
        case .engine: listed(catalogue.engineNames)
        case .suspension: listed(catalogue.suspensionNames)
        case .brakes: listed(catalogue.brakeNames)
        // As the shell names them (0x1004cd64).
        case .special: listed(["Radar Jammer", "NitrousOxide", "Blower", "X-Aust Brake", "Structo Bmpr", "Curb Feelers", "Mud Flaps", "Heated Seats", "Cup Holders"])
        case nil: nil
        }
        return (label ?? name).split(separator: " ").joined(separator: " ")
    }

    /// What leaving the part with Skeeter takes of his time (0x10007720, 0x1000ab10): its kind's cost once if it has two
    /// thirds of its points or more, twice if it has a third, three times if less. Nil for a whole part, which cannot
    /// be left for repair.
    public func repairCost(_ part: CarPart) -> Int? {
        guard let left = part.condition, let kind = part.kind, let full = whole(part.name), full > 0 else { return nil }
        let third = Double(full) * (1.0 / 3.0), level = Double(left) < third ? 3 : Double(left) < third + third ? 2 : 1
        // The table at 0x10043558, by the shell's kinds of part (i76.exe 0x4b4e40 to 0x4b5843).
        let cost: Int = switch kind {
        case .engine: 4
        case .suspension: 3
        case .brakes, .weapon: weapon(part.name)?.kind == .pistol ? 1 : 2
        case .wheel: 1
        case .special: 5
        }
        return cost * level
    }

    /// The places for weapons of a car, as on its dashboard.
    public func mounts(of base: String) throws -> [CarBody.Mount] {
        let configuration = try CarConfiguration(try files.read(base + ".vcf")), body = try CarBody(try files.read(configuration.body))
        return Array(body.mounts.sorted { (Equipment.rank($0), $0.number) < (Equipment.rank($1), $1.number) }.prefix(5))
    }

    /// Whether the part can go there. Droppers go where things are dropped and nothing else does; weapons made for a
    /// turret go on top. The shell sorts the weapons that way (kinds 7 and 8, 0x4b5500); which mount takes a turret is
    /// this version's reading of the bodies.
    public func fits(_ part: CarPart, _ slot: TripCar.Slot, on mounts: [CarBody.Mount]) -> Bool {
        switch slot {
        case .engine: return part.kind == .engine
        case .suspension: return part.kind == .suspension
        case .brakes: return part.kind == .brakes
        case .tyre: return part.kind == .wheel
        case .special: return part.kind == .special
        case .weapon(let number):
            guard part.kind == .weapon, let mount = mounts.first(where: { $0.number == number }), let weapon = weapon(part.name), weapon.kind != .pistol else { return false }
            if mount.kind == .dropper || weapon.kind == .dropper { return mount.kind == .dropper && weapon.kind == .dropper }
            return !weapon.isTurret || mount.kind == .top || mount.kind == .turret
        }
    }
}

/// The player's car on the trip: which parts it has and what is left of each. It is built on a car of the game, whose
/// body and paint it keeps, and whose plating it keeps until the DEFENSE panel shares it out otherwise.
public struct TripCar: Codable, Sendable, Equatable {
    /// A place on the car for a part, as on the shell's Build and Repair Form.
    public enum Slot: Hashable, Sendable {
        case engine, suspension, brakes
        /// One of the six places of `CarSpec.wheels`.
        case tyre(Int)
        /// By the number of the mount.
        case weapon(Int)
        /// First, second or third.
        case special(Int)
    }

    /// The .VCF file it is built on, without extension.
    public let base: String
    public var engine: CarPart
    public var suspension: CarPart
    public var brakes: CarPart
    /// Six places as in `CarSpec.wheels`. Wheels are named as in the field salvage, "wauto_0" with the letter of their
    /// kind; on the car they are the car's own wheels of that kind.
    public var tyres: [CarPart?]
    /// By the number of the mount.
    public var weapons: [Int: CarPart]
    /// Three places.
    public var specials: [CarPart?]
    /// How the plating is shared out; nil while it is as on the car it is built on.
    public var defense: Defense?

    /// The car as the game has it, all whole.
    public init(base: String, book: PartsBook) throws {
        self.base = base
        let fit = CarFit(try CarConfiguration(try book.files.read(base + ".vcf")), catalogue: book.catalogue)
        engine = CarPart(fit.engine)
        suspension = CarPart(fit.suspension)
        brakes = CarPart(fit.brakes)
        tyres = fit.wheels.map { $0.map { CarPart(Salvage.allowed(CarPart($0), in: 99)?.name ?? $0) } }
        weapons = fit.weapons.mapValues { CarPart($0) }
        specials = (0..<3).map { fit.specials.indices.contains($0) ? CarPart("spc" + (fit.specials[$0] < 10 ? "0" : "") + String(fit.specials[$0])) : nil }
    }

    public subscript(slot: Slot) -> CarPart? {
        get {
            switch slot {
            case .engine: engine
            case .suspension: suspension
            case .brakes: brakes
            case .tyre(let i): tyres.indices.contains(i) ? tyres[i] : nil
            case .weapon(let mount): weapons[mount]
            case .special(let i): specials.indices.contains(i) ? specials[i] : nil
            }
        }
        set {
            switch slot {
            case .engine: if let newValue { engine = newValue }
            case .suspension: if let newValue { suspension = newValue }
            case .brakes: if let newValue { brakes = newValue }
            case .tyre(let i): if tyres.indices.contains(i), tyres[i] != nil, let newValue { tyres[i] = newValue }
            case .weapon(let mount): weapons[mount] = newValue
            case .special(let i): if specials.indices.contains(i) { specials[i] = newValue }
            }
        }
    }

    /// Engine, suspension and brakes, the tyres, the weapons by mount, the three specials.
    public func slots(mounts: [CarBody.Mount]) -> [Slot] {
        [.engine, .suspension, .brakes] + tyres.indices.filter { tyres[$0] != nil }.map(Slot.tyre) + mounts.map { .weapon($0.number) } + (0..<3).map(Slot.special)
    }

    /// The .VCF file the game drives, as the shell writes it (0x10035250): each axle gets the wheels of the tyre on its
    /// right.
    public func configuration(_ book: PartsBook) throws -> [UInt8] {
        let bytes = try book.files.read(base + ".vcf"), original = try CarConfiguration(bytes)
        func number(_ part: CarPart) -> Int { max((part.number ?? 1) - 1, 0) }
        let wheels: [String?] = (0..<3).map { axle in
            guard let tyre = tyres[2 * axle] ?? tyres[2 * axle + 1], let kind = tyre.wheelKind else { return nil }
            // The car's own wheels of that kind: "wauto_1" and the letter.
            let own = original.wheels.compactMap(\.self).first?.lowercased() ?? "wauto_1a.wdf"
            return String(own.prefix(7)) + String(kind) + ".wdf"
        }
        return try CarConfiguration.refitted(bytes, engine: number(engine), suspension: number(suspension), brakes: number(brakes), wheels: wheels,
                                             weapons: weapons.mapValues(\.name), specials: specials.compactMap { $0?.number },
                                             plates: defense.map { ($0.armour, $0.chassis, $0.spare) })
    }

    /// What is left of each part after a mission. Armour and chassis are whole again before the next.
    public mutating func update(from car: Car) {
        let condition = car.condition, toughness = car.spec.toughness
        engine.condition = CarPart.points(condition.engine, of: toughness.engine)
        suspension.condition = CarPart.points(condition.suspension, of: toughness.suspension)
        brakes.condition = CarPart.points(condition.brakes, of: toughness.brakes)
        for i in tyres.indices where tyres[i] != nil {
            guard condition.tyres.indices.contains(i), let tyre = condition.tyres[i], let wheel = car.spec.wheels[i] else { continue }
            tyres[i]?.condition = CarPart.points(tyre, of: wheel.health)
        }
        for weapon in car.armament.weapons {
            guard let mount = weapon.fitted.mountNumber, weapons[mount] != nil, weapon.fitted.definition.health != .max else { continue }
            weapons[mount]?.condition = CarPart.points(weapon.health, of: weapon.fitted.definition.health)
        }
    }
}

extension Condition.Health {
    /// What is left, counted as if new were `stock`.
    func points(of stock: Int) -> Int { new > 0 ? Int(Int64(left) * Int64(stock) / Int64(new)) : 0 }

    /// The same part, with what is left counted as if new were `stock`.
    func with(_ points: Int, of stock: Int) -> Condition.Health {
        let left = stock > 0 ? Int(Int64(max(points, 0)) * Int64(new) / Int64(stock)) : new
        return Condition.Health(left: min(left, new), new: new)
    }
}
