import I76Formats
import simd

/// The ground of a mission: 80x80 zones of 640 metres, many of them empty.
public struct Terrain: Sendable {
    public static let cell: Float = 5
    public static let zoneSize = Float(TerrainBlocks.side) * cell

    public let zones: [Int?]
    private let blocks: TerrainBlocks

    public init(zones: [Int?], blocks: TerrainBlocks) throws {
        guard zones.count == Mission.mapSize * Mission.mapSize, zones.allSatisfy({ ($0 ?? 0) < blocks.count }) else {
            throw FormatError.corrupt("the mission's map does not fit its terrain file")
        }
        self.zones = zones
        self.blocks = blocks
    }

    /// Zones that have ground, as (x, z) in the 80x80 map.
    public var usedZones: [SIMD2<Int>] {
        zones.indices.filter { zones[$0] != nil }.map { SIMD2($0 % Mission.mapSize, $0 / Mission.mapSize) }
    }

    /// Height of a sample given by its position in the whole map, counted in cells. Nil where there is no ground.
    public func sample(_ x: Int, _ z: Int) -> Float? {
        let side = TerrainBlocks.side, extent = Mission.mapSize * side
        guard x >= 0, z >= 0, x < extent, z < extent, let block = zones[z / side * Mission.mapSize + x / side] else { return nil }
        return blocks.height(block: block, x: x % side, z: z % side)
    }

    /// Heights of the four samples around a position, and where between them it lies. Nil where there is no ground.
    private func corners(_ x: Double, _ z: Double) -> (h00: Float, h10: Float, h01: Float, h11: Float, u: Float, v: Float)? {
        let cx = x / Double(Terrain.cell), cz = z / Double(Terrain.cell)
        guard abs(cx) < 1e6, abs(cz) < 1e6 else { return nil }
        let fx = cx.rounded(.down), fz = cz.rounded(.down)
        let ix = Int(fx), iz = Int(fz)
        guard let h00 = sample(ix, iz) else { return nil }
        return (h00, sample(ix + 1, iz) ?? h00, sample(ix, iz + 1) ?? h00, sample(ix + 1, iz + 1) ?? h00, Float(cx - fx), Float(cz - fz))
    }

    /// Height of the ground at a position in metres. Between the four samples the original blends in both directions,
    /// whatever the drawn triangles look like.
    public func height(x: Double, z: Double) -> Float? {
        guard let c = corners(x, z) else { return nil }
        let near = c.h00 + (c.h10 - c.h00) * c.u, far = c.h01 + (c.h11 - c.h01) * c.u
        return near + (far - near) * c.v
    }

    public func height(x: Float, z: Float) -> Float? { height(x: Double(x), z: Double(z)) }

    /// Height and direction of the ground for driving. The direction is that of one of two triangles per cell, as in the
    /// original. Where there is no ground the original continues at height 0.
    func contact(x: Double, z: Double) -> Ground.Contact {
        guard let c = corners(x, z), let height = height(x: x, z: z) else { return Ground.Contact(height: 0, normal: SIMD3(0, 1, 0)) }
        let slope = c.u >= c.v ? SIMD2(c.h10 - c.h00, c.h11 - c.h10) : SIMD2(c.h11 - c.h01, c.h01 - c.h00)
        return Ground.Contact(height: Double(height), normal: simd_normalize(SIMD3(-slope.x, Terrain.cell, -slope.y)))
    }

    /// The kind of ground at the nearest sample.
    func kind(x: Double, z: Double) -> Int {
        let side = TerrainBlocks.side, extent = Mission.mapSize * side
        let outside = 5
        guard abs(x) < 1e6, abs(z) < 1e6 else { return outside }
        let ix = Int((x / Double(Terrain.cell)).rounded()), iz = Int((z / Double(Terrain.cell)).rounded())
        guard ix >= 0, iz >= 0, ix < extent, iz < extent, let block = zones[iz / side * Mission.mapSize + ix / side] else { return outside }
        return blocks.kind(block: block, x: ix % side, z: iz % side)
    }

    /// Whether the mission says that cars cannot drive there. The same goes for where there is no ground.
    func isBlocked(x: Double, z: Double) -> Bool {
        let side = TerrainBlocks.side, extent = Mission.mapSize * side
        guard abs(x) < 1e6, abs(z) < 1e6 else { return true }
        let ix = Int((x / Double(Terrain.cell)).rounded()), iz = Int((z / Double(Terrain.cell)).rounded())
        guard ix >= 0, iz >= 0, ix < extent, iz < extent, let block = zones[iz / side * Mission.mapSize + ix / side] else { return true }
        return blocks.isBlocked(block: block, x: ix % side, z: iz % side)
    }

    public func normal(_ x: Int, _ z: Int) -> SIMD3<Float> {
        let h = sample(x, z) ?? 0
        let dx = (sample(x + 1, z) ?? h) - (sample(x - 1, z) ?? h)
        let dz = (sample(x, z + 1) ?? h) - (sample(x, z - 1) ?? h)
        return simd_normalize(SIMD3(-dx, 4 * Terrain.cell / 2, -dz))
    }

    /// The triangles of one zone.
    public func mesh(zone: SIMD2<Int>) -> Mesh {
        let side = TerrainBlocks.side
        var mesh = Mesh()
        mesh.vertices.reserveCapacity((side + 1) * (side + 1))
        var solid = [Bool](repeating: false, count: (side + 1) * (side + 1))
        for j in 0...side {
            for i in 0...side {
                let x = zone.x * side + i, z = zone.y * side + j
                let h = sample(x, z)
                solid[j * (side + 1) + i] = h != nil
                // The ground picture repeats every 8 cells.
                mesh.vertices.append(Vertex(position: SIMD3(Float(x) * Terrain.cell, h ?? 0, Float(z) * Terrain.cell),
                                            normal: normal(x, z), uv: SIMD2(Float(i), Float(j)) / 8))
            }
        }
        for j in 0..<side {
            for i in 0..<side {
                let a = j * (side + 1) + i, b = a + 1, c = a + side + 1, d = c + 1
                guard solid[a], solid[b], solid[c], solid[d] else { continue }
                // Split along the flatter diagonal, so that cliffs get straight edges instead of teeth.
                let h = { mesh.vertices[$0].position.y }
                let corners = abs(h(a) - h(d)) < abs(h(b) - h(c)) ? [a, c, d, a, d, b] : [a, c, b, b, c, d]
                mesh.indices += corners.map(UInt32.init)
            }
        }
        return mesh
    }
}
