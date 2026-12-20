/// What a hit does. A shot or an explosion can do several things at once.
public struct DamageKinds: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let bullets = DamageKinds(rawValue: 1)
    public static let explosive = DamageKinds(rawValue: 2)
    /// Goes through every kind of armour.
    public static let fire = DamageKinds(rawValue: 4)
    /// Takes from the chassis, like a collision.
    public static let impact = DamageKinds(rawValue: 8)
}

/// What a weapon shoots, throws or drops (the ORDF and OGEO chunks of a .GDF file).
public struct Projectile: Sendable {
    /// How it flies and what becomes of it.
    public enum Kind: Int, Sendable {
        case bullet = 1, rocket, heatSeeker, grenade, cluster, shell, phosphorus, radarSeeker
        case fire, gas, napalm
        case oil, caltrops = 14, mine, blox, flames, pistolBullet
        /// The Nitro Pack's 4Get-U-Not missile, Ball O'Flame and Chemical Mortar.
        case forgetMeNot = 20, ballOfFlame, chemical
        /// Types that no weapon of the game has.
        case other = 0
    }

    /// What it has hit.
    public enum Target: Int, Sendable, CaseIterable { case ground, car, building, scenery }

    public let kind: Kind
    /// Metres per second. It gains or loses speed until it is as fast as this.
    public let topSpeed: Float
    /// Times 9.8 m/s².
    public let gravity: Float
    public let damage: DamageKinds
    /// Names of the .XDF files to show at a hit, by `Target`. Nil for none.
    public let effects: [String?]
    /// The sounds of a hit, by `Target`, such as a ricochet. Nil for none.
    public let sounds: [String?]
    public let parts: [Part]

    init(kind: Kind, topSpeed: Float, gravity: Float, damage: DamageKinds, effects: [String?], sounds: [String?], parts: [Part]) {
        (self.kind, self.topSpeed, self.gravity, self.damage, self.effects, self.sounds, self.parts) = (kind, topSpeed, gravity, damage, effects, sounds, parts)
    }
}

/// A .GDF file: a kind of weapon.
public struct WeaponDefinition: Sendable {
    public enum Class: Int, Sendable { case pistol = 1, gun, mortar, missile, flamethrower, dropper }

    /// How a weapon is fixed to a car. Each way has its own model.
    public enum Fitting: Int, Sendable, CaseIterable { case top = 1, side, turret, inside }

    public let name: String
    public let kind: Class
    /// Within its class. The same weapon in a turret has 100 more.
    public let number: Int
    /// What one shot does.
    public let damage: Int
    /// How much damage the weapon itself takes.
    public let health: Int
    /// What it adds to the car's weight on the Build and Repair Form (i76shell.dll 0x10005cb0), counted there as pounds.
    public let weight: Float
    /// Which drawing of the shell shows it on the Build and Repair Form, such as "slg01"; empty for the pistol.
    public let drawing: String
    /// Seconds that a shot lives.
    public let life: Float
    /// Seconds to wait after a burst.
    public let pause: Float
    /// Shots per second.
    public let rate: Float
    /// Shots for one pull of the trigger.
    public let burst: Int
    /// Metres per second at the muzzle.
    public let speed: Float
    /// How many shots it has when it is full.
    public let ammunition: Int
    /// Degrees.
    public let spread: Float
    /// The .XDF file of the flash at the muzzle.
    public let flash: String?
    public let sound: String?
    /// The sound goes on as long as the weapon fires and stops soon after (GDFC +128 is 1; the loader at 0x4aeeeb, the
    /// shot at 0x4a6ecf). Cannons have 0: each shot is heard by itself.
    public let soundGoesOn: Bool
    /// Its name in the pictures of the instruments while it is selected, and while it is not.
    public let label: (on: String, off: String)
    public let projectile: Projectile
    /// Where the shots come out, measured from the mount.
    private let muzzles: [Placement]
    private let parts: PartSets?

