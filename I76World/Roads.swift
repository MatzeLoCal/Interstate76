import I76Formats
import simd

/// Builds the road surfaces. Every segment between two cross sections carries one picture; ten of them repeat.
enum Roads {
    /// Pictures by surface. Paved roads alternate between a plain and a striped one. The original swaps these for a
    /// second set beyond 60 metres; here the GPU scales the near set down instead.
    static let pictures: [[String]] = [
        (1...5).flatMap { ["r2anr_\($0)1", "r2ayr_\($0)1"] },
        (1...5).map { "r2dnr_\($0)7" },
        (1...5).map { "r2wnr_\($0)9" },
    ]

    /// How far a road lies above the ground.
    private static let lift: Float = 0.03
    private static let columns = 4
    private static let longestRow: Float = 2.5

    static func build(_ roads: [Mission.Road], on terrain: Terrain) -> Model {
        var model = Model()
        for road in roads {
            let names = pictures[road.surface]
            for (i, (near, far)) in zip(road.edges, road.edges.dropFirst()).enumerated() {
                let name = names[i % names.count]
                var mesh = model.meshes[name] ?? Mesh()
                add(near, far, on: terrain, to: &mesh)
                model.meshes[name] = mesh
            }
        }
        return model
    }

    /// One segment, divided finely enough to follow the ground.
    private static func add(_ near: (left: SIMD2<Float>, right: SIMD2<Float>), _ far: (left: SIMD2<Float>, right: SIMD2<Float>),
                            on terrain: Terrain, to mesh: inout Mesh) {
        let length = max(simd_distance(near.right, far.right), simd_distance(near.left, far.left))
        let rows = max(1, min(64, Int((length / longestRow).rounded(.up))))
        let first = UInt32(mesh.vertices.count)
        for row in 0...rows {
            let v = Float(row) / Float(rows)
            let right = simd_mix(near.right, far.right, SIMD2(repeating: v)), left = simd_mix(near.left, far.left, SIMD2(repeating: v))
            for column in 0...columns {
                let u = Float(column) / Float(columns)
                let p = simd_mix(left, right, SIMD2(repeating: u))
                mesh.vertices.append(Vertex(position: SIMD3(p.x, (terrain.height(x: p.x, z: p.y) ?? 0) + lift, p.y),
                                            normal: SIMD3(0, 1, 0), uv: SIMD2(1 - u, v)))
            }
        }
        let stride = UInt32(columns + 1)
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = first + row * stride + column, b = a + 1, c = a + stride, d = c + 1
                mesh.indices += [a, c, b, b, c, d]
            }
        }
    }
}
