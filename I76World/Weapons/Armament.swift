import I76Formats
import simd

/// A weapon as it is fitted to a kind of car, with the models that draw it and its shots.
public struct FittedWeapon: Sendable {
    /// What it points at.
    public enum Aim: Int, Sendable {
        case front, back
        /// Turns to the target by itself.
        case turret
        /// The driver's pistol, out of a side window.
        case leftHand, rightHand
    }

    public var definition: WeaponDefinition
    /// Its line on the dashboard. Nil for the pistol.
    public var row: Int?
    /// The .GDF file and the number of the car's mount it sits on. Nil for the pistol.
    public var file: String?
    public var mountNumber: Int?
    public var aim: Aim
    /// Where it sits in the car, as it is when it points straight ahead or back.
    var mount: Transform
    /// What a turret's gun turns up and down about, in the space of the mount.
    var pivot = matrix_identity_float4x4
    /// Where the shots come out, in the space of the pivot.
    var muzzle = matrix_identity_float4x4
    /// The foot of a turret or the whole weapon, and the gun of a turret: indices into the scene's models.
    var foot: Int?
    var gun: Int?
    var shots = ShotLook()

    public init(_ definition: WeaponDefinition, row: Int?, aim: Aim, mount: Transform) {
        (self.definition, self.row, self.aim, self.mount) = (definition, row, aim, mount)
    }

    /// Out of the side windows (0x46e6e0). The same in every car.
    static func handgun(_ aim: Aim) -> FittedWeapon {
        let isLeft = aim == .leftHand
        var place = Transform(aboutY: (isLeft ? -111 : 88) * .pi / 180)
        place.columns.3 = isLeft ? SIMD4(-0.81, 1.16, -0.12, 1) : SIMD4(0.41, 1.14, 0.05, 1)
        return FittedWeapon(.handgun, row: nil, aim: aim, mount: place)
    }
}

/// The weapons of a car and what the driver has chosen (0x4a52e0 to 0x4a6470). The rules are in Claude/Docs/WEAPONS.md.
public struct Armament: Sendable {
    /// Unlim. Ammo for the player's car: shots use no ammunition, and empty weapons fire too (0x4a6f37, 0x4a67dc).
    public internal(set) var isUnlimited = false

    public struct Weapon: Sendable {
        public let fitted: FittedWeapon
        public internal(set) var ammunition: Int
        public internal(set) var health: Condition.Health
        /// Fires with the trigger.
        public fileprivate(set) var isSelected = false
        /// Seconds until the next shot. Negative when it is overdue within a step.
        fileprivate var wait: Float = 0
        /// Shots left in the burst that is going on.
        fileprivate var rounds = 0
        /// Radians. Fixed weapons only use the pitch, positive up.
        var yaw: Float = 0
        var pitch: Float = 0
        var isOnTarget = true
        /// Length of the stream of a flamethrower in pieces.
        var stream: Float = 0
        /// Seconds since the last shot.
        var sinceShot: Float = .infinity

        public var definition: WeaponDefinition { fitted.definition }
        public var works: Bool { health.left > 0 }

        init(_ fitted: FittedWeapon, toughness: Float) {
            self.fitted = fitted
            ammunition = fitted.definition.ammunition
            health = Condition.Health(fitted.definition.health == .max ? .max : Int(Float(fitted.definition.health) * toughness))
        }

        /// The foot of a turret, which only turns to the side, or a fixed weapon.
        var footPlace: Transform { fitted.aim == .turret ? fitted.mount * Transform(aboutY: yaw) : fitted.mount }
        var gunPlace: Transform { footPlace * fitted.pivot * Transform(aboutX: -pitch) }
        /// Where a shot begins in the car and where it goes.
        var muzzlePlace: Transform {
            if fitted.aim == .turret { return gunPlace * fitted.muzzle }
            // Upright, so that the gun goes up and down and not to the side.
            let place = fitted.mount * fitted.muzzle, forward = simd_normalize(place.direction(SIMD3(0, 0, 1)))
            let right = simd_normalize(simd_cross(abs(forward.y) < 0.99 ? SIMD3(0, 1, 0) : SIMD3(0, 0, 1), forward))
            return Transform(SIMD4(right, 0), SIMD4(simd_cross(forward, right), 0), SIMD4(forward, 0), place.columns.3) * Transform(aboutX: -pitch)
        }
    }

    /// What the driver pulls.
    struct Triggers {
        var fire = false
        /// One bit for each line of the dashboard.
        var rows: UInt8 = 0
        /// The pistol is out of the window; the trigger belongs to it then.
        var hand: FittedWeapon.Aim?
    }

    /// A weapon that goes off.
    struct Discharge {
        var weapon: Int
        /// Seconds ago.
        var age: Float
    }

    public internal(set) var weapons: [Weapon]
    /// The weapon that the driver has chosen. With it others may be linked.
    public private(set) var chosen: Int?

    init(_ fitted: [FittedWeapon], toughness: Float = 1) {
        weapons = fitted.map { Weapon($0, toughness: toughness) }
        choose(weapons.firstIndex { $0.fitted.row != nil })
    }

