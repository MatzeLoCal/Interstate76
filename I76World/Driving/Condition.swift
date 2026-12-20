import I76Formats
import simd

/// What a car can take when it is new. Wheels have their own value.
public struct Toughness: Sendable {
    /// Front, left, right, back. Stops bullets and explosions.
    public var armour = [100, 100, 100, 100]
    /// The same sides. Stops collisions.
    public var chassis = [100, 100, 100, 100]
    public var engine = 300
    public var suspension = 200
    public var brakes = 150

    public init() {}
}

/// Something that damages a car.
public struct Blow: Sendable {
    public enum Kind: Sendable {
        /// Stopped by the chassis.
        case collision
        /// Bullets and explosions, stopped by the armour.
        case blast
        /// Nothing on the outside stops it.
        case fire
        /// From the driver's handgun.
        case pistol

        /// Whatever the armour can stop, it stops altogether (0x465620).
        init(_ kinds: DamageKinds) {
            self = !kinds.isDisjoint(with: [.bullets, .explosive]) ? .blast : kinds.contains(.impact) ? .collision : kinds.contains(.fire) ? .fire : .blast
        }
    }

    public var kind: Kind
    public var amount: Int
    /// Where it hits, in the car's own space.
    public var point: SIMD3<Float>

    public init(_ kind: Kind, _ amount: Int, at point: SIMD3<Float>) {
        self.kind = kind
        self.amount = amount
        self.point = point
    }
}

/// What is left of a car: its armour, the chassis behind it, and the parts inside (0x463a80 and what it calls). The rules
/// are listed in Claude/Docs/DAMAGE.md.
public struct Condition: Sendable {
    /// How much something can still take.
    public struct Health: Sendable {
        public private(set) var left: Int
        public let new: Int
        /// 1 when new, 0 when broken.
        public var share: Float { new > 0 ? Float(left) / Float(new) : 0 }

        init(_ new: Int) { (left, self.new) = (new, new) }
        init(broken new: Int) { (left, self.new) = (0, new) }
        init(left: Int, new: Int) { (self.left, self.new) = (left, new) }

        /// - Returns: the damage that it could not stop.
        mutating func take(_ amount: Int) -> Int {
            let stopped = min(amount, left)
            left -= stopped
            return amount - stopped
        }
    }

    public enum Side: Int, Sendable, CaseIterable { case front, left, right, back, top }

    public enum End: Sendable {
        /// Ready to blow up.
        case exploded
        case driverKilled
    }

    /// By `Side`.
    public private(set) var armour: [Health]
    public private(set) var chassis: [Health]
    public private(set) var engine: Health
    public private(set) var suspension: Health
    public private(set) var brakes: Health
    /// Six places as in `CarSpec.wheels`.
    public private(set) var tyres: [Health?]
    /// Tyres that have burst: at a quarter of their points or less, once and for good (0x465e4f, 0x466010, 0x46ddd0).
    public private(set) var burst: Set<Int> = []
    public private(set) var end: End?
    private let isPlayer: Bool
    private let hasCupHolders: Bool
    /// Unlim. Armor: nothing the outside is hit with gets further, and the armour stays whole (0x4659d9).
    var isArmoured = false
    /// Unlim. Chas. Rein.: collisions and rough ground do nothing (0x4658fe).
    var isReinforced = false
    /// Damage by rough ground that has not yet added up to a whole point.
    private var wear: Float = 0

    /// How much longer the parts inside the player's car last.
    static func toughness(isPlayer: Bool) -> Int { isPlayer ? 4 : 1 }

