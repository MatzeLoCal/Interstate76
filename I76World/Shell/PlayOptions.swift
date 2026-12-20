/// The Play Options of the original's pad (`i76shell.dll` 0x10014270): five switches that change the game, one that does
/// nothing, and the difficulty. The original keeps them in I76PLYR.DEF, the switches at +0x58 and the difficulty at +0x5c;
/// `i76.exe` reads them at 0x654b98 and 0x654b9c. What each does is in Claude/Docs/OPTIONS.md.
public struct PlayOptions: Codable, Equatable, Sendable {
    public struct Switches: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        /// Arcade Phys.: the player's car turns no tighter than its wheels hold, so it neither drifts nor skids, and it is
        /// turned back onto its wheels when it comes to rest on its roof instead of being wrecked (0x438f06).
        public static let arcade = Switches(rawValue: 1)
        /// No Salv. Manag.: nothing is salvaged, and each mission of the trip begins in a new car of its own, `vpptNN`.
        public static let noSalvage = Switches(rawValue: 2)
        /// Unlim. Ammo: the player's weapons never run out (0x4a418b).
        public static let ammunition = Switches(rawValue: 4)
        /// Unlim. Armor: nothing gets through the player's armour, and the armour itself stays whole (0x4659d9).
        public static let armour = Switches(rawValue: 8)
        /// Unlim. Chas. Rein.: collisions and rough ground do the player's car no harm (0x4658fe).
        public static let chassis = Switches(rawValue: 0x10)
        /// Unlim. Wiper Fluid: `i76.exe` never asks for it.
        public static let wiperFluid = Switches(rawValue: 0x20)

        /// Those that keep a won mission from counting for the trip (0x495226).
        public static let cheats: Switches = [.ammunition, .armour, .chassis]
    }

    public enum Difficulty: Int, Codable, CaseIterable, Sendable {
        case wimp, champion, badass

        /// As the pad writes them (0x100471f0).
        public var name: String { ["Wimp", "Champion", "Badass"][rawValue] }
        /// The damage done by the player's weapons, the handgun left out, is multiplied by this (0x4a76e7, 0x4443a8).
        public var damageFactor: Float { [2, 1, 0.75][rawValue] }
        /// The next one, as a click on the pad's line goes round (0x10014250).
        public var next: Difficulty { Difficulty(rawValue: (rawValue + 1) % 3)! }
    }

    public var switches: Switches
    public var difficulty: Difficulty

    /// The shell's own values, for when there is no player file (0x100477a0).
    public init(switches: Switches = [], difficulty: Difficulty = .champion) {
        self.switches = switches
        self.difficulty = difficulty
    }

    /// From I76PLYR.DEF, as the shell reads it (0x10016f70). Nil if the file is too short.
    public init?(playerFile bytes: [UInt8]) {
        guard bytes.count >= 0x5d else { return nil }
        let raw = (0..<4).reduce(0) { $0 | Int(bytes[0x58 + $1]) << (8 * $1) }
        self.init(switches: Switches(rawValue: raw), difficulty: Difficulty(rawValue: Int(bytes[0x5c])) ?? .champion)
    }

    public func has(_ switches: Switches) -> Bool { self.switches.isSuperset(of: switches) }
    /// A won mission does not count for the trip.
    public var isCheating: Bool { !switches.isDisjoint(with: Switches.cheats) }
}