    private mutating func choose(_ i: Int?) {
        chosen = i
        for j in weapons.indices { weapons[j].isSelected = j == i }
    }

    /// The next weapon that still works.
    public mutating func cycle() {
        let working = weapons.indices.filter { weapons[$0].fitted.row != nil && weapons[$0].works }
        guard let first = working.first else { return choose(nil) }
        choose(working.first { $0 > chosen ?? -1 } ?? first)
    }

    /// Fires all weapons of the same kind that point the same way together, or lets go of them again. Not for turrets.
    public mutating func link() {
        guard let chosen, weapons[chosen].fitted.aim != .turret else { return }
        if weapons.count(where: \.isSelected) > 1 { return choose(chosen) }
        for i in weapons.indices where weapons[i].fitted.row != nil {
            weapons[i].isSelected = weapons[i].works && weapons[i].definition.kind == weapons[chosen].definition.kind && weapons[i].fitted.aim == weapons[chosen].fitted.aim
        }
    }

    /// Damage that reaches a weapon.
    /// - Returns: what it could not take.
    mutating func take(_ amount: Int, weapon i: Int) -> Int {
        let rest = weapons[i].health.take(amount)
        if !weapons[i].works {
            weapons[i].isSelected = false
            // The driver goes on with the next one.
            if chosen == i { cycle() }
        }
        return rest
    }

    /// Lets time pass.
    /// - Parameter speed: of the car. The faster it goes, the quicker oil and fire run out, so that the trace has no gaps.
    /// - Returns: the shots of this step. Several per weapon are possible.
    mutating func fire(_ triggers: Triggers, speed: Float, _ dt: Float) -> [Discharge] {
        var shots: [Discharge] = []
        for i in weapons.indices {
            var weapon = weapons[i]
            weapon.wait -= dt
            weapon.sinceShot += dt
            let isHand = weapon.fitted.row == nil
            let isPulled = isHand ? triggers.fire && triggers.hand == weapon.fitted.aim
                : triggers.fire && triggers.hand == nil && weapon.isSelected || triggers.rows & 1 << UInt8(weapon.fitted.row!) != 0
            while weapon.wait <= 0 {
                if weapon.rounds == 0 {
                    // Turrets wait until they have turned to their target.
                    guard isPulled, weapon.works, weapon.isOnTarget else { break }
                    guard weapon.ammunition > 0 || isUnlimited else { weapon.wait = 1; break }
                    weapon.rounds = isUnlimited ? weapon.definition.burst : min(weapon.definition.burst, weapon.ammunition)
                }
                shots.append(Discharge(weapon: i, age: -weapon.wait))
                weapon.sinceShot = 0
                weapon.rounds -= 1
                if weapon.ammunition < .max, !isUnlimited { weapon.ammunition -= 1 }
                let interval = Armament.interval(weapon.definition, speed: speed)
                weapon.wait += weapon.rounds == 0 ? max(interval, weapon.definition.pause) : interval
            }
            weapon.wait = max(weapon.wait, 0)
            weapons[i] = weapon
        }
        return shots
    }

    static func interval(_ weapon: WeaponDefinition, speed: Float) -> Float {
        let interval = 1 / weapon.rate
        // Caltrops too (0x4a68e9).
        guard [.oil, .flames, .caltrops].contains(weapon.projectile.kind), speed < 20 else { return interval }
        return 1 - (1 - interval) * speed / 20
    }

    /// Turns a turret towards a direction in the car's space, or straight ahead without one.
    mutating func turn(_ i: Int, to way: SIMD3<Float>?, _ dt: Float) {
        let weapon = weapons[i], step = 1.7 * (0.75 + 0.25 * weapon.health.share) * dt
        var yaw: Float = 0, pitch: Float = 0
        if let way {
            let inside = simd_transpose(weapon.fitted.mount).direction(way)
            yaw = atan2(inside.x, inside.z)
            pitch = atan2(inside.y, simd_length(SIMD2(inside.x, inside.z)))
        }
        let left = remainder(yaw - weapon.yaw, 2 * .pi), rest = pitch - weapon.pitch
        weapons[i].yaw = remainder(weapon.yaw + min(max(left, -step), step), 2 * .pi)
        weapons[i].pitch += min(max(rest, -step), step)
        // The EZK throws its grenades over things, so only the side matters.
        let isGrenade = weapon.definition.kind == .mortar
        weapons[i].isOnTarget = abs(left) - step < Armament.aimed && (isGrenade || abs(rest) - step < Armament.aimed)
    }

    /// Lifts or lowers a fixed gun a little towards what is in front of it.
    mutating func lift(_ i: Int, to pitch: Float, _ dt: Float) {
        weapons[i].pitch = approach(weapons[i].pitch, min(max(pitch, -Armament.reach), Armament.reach), min(4 * dt, 0.95))
    }

    private static let aimed: Float = 2 * .pi / 180
    private static let reach: Float = 10 * .pi / 180
}