    init(_ spec: CarSpec, isPlayer: Bool, extras: Extras = Extras([])) {
        self.isPlayer = isPlayer
        // In single player games the player's car is tougher than others.
        let shell = isPlayer ? 2 : 1, inside = Condition.toughness(isPlayer: isPlayer), toughness = spec.toughness
        // Specials stretch what the sides can take.
        let armourFactor: Float = extras.has(.curb) ? 1.1 : 1
        // The roof too (0x4636a8).
        armour = (toughness.armour.map { Int(Float($0 * shell) * armourFactor) } + [100 * shell]).map { Health($0) }
        let sides: [Float] = extras.has(.structo) ? [2, 1, 1, 2] : [1, 1, 1, 1], mud: Float = extras.has(.mud) ? 0.1 : 0
        chassis = (zip(toughness.chassis, sides).map { Int(Float($0 * shell) * ($1 + mud)) } + [100 * shell]).map { Health($0) }
        hasCupHolders = extras.has(.cupholder)
        engine = Health(toughness.engine * inside)
        suspension = Health(toughness.suspension * inside)
        brakes = Health(toughness.brakes * inside)
        tyres = spec.wheels.map { $0.map { Health($0.health * inside) } }
    }

    /// The parts inside as they came out of the last mission of the trip. Armour and chassis stay whole.
    mutating func carry(_ car: TripCar, _ spec: CarSpec) {
        let toughness = spec.toughness
        if let points = car.engine.condition { engine = engine.with(points, of: toughness.engine) }
        if let points = car.suspension.condition { suspension = suspension.with(points, of: toughness.suspension) }
        if let points = car.brakes.condition { brakes = brakes.with(points, of: toughness.brakes) }
        for i in tyres.indices where car.tyres.indices.contains(i) {
            if let tyre = tyres[i], let points = car.tyres[i]?.condition, let wheel = spec.wheels[i] { tyres[i] = tyre.with(points, of: wheel.health) }
            _ = burstIfWorn(i)
        }
    }

    mutating func blowUp() {
        func gone(_ health: Health) -> Health { Health(broken: health.new) }
        end = .exploded
        armour = armour.map(gone)
        chassis = chassis.map(gone)
        tyres = tyres.map { $0.map(gone) }
        burst.formUnion(tyres.indices.filter { tyres[$0] != nil })
        (engine, suspension, brakes) = (gone(engine), gone(suspension), gone(brakes))
    }

    // MARK: What it means for driving

    var enginePower: Float { max(engine.share, isPlayer ? 0.4 : 0.275) }
    var brakeForce: Float { max(brakes.share, 0.2) }

    func stiffness(_ new: Float) -> Float { 0.5 + (new - 0.5) * suspension.share }

    public func isFlat(_ wheel: Int) -> Bool { burst.contains(wheel) }

    /// - Returns: whether the tyre bursts now.
    private mutating func burstIfWorn(_ wheel: Int) -> Bool {
        guard let tyre = tyres[wheel], tyre.share <= 0.25 else { return false }
        return burst.insert(wheel).inserted
    }

    /// Caltrops under a tyre (0x466eb0). With tyre covers it keeps three quarters of what it has and bursts only at 25 points or
    /// less; without them it is left with 25 of 100 at once, and bursts.
    /// - Returns: whether the tyre bursts now.
    mutating func puncture(_ wheel: Int, covered: Bool) -> Bool {
        guard end == nil, let tyre = tyres[wheel] else { return false }
        if covered {
            let left = Int(Float(tyre.left) * 0.75)
            tyres[wheel] = Health(left: left, new: tyre.new)
            if left > 25 { return false }
        } else {
            tyres[wheel] = Health(left: 25, new: 100)
        }
        return burstIfWorn(wheel)
    }

    func grip(_ wheel: Int, new: Float) -> Float { max(new * (tyres[wheel]?.share ?? 1), min(new, 0.5)) }
    func rollingResistance(_ wheel: Int, new: Float) -> Float { new + (1 - (tyres[wheel]?.share ?? 1)) * (2 - new) }

    // MARK: What it looks like

    /// How much is left of a side, from 1 to 0.
    public func share(of side: Side) -> Float { min(armour[side.rawValue].share, chassis[side.rawValue].share) }

    /// 0 for a side that looks new to 3 for one that looks bad.
    public func look(of side: Side) -> Int {
        switch share(of: side) {
        case let s where s > 0.75: 0
        case let s where s > 0.5: 1
        case let s where s > 0.25: 2
        default: 3
        }
    }

