import I76Formats
import simd

/// A part of an object that cars can hit.
public struct Solid: Sendable {
    /// A flat face. Cars hit it from outside only.
    struct Face: Sendable {
        /// Clockwise seen from outside.
        let corners: [SIMD3<Float>]
        let normal: SIMD3<Float>
        /// The two axes along which the face is seen largest.
        private let u: Int
        private let v: Int

        init?(_ corners: [SIMD3<Float>]) {
            var sum = SIMD3<Float>.zero
            for i in corners.indices.dropFirst().dropLast() { sum += simd_cross(corners[i] - corners[0], corners[i + 1] - corners[0]) }
            guard simd_length(sum) > 1e-5 else { return nil }
            self.corners = corners
            normal = simd_normalize(sum)
            let size = abs(normal), largest = size.x >= size.y && size.x >= size.z ? 0 : size.y >= size.z ? 1 : 2
            u = (largest + 1) % 3
            v = (largest + 2) % 3
        }

        /// When a moving point goes through the face, in units of `motion`.
        func entry(of p: SIMD3<Float>, moving motion: SIMD3<Float>) -> Float? {
            let approach = simd_dot(normal, motion), distance = simd_dot(normal, p - corners[0])
            guard approach < -0.0001, distance >= 0 else { return nil }
            let t = -distance / approach, hit = p + motion * t
            var inside = false, a = corners[corners.count - 1]
            for b in corners {
                if (a[v] > hit[v]) != (b[v] > hit[v]), hit[u] < a[u] + (hit[v] - a[v]) / (b[v] - a[v]) * (b[u] - a[u]) { inside.toggle() }
                a = b
            }
            return inside ? t : nil
        }
    }

    struct Edge: Sendable, Hashable { let a: SIMD3<Float>, b: SIMD3<Float> }

    enum Shape: Sendable {
        case box
        case mesh([Face], [Edge])
        /// Times the radius of the part.
        case ball(Float)
    }

    /// Place in the object. The other values are in the part's own space.
    private(set) var place: Transform
    let shape: Shape
    let low: SIMD3<Float>
    let high: SIMD3<Float>
    /// The kind of the part in its .SDF file; nil where the object's own kind stands for it.
    public internal(set) var kind: Int?
    /// The damage that the part takes before its object breaks. Nil where the object's health stands for it.
    public internal(set) var health: Int?
    /// Shots and cars do it no harm: parts of other kinds than 2, 3, 11, 12 and 92, such as awnings, doors and lots,
    /// have no damage of their own in the original (the class table at 0x4f76e0, 0x458b60).
    public internal(set) var isHarmless = false
    /// The part of the object's .SDF file, by its place there. Nil where the object is not made of parts.
    public internal(set) var part: Int?
    var middle: SIMD3<Float> { (low + high) / 2 }
    var radius: Float { simd_distance(low, high) / 2 }

    /// Of a box around it, in the object.
    var corners: [SIMD3<Float>] {
        (0..<8).map {
            let corner = SIMD4($0 & 1 == 0 ? low.x : high.x, $0 & 2 == 0 ? low.y : high.y, $0 & 4 == 0 ? low.z : high.z, 1), p = place * corner
            return SIMD3(p.x, p.y, p.z)
        }
    }

    /// The same part elsewhere in its object.
    func moved(by way: SIMD3<Float>) -> Solid {
        var solid = self
        solid.place.columns.3 += SIMD4(way, 0)
        return solid
    }

    /// A box in the object's own space.
    public init(low: SIMD3<Float>, high: SIMD3<Float>) {
        place = matrix_identity_float4x4
        shape = .box
        self.low = low
        self.high = high
    }

    /// Nil for a part that nothing can hit.
    init?(_ geometry: Geometry, at place: Transform, as solidity: Part.Solidity) {
        guard let first = geometry.positions.first else { return nil }
        self.place = place
        low = geometry.positions.reduce(first, simd_min)
        high = geometry.positions.reduce(first, simd_max)
        switch solidity {
        case .standard, .none: return nil
        case .box: shape = .box
        case .ball: shape = .ball(1)
        case .smallBall: shape = .ball(0.75)
        case .mesh:
            var faces: [Face] = [], edges: Set<Edge> = []
            for face in geometry.faces where face.corners.count >= 3 {
                let corners = face.corners.reversed().map { geometry.positions[$0.position] }
                if let face = Face(corners) { faces.append(face) }
                for (a, b) in zip(corners, corners.dropFirst() + [corners[0]]) where !edges.contains(Edge(a: b, b: a)) { edges.insert(Edge(a: a, b: b)) }
            }
            guard geometry.positions.count > 2, !faces.isEmpty else { return nil }
            shape = .mesh(faces, edges.sorted { ($0.a.x, $0.a.y, $0.a.z, $0.b.x, $0.b.y, $0.b.z) < ($1.a.x, $1.a.y, $1.a.z, $1.b.x, $1.b.y, $1.b.z) })
        }
    }
}