    public var isTurret: Bool { number >= 100 }

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        guard var reader = chunks.first("GDFC") else { throw .corrupt("GDF without GDFC") }
        guard var shot = chunks.first("ORDF"), let shotParts = chunks.first("OGEO") else { throw .corrupt("GDF without ORDF or OGEO") }
        let start = reader.offset
        name = try reader.text(16)
        let kindNumber = Int(try reader.u32())
        guard let kind = Class(rawValue: kindNumber) else { throw .corrupt("GDF of class \(kindNumber)") }
        self.kind = kind
        number = Int(try reader.u32())
        reader.offset = start + 44
        damage = Int(try reader.u32())
        health = Int(try reader.u32())
        weight = try reader.f32()
        reader.offset = start + 56
        drawing = try reader.text(8).lowercased()
        reader.offset = start + 70
        life = try reader.f32()
        pause = try reader.f32()
        rate = try reader.f32()
        burst = Int(try reader.u32())
        speed = try reader.f32()
        try reader.skip(4)  // the kind of shot, which is in ORDF again
        ammunition = Int(try reader.u32())
        spread = try reader.f32()
        flash = try reader.file()
        sound = try reader.file()
        soundGoesOn = try reader.u32() == 1
        guard rate > 0, burst > 0, speed >= 0, life >= 0 else { throw .corrupt("\(name) cannot shoot") }
        reader.offset = start + 132
        // They begin with the 3 of the small pictures; the large ones use the same names without it.
        label = (String(try reader.text(16).dropFirst()), String(try reader.text(16).dropFirst()))

        var muzzles: [Placement] = []
        if var places = chunks.first("GPOF") { for _ in Fitting.allCases { muzzles.append(try Placement(&places)) } }
        self.muzzles = muzzles
        let sets = try chunks.first("GGEO").map { reader throws(FormatError) in try PartSets(reader, recordSize: 100) }
        parts = sets?.sets.isEmpty == false ? sets : nil

        let shotStart = shot.offset
        let shotKind = Projectile.Kind(rawValue: Int(try shot.u32())) ?? .other, topSpeed = try shot.f32(), gravity = try shot.f32()
        let kinds = DamageKinds(rawValue: try shot.u32())
        var effects: [String?] = [], sounds: [String?] = []
        for i in 0..<4 {
            shot.offset = shotStart + 33 + 26 * i
            effects.append(try shot.file())
            sounds.append(try shot.file())
        }
        projectile = Projectile(kind: shotKind, topSpeed: topSpeed, gravity: gravity, damage: kinds, effects: effects, sounds: sounds,
                                parts: try PartSets(shotParts, recordSize: 100).intact)
    }

    private init(handgun: Void) {
        name = ".45 Handgun"
        drawing = ""
        weight = 10  // as gh45.gdf
        (kind, number, damage, health, life, pause, rate, burst) = (.pistol, 1, 45, .max, 2.5, 0, 3, 1)
        (speed, ammunition, spread) = (120, .max, 0.2)
        (flash, sound, soundGoesOn, label) = (nil, "h45ch.wav", true, ("sp_empty_on", "sp_empty_off"))
        (muzzles, parts) = ([], nil)
        // The sounds as in gh45.gdf.
        projectile = Projectile(kind: .pistolBullet, topSpeed: 120, gravity: 0, damage: .fire,
                                effects: ["xbulg1.xdf", "xbulc1.xdf", "xbulb1.xdf", "xbulb1.xdf"], sounds: [nil, "hssr1.wav", "hssr2.wav", nil], parts: [])
    }

    /// What the driver holds out of the window. It is in no file, the game makes it up itself (0x46e6e0). It never
    /// runs out.
    public static let handgun = WeaponDefinition(handgun: ())

    public func muzzle(_ fitting: Fitting) -> Placement? { muzzles.isEmpty ? nil : muzzles[fitting.rawValue - 1] }

    /// The model seen from close by. Two parts in a turret: the foot, and the gun fixed to it.
    public func model(_ fitting: Fitting) -> [Part] {
        let set = (fitting.rawValue - 1) * 3
        guard let parts, parts.sets.indices.contains(set) else { return [] }
        return parts.sets[set].compactMap(\.self)
    }
}

extension ByteReader {
    /// A file name, nil where it says that there is none.
    fileprivate mutating func file() throws(FormatError) -> String? {
        let name = try text(13)
        return name.isEmpty || name.lowercased().hasPrefix("null") ? nil : name.lowercased()
    }
}

/// Equipment besides weapons, by its number in .VCF files.
public enum Special: Int, Sendable, CaseIterable {
    case none, radarJammer, nitrous, blower, exhaust, structo, curb, mud, heated, cupholder, dashMary, tyreCover

    /// Its name in the pictures of the instruments, without "_on" or "_off".
    public var label: String {
        ["sp_empty", "radar", "nitrous", "blower", "xaust", "structo", "curb", "mud", "heated", "cuphldr", "dash_mary", "tire_covr"][rawValue]
    }

    /// How often it can be used (0x467760).
    public var uses: Int {
        switch self {
        case .none: 0
        case .nitrous: 3
        case .radarJammer: 5
        default: 1
        }
    }
}