    /// From 1 to 0 (0x40b450). As soon as a part inside the car is damaged the original gets next to nothing here, so
    /// that the smoke is black.
    public var overall: Float {
        let inside = [engine, suspension, brakes].map(\.share).min()!
        guard inside >= 0.9999 else { return inside / 100 }
        return (armour[0..<4] + chassis[0..<4]).map(\.share).min()! * 0.72 + 0.28
    }

    var smoke: Smoke.Colour? {
        guard end == nil else { return nil }
        return switch overall {
        case 0.75...: nil
        case let h where h > 0.6: .white
        case let h where h > 0.4: .grey
        default: .black
        }
    }

    // MARK: Damage

    /// The areas of a car as seen from above, for choosing what is hit inside.
    private enum Area: Int { case front, frontLeft, rearLeft, frontRight, rearRight, back, top }

    private enum Inside { case tyre(Int), engine, suspension, brakes, weapon(Int), nothing }

    /// What can be hit in an area. Every entry is equally likely.
    private func inside(_ area: Area, _ armament: Armament) -> [Inside] {
        // The table of the original has the driver under the roof, but leaves them out when it draws.
        if area == .top { return [.nothing] }
        var parts: [Inside] = switch area {
        case .front: [.tyre(0), .tyre(1), .engine]
        case .frontLeft: [.tyre(1), .engine]
        case .rearLeft: [.tyre(5), .tyre(3)]
        case .frontRight: [.tyre(0), .engine]
        case .rearRight: [.tyre(4), .tyre(2)]
        case .back, .top: [.tyre(4), .tyre(5)]
        }
        parts.removeAll { if case .tyre(let i) = $0 { tyres[i] == nil } else { false } }
        // The original keeps a table of what lies where. Here the place of a weapon decides.
        for i in armament.weapons.indices where armament.weapons[i].fitted.row != nil && Condition.area(of: armament.weapons[i].fitted.mount.origin) == area {
            parts.append(.weapon(i))
        }
        return parts + [.suspension, .brakes, .nothing]
    }

    private static func area(of point: SIMD3<Float>) -> Area {
        let reach = simd_length(SIMD2(point.x, point.z)), z = reach > 0 ? point.z / reach : 0
        return z > 0.707 ? .front : z < -0.707 ? .back : z > 0 ? (point.x > 0 ? .frontRight : .frontLeft) : (point.x > 0 ? .rearRight : .rearLeft)
    }

    private static func target(of point: SIMD3<Float>) -> (side: Side, area: Area) {
        let length = simd_length(point)
        if length > 0, point.y / length > 0.8 { return (.top, .top) }
        let flat = SIMD2(point.x, point.z), reach = simd_length(flat), x = reach > 0 ? flat.x / reach : 0, z = reach > 0 ? flat.y / reach : 0
        let side: Side = x > 0.707 ? .right : x < -0.707 ? .left : z > 0.707 ? .front : .back
        return (side, area(of: point))
    }

    mutating func take(_ blow: Blow, _ armament: inout Armament, _ chance: inout Chance) {
        guard end == nil, blow.amount > 0 else { return }
        if blow.kind == .pistol { return shoot(at: blow.point, &armament, &chance) }
        let (side, area) = Condition.target(of: blow.point)
        // The chassis takes a collision first, unless it is reinforced. Unlimited armour then lets nothing through.
        if blow.kind == .collision, isReinforced { return }
        if blow.kind != .collision, isArmoured { return }
        let rest = switch blow.kind {
        case .collision: chassis[side.rawValue].take(blow.amount)
        case .blast: armour[side.rawValue].take(blow.amount)
        case .fire, .pistol: blow.amount
        }
        if isArmoured { return }
        // What hits the roof is not held up by it.
        pass(side == .top ? blow.amount : rest, into: area, blow.kind, &armament, &chance)
    }

