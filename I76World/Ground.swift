import I76Formats
import simd

/// Everything a car can stand on: the terrain, and the scenery that is made for driving, such as bridges and ramps.
public struct Ground: Sendable {
    public struct Contact: Sendable {
        public var height: Double
        public var normal: SIMD3<Float>
    }

    /// The faces of an object that cars can drive on, corners clockwise seen from outside. Those that face down or
    /// sideways are left out.
    public struct Deck: Sendable {
        /// Index into `MissionScene.instances`.
        public var instance: Int
        /// The part of the object's file, which breaks by itself. Nil for the object as a whole.
        public var part: Int?
        public var intact: [[SIMD3<Float>]]
        /// What is left once it is broken.
        public var broken: [[SIMD3<Float>]]

        public init(instance: Int, part: Int? = nil, intact: [[SIMD3<Float>]], broken: [[SIMD3<Float>]] = []) {
            self.instance = instance
            self.part = part
            self.intact = intact
            self.broken = broken
        }
    }

    /// A flat face of an object that a car can drive on.
    struct Floor: Sendable {
        let corners: [SIMD3<Double>]
        let normal: SIMD3<Double>
        let instance: Int
        /// The instance and the part of its file, -1 for the object as a whole.
        let owner: SIMD2<Int>
        let onlyBroken: Bool

        /// Nil for faces that are too steep or face down, as in the original.
        init?(_ points: [SIMD3<Float>], of instance: Int, part: Int?, onlyBroken: Bool) {
            self.instance = instance
            owner = SIMD2(instance, part ?? -1)
            self.onlyBroken = onlyBroken
            let points = points.map { SIMD3<Double>($0) }
            var sum = SIMD3<Double>.zero
            // Corners run clockwise seen from outside.
            for i in points.indices.dropFirst().dropLast() { sum += simd_cross(points[i] - points[0], points[i + 1] - points[0]) }
            guard simd_length(sum) > 1e-6 else { return nil }
            normal = simd_normalize(sum)
            guard normal.y > 0.4 else { return nil }
            corners = points
        }

        func height(x: Double, z: Double) -> Double? {
            var inside = false
            var a = corners[corners.count - 1]
            for b in corners {
                if (a.z > z) != (b.z > z), x < a.x + (z - a.z) / (b.z - a.z) * (b.x - a.x) { inside.toggle() }
                a = b
            }
            guard inside else { return nil }
            let p = corners[0]
            return p.y - ((x - p.x) * normal.x + (z - p.z) * normal.z) / normal.y
        }
    }

    public let terrain: Terrain
    public let surfaces: [Mission.Surface]
    private let floors: [Floor]
    private let grid: [SIMD2<Int>: [Int]]
    /// Instances and parts as in `Floor.owner`.
    private var broken: Set<SIMD2<Int>> = []
    private static let gridSize = 32.0

    public var floorCount: Int { floors.count { !$0.onlyBroken } }

    public init(terrain: Terrain, surfaces: [Mission.Surface], decks: [Deck] = []) {
        precondition(surfaces.count == 8)
        self.terrain = terrain
        self.surfaces = surfaces
        floors = decks.flatMap { deck in
            deck.intact.compactMap { Floor($0, of: deck.instance, part: deck.part, onlyBroken: false) }
                + deck.broken.compactMap { Floor($0, of: deck.instance, part: deck.part, onlyBroken: true) }
        }
        var grid: [SIMD2<Int>: [Int]] = [:]
        for (i, floor) in floors.enumerated() {
            let low = floor.corners.reduce(floor.corners[0], simd_min), high = floor.corners.reduce(floor.corners[0], simd_max)
            for z in Ground.cell(low.z)...Ground.cell(high.z) {
                for x in Ground.cell(low.x)...Ground.cell(high.x) { grid[SIMD2(x, z), default: []].append(i) }
            }
        }
        self.grid = grid
    }

    private static func cell(_ v: Double) -> Int { Int((v / gridSize).rounded(.down)) }

    /// - Parameter parts: of the object's file; nil for the object as a whole.
    mutating func breakFloors(of instance: Int, parts: [Int]?) {
        for part in parts ?? [-1] { broken.insert(SIMD2(instance, part)) }
    }

    /// The decks of bridges as cross sections from one end to the other. Both ends meet the terrain.
    var bridges: [[(left: SIMD2<Double>, right: SIMD2<Double>)]] {
        let flat = Dictionary(grouping: floors.filter { !$0.onlyBroken && $0.normal.y > 0.9 }, by: \.instance)
        return flat.sorted { $0.key < $1.key }.compactMap { _, floors in
            // Along the longest edge.
            let edges = floors.flatMap { floor in floor.corners.indices.map { floor.corners[$0] - floor.corners[($0 + 1) % floor.corners.count] } }
            guard let longest = edges.map({ SIMD2($0.x, $0.z) }).max(by: { simd_length_squared($0) < simd_length_squared($1) }), simd_length(longest) > 1 else { return nil }
            let way = simd_normalize(longest), side = SIMD2(way.y, -way.x), corners = floors.flatMap(\.corners)
            let along = corners.map { simd_dot(SIMD2($0.x, $0.z), way) }, across = corners.map { simd_dot(SIMD2($0.x, $0.z), side) }
            let (start, end, left, right) = (along.min()!, along.max()!, across.min()!, across.max()!)
            guard end - start > 20, end - start > 1.5 * (right - left), right - left > 5 else { return nil }
            for (at, out) in [(start, -1.0), (end, 1.0)] {
                let p = way * (at - out) + side * (left + right) / 2, beyond = p + way * (4 * out)
                guard let deck = floors.compactMap({ $0.height(x: p.x, z: p.y) }).max(), let land = terrain.height(x: beyond.x, z: beyond.y), abs(deck - Double(land)) < 2 else { return nil }
            }
            let count = Int((end - start) / 10) + 1
            return (0...count).map { k in
                let at = way * (start + (end - start) * Double(k) / Double(count))
                return (at + side * left, at + side * right)
            }
        }
    }

    public func surface(x: Double, z: Double) -> Mission.Surface { surfaces[terrain.kind(x: x, z: z)] }

    /// What lies under a point. Like the original it prefers the highest face within 3 metres above or below, then the
    /// highest face further down, and the terrain last.
    public func contact(_ p: SIMD3<Double>) -> Contact {
        var near: (height: Double, floor: Int)?, below: (height: Double, floor: Int)?
        for i in grid[SIMD2(Ground.cell(p.x), Ground.cell(p.z))] ?? [] {
            guard broken.contains(floors[i].owner) == floors[i].onlyBroken, let height = floors[i].height(x: p.x, z: p.z) else { continue }
            if abs(height - p.y) < 3, height > near?.height ?? -.infinity { near = (height, i) }
            if height < p.y, height > below?.height ?? -.infinity { below = (height, i) }
        }
        if let found = near ?? below { return Contact(height: found.height, normal: SIMD3<Float>(floors[found.floor].normal)) }
        return terrain.contact(x: p.x, z: p.z)
    }
}
