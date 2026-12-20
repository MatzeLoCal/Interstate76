/// An .MSN file: the map, roads and objects of one mission.
public struct Mission: Sendable {
    public struct World: Sendable {
        public var introVideos: [String]
        public var palette: String
        /// File that says how each palette colour looks at each light level.
        public var lightTable: String
        public var sky: String
        public var horizonScenery: String
        public var ground: String
        public var horizon: String
        /// Hour of the day, 0 to 23. It sets the light.
        public var hour: Int
        /// File with the goals of the mission; empty for multiplayer maps.
        public var assignment: String
        /// The eight kinds of ground; see `TerrainBlocks.kind`.
        public var surfaces: [Surface]
        /// The track of the game's CD that plays during the mission (0x4b8a10). Track 1 holds data, so those missions
        /// are silent. The GOG release has the tracks as music/2.mp3 to 17.mp3.
        public var musicTrack = 0
        /// The picture of the area that the M key shows (0x4b8b8f, 0x49cdf0), such as zmap6t01.map.
        public var map = ""
    }

    /// How one kind of ground drives.
    public struct Surface: Sendable, Equatable {
        public var grip: Float
        public var rollingResistance: Float
        public var bumpiness: Float
        /// Damage per second to cars that drive over it fast.
        public var wear: Int

        public init(grip: Float, rollingResistance: Float, bumpiness: Float, wear: Int = 0) {
            self.grip = grip
            self.rollingResistance = rollingResistance
            self.bumpiness = bumpiness
            self.wear = wear
        }
    }

    public struct Road: Sendable {
        /// 0 paved, 1 and 2 unpaved.
        public var surface: Int
        /// Left and right edge (x, z) of each cross section, seen along the road. The height is that of the ground.
        public var edges: [(left: SIMD2<Float>, right: SIMD2<Float>)]

        public init(surface: Int, edges: [(left: SIMD2<Float>, right: SIMD2<Float>)]) { (self.surface, self.edges) = (surface, edges) }
    }

    public struct Object: Sendable {
        public var label: String
        /// The label with the bits that tell objects with the same one apart.
        public var mark: UInt64
        public var placement: Placement
        /// 1 for cars, other numbers for buildings, signs and so on. Cars can drive onto 11 (all of it) and 12 (the parts made for it).
        public var kind: Int
        public var isPlayer: Bool
        /// 0 for things and for cars that take no side, 1 for the player's side, 2 and 3 for opponents.
        public var side: Int
    }

    public static let mapSize = 80

    public let world: World
    /// File that holds the ground heights.
    public let terrain: String
    /// For each of the 80x80 zones (row by row along z) the block in the terrain file, or nil where there is no ground.
    public let zones: [Int?]
    public let roads: [Road]
    public let objects: [Object]
    /// Nil for multiplayer maps.
    public let script: Script?

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        func section(_ tag: String) throws(FormatError) -> [Chunk] {
            guard let chunk = chunks.first(where: { $0.tag == tag }) else { throw .corrupt("mission without \(tag)") }
            return try chunk.children
        }

        guard var reader = try section("WDEF").first("WRLD") else { throw .corrupt("mission without WRLD") }
        let start = reader.offset
        func field(_ offset: Int, _ size: Int = 13) throws(FormatError) -> String {
            reader.offset = start + offset
            return try reader.text(size)
        }
        var world = World(introVideos: [try field(0x04), try field(0x11)], palette: try field(0x1E), lightTable: try field(0x2B), sky: try field(0x52),
                      horizonScenery: try field(0x5F), ground: try field(0x6C), horizon: try field(0x86), hour: {
            reader.offset = start + 0x93
            return Int((try? reader.u32()) ?? 12) % 24
        }(), assignment: try field(0x45), surfaces: [])
        world.map = try field(0x79)
        reader.offset = start
        world.musicTrack = Int(try reader.u32())
        reader.offset = start + 0x97
        for _ in 0..<8 {
            var surface = Surface(grip: try reader.f32(), rollingResistance: try reader.f32(), bumpiness: try reader.f32())
            try reader.skip(4)  // always 0
            surface.wear = Int(try reader.u32())
            world.surfaces.append(surface)
        }
        self.world = world

        let terrainChunks = try section("TDEF")
        guard var map = terrainChunks.first("ZMAP"), var zone = terrainChunks.first("ZONE") else { throw .corrupt("mission without ZMAP or ZONE") }
        try map.skip(1)
        zones = try map.block(Mission.mapSize * Mission.mapSize).map { $0 == 255 ? nil : Int($0) }
        try zone.skip(1)
        terrain = try zone.text(min(13, zone.remaining))

        var roads: [Road] = []
        for chunk in try section("RDEF") where chunk.tag == "RSEG" {
            var reader = chunk.reader
            let surface = Int(try reader.u32()), count = try reader.count(recordSize: 24)
            var edges: [(left: SIMD2<Float>, right: SIMD2<Float>)] = []
            for _ in 0..<count {
                let a = try reader.vector(), b = try reader.vector()
                edges.append((SIMD2(a.x, a.z), SIMD2(b.x, b.z)))
            }
            roads.append(Road(surface: surface % 3, edges: edges))
        }
        self.roads = roads

        var objects: [Object] = []
        for chunk in try section("ODEF") where chunk.tag == "OBJ" {
            var reader = chunk.reader
            let start = reader.offset
            // The top bits of the eight letters number the objects that share a label.
            let label = String(gameText: try reader.block(8).map { $0 & 0x7F }).lowercased()
            reader.offset = start
            let mark = try reader.mark()
            let placement = try Placement(&reader)
            reader.offset = start + 92
            let kind = Int(try reader.u32())
            let flags = try reader.u16(), side = Int(try reader.u16() & 7)
            objects.append(Object(label: label, mark: mark, placement: placement, kind: kind, isPlayer: kind == 1 && flags & 0x10 != 0, side: side))
        }
        self.objects = objects
        if let reader = try section("ADEF").first("FSM"), reader.remaining > 0 { script = try Script(reader) } else { script = nil }
    }
}

/// A .TER file: blocks of 128x128 ground samples, 5 metres apart.
public struct TerrainBlocks: Sendable {
    public static let side = 128

    private let samples: [UInt16]
    public var count: Int { samples.count / (TerrainBlocks.side * TerrainBlocks.side) }

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let blockSize = TerrainBlocks.side * TerrainBlocks.side * 2
        guard !bytes.isEmpty, bytes.count % blockSize == 0 else { throw .corrupt("TER size \(bytes.count) is not whole blocks") }
        samples = (0..<bytes.count / 2).map { UInt16(bytes[$0 * 2]) | UInt16(bytes[$0 * 2 + 1]) << 8 }
    }

    private func sample(_ block: Int, _ x: Int, _ z: Int) -> UInt16 { samples[(block * TerrainBlocks.side + z) * TerrainBlocks.side + x] }

    /// Height in metres.
    public func height(block: Int, x: Int, z: Int) -> Float { Float(sample(block, x, z) & 0xFFF) * 0.1 }

    /// Cars cannot drive here. Drivers of the original look for a way around.
    public func isBlocked(block: Int, x: Int, z: Int) -> Bool { sample(block, x, z) & 0x1000 != 0 }

    /// The kind of ground, 0 to 7: an index into the mission's surfaces.
    public func kind(block: Int, x: Int, z: Int) -> Int { Int(sample(block, x, z) >> 13) }
}