    /// Rough ground wears a car out when it drives over it at more than 7.65 m/s (0x4641e0).
    mutating func drive(over wear: Int, speed: Float, _ dt: Float, _ armament: inout Armament, _ chance: inout Chance) {
        guard end == nil, wear > 0, speed > 7.65, !isReinforced else { return }
        self.wear += Float(wear) * dt
        let points = Int(self.wear)
        guard points > 0 else { return }
        self.wear -= Float(points)
        let area = Area(rawValue: min(Int(chance.even() * 6), 5))!
        let side: Side = switch area {
        case .front, .top: .front
        case .frontLeft, .rearLeft: .left
        case .frontRight, .rearRight: .right
        case .back: .back
        }
        let rest = chassis[side.rawValue].take(points)
        if !isArmoured { pass(rest, into: area, .collision, &armament, &chance) }
    }

    /// Damage that went through goes from one part to the next until something stops it (0x465af0).
    private mutating func pass(_ amount: Int, into area: Area, _ kind: Blow.Kind, _ armament: inout Armament, _ chance: inout Chance) {
        var amount = amount
        while amount > 0 {
            // They catch something now and then, at every draw (0x465b70).
            if hasCupHolders, chance.even() < 0.1 { return }
            let parts = inside(area, armament), part = parts[min(Int(chance.even() * Float(parts.count)), parts.count - 1)]
            if case .nothing = part { return }
            let before = health(of: part, armament)
            // Only what is already broken can destroy the car, and collisions never do.
            if before == nil || before?.left == 0 {
                if kind != .collision, isKilled(by: amount, armament, &chance) { end = .exploded }
                return
            }
            if case .weapon(let i) = part { amount = armament.take(amount, weapon: i) } else { amount = damage(part, by: amount) }
        }
    }

    private func health(of part: Inside, _ armament: Armament) -> Health? {
        switch part {
        case .tyre(let i): tyres[i]
        case .engine: engine
        case .suspension: suspension
        case .brakes: brakes
        case .weapon(let i): armament.weapons[i].health
        case .nothing: nil
        }
    }

    private mutating func damage(_ part: Inside, by amount: Int) -> Int {
        switch part {
        case .tyre(let i):
            let rest = tyres[i]?.take(amount) ?? amount
            _ = burstIfWorn(i)
            return rest
        case .engine: return engine.take(amount)
        case .suspension: return suspension.take(amount)
        case .brakes: return brakes.take(amount)
        case .weapon, .nothing: return amount
        }
    }

    /// The less is left inside, the likelier.
    /// How well a car is, in percent (0x40b450). As soon as something inside is damaged this is 1 at most.
    private var state: Float {
        let inside = min(engine.share, suspension.share, brakes.share)
        if inside < 0.9999 { return inside }
        return 28 + 72 * (armour.prefix(4) + chassis.prefix(4)).reduce(1) { min($0, $1.share) }
    }

    /// The handgun scratches a car that is in good condition. Through a shot up one it hits the driver, whom no other
    /// weapon reaches (0x463da1, 0x465b97).
    private mutating func shoot(at point: SIMD3<Float>, _ armament: inout Armament, _ chance: inout Chance) {
        if state > 33 { return take(Blow(.blast, 5, at: point), &armament, &chance) }
        if hasCupHolders, chance.even() < 0.1 { return }
        // 75 + (rand() & 50): 75, 77, 91, 93, 107, 109, 123 or 125 (0x465bb7).
        if isKilled(by: 75 + (Int(chance.even() * 32768) & 50), armament, &chance) { end = .driverKilled }
    }

    private func isKilled(by amount: Int, _ armament: Armament, _ chance: inout Chance) -> Bool {
        let all = [engine, suspension, brakes] + tyres.compactMap(\.self) + armament.weapons.filter { $0.fitted.row != nil }.map(\.health)
        let share = Float(all.reduce(0) { $0 + $1.left }) / Float(max(all.reduce(0) { $0 + $1.new }, 1))
        return Float(amount) * (isPlayer ? 0.1 : 2.5) > Float(Int(chance.even() * 100)) * share
    }
}
