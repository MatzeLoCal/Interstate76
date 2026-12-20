/// The engines, brakes and suspensions a car can be fitted with (compnent.cdf), and the table that says which engine
/// a car's engine number stands for (engsnd.dat).
public struct PartsCatalogue: Sendable {
    public struct Engine: Sendable, Equatable {
        /// How much damage it takes until it is broken. The same goes for the others.
        public var health: Int
        /// Watts.
        public var power: Float
        public var weight: Float
    }

    public struct Brakes: Sendable, Equatable {
        public var health: Int
        public var strength: Float
        public var weight: Float
    }

    public struct Suspension: Sendable, Equatable {
        public var health: Int
        /// Multiplies the grip in curves.
        public var stiffness: Float
        public var weight: Float
    }

    /// What a car with an engine number sounds like (a line of engsnd.dat).
    public struct EngineSound: Sendable, Equatable {
        /// The loop of the running engine; nil for none.
        public var loop: String?
        /// Its pitch follows the revolutions (0x424ca0).
        public var revs: Bool
        public var horn: String?
        /// The starter, for an engine that is whole, damaged and badly damaged, and how long each takes.
        public var starts: [(sound: String?, seconds: Float)]

        public static func == (a: EngineSound, b: EngineSound) -> Bool {
            a.loop == b.loop && a.revs == b.revs && a.horn == b.horn && a.starts.map(\.sound) == b.starts.map(\.sound) && a.starts.map(\.seconds) == b.starts.map(\.seconds)
        }
    }

    public let engines: [Engine]
    public let brakes: [Brakes]
    public let suspensions: [Suspension]
    /// What the game calls them, in the order of the lists above (NTBL, BTBL, STBL), such as "305ci  V-8".
    public let engineNames: [String]
    public let brakeNames: [String]
    public let suspensionNames: [String]
    private let engineNumbers: [Int: Int]
    private let engineSounds: [Int: EngineSound]

    public init(components: [UInt8], engineTable: [UInt8]) throws(FormatError) {
        var engines: [Engine] = [], brakes: [Brakes] = [], suspensions: [Suspension] = []
        var names: [String: [String]] = [:]
        for chunk in try Chunk.file(components) {
            var reader = chunk.reader
            switch chunk.tag {
            case "NTBL", "BTBL", "STBL":
                let count = Int(try reader.u32())
                names[chunk.tag] = try (0..<count).map { _ throws(FormatError) in try reader.text(16) }
            case "ENGN":
                engines.append(Engine(health: Int(try reader.u32()), power: try reader.f32(), weight: try reader.f32()))
            case "BRAK":
                brakes.append(Brakes(health: Int(try reader.u32()), strength: try reader.f32(), weight: try reader.f32()))
            case "SUSP":
                let health = Int(try reader.u32()), stiffness = try reader.f32()
                try reader.skip(4)  // armour
                suspensions.append(Suspension(health: health, stiffness: stiffness, weight: try reader.f32()))
            default: continue
            }
        }
        guard !engines.isEmpty, !brakes.isEmpty, !suspensions.isEmpty else { throw .corrupt("parts catalogue without engines, brakes or suspensions") }
        self.engines = engines
        self.brakes = brakes
        self.suspensions = suspensions
        func list(_ tag: String, _ count: Int) -> [String] { (0..<count).map { names[tag]?.indices.contains($0) == true ? names[tag]![$0] : "" } }
        engineNames = list("NTBL", engines.count)
        brakeNames = list("BTBL", brakes.count)
        suspensionNames = list("STBL", suspensions.count)

        var numbers: [Int: Int] = [:], sounds: [Int: EngineSound] = [:]
        for line in String(gameText: engineTable).split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count > 2, let number = Int(fields[0]), let engine = Int(fields[1]), engines.indices.contains(engine) else { continue }
            numbers[number] = engine
            guard fields.count >= 11 else { continue }
            func sound(_ i: Int) -> String? { fields[i].uppercased() == "NONE" ? nil : fields[i].lowercased() }
            sounds[number] = EngineSound(loop: sound(3), revs: fields[2] == "1", horn: sound(4),
                                         starts: [5, 7, 9].map { (sound($0), Float(fields[$0 + 1]) ?? 0) })
        }
        engineNumbers = numbers
        engineSounds = sounds
    }

    public func engine(number: Int) -> Engine? { engineNumbers[number].map { engines[$0] } }
    /// The place in `engines` of the engine a car's engine number stands for. The tank's number 4 is the first engine.
    public func component(ofEngine number: Int) -> Int? { engineNumbers[number] }
    public func engineSound(number: Int) -> EngineSound? { engineSounds[number] }
}
