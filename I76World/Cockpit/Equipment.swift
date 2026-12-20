import I76Formats

/// The weapons and specials fitted to a car, in the order of the dashboard.
public struct Equipment: Sendable {
    /// A place for a weapon, with or without one.
    public struct Row: Sendable {
        public var weapon: WeaponDefinition?
        /// Its .GDF file.
        public var file: String?
        public var pointsForward: Bool
        public var mount: CarBody.Mount
    }

    public var rows: [Row] = []
    public var specials: [Special] = []

    /// - Parameter name: of a .VCF file.
    public init(_ name: String, files: GameFiles) throws {
        let configuration = try CarConfiguration(try files.read(name + ".vcf")), body = try CarBody(try files.read(configuration.body))
        let mounts = body.mounts.sorted { (Equipment.rank($0), $0.number) < (Equipment.rank($1), $1.number) }
        rows = try mounts.prefix(5).map { mount in
            // The release lacks a weapon of the milk truck: its place stays empty.
            let file = configuration.weapons[mount.number].flatMap { files.contains($0) ? $0 : nil }
            let weapon = try file.map { try WeaponDefinition(try files.read($0)) }
            return Row(weapon: weapon, file: file?.lowercased(), pointsForward: mount.direction == .front, mount: mount)
        }
        specials = configuration.specials.prefix(3).map { Special(rawValue: $0) ?? .none }
    }

    /// What points forward comes first, what drops things last (0x4a4d50).
    static func rank(_ mount: CarBody.Mount) -> Int {
        switch (mount.kind, mount.direction) {
        case (.side, .front), (.inside, .front): 1
        case (.top, .front), (.turret, .front): 2
        case (.side, .back), (.inside, .back): 3
        case (.dropper, .back): 4
        default: 9
        }
    }
}
