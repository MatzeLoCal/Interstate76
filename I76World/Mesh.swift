import simd

/// One corner of a triangle, laid out as the GPU reads it.
public struct Vertex: Sendable {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var uv: SIMD2<Float>
    /// Multiplied with the picture, or the whole colour where there is none. The fourth number is 0 or 1 for what glows by
    /// itself and 254 or 255 for what the sun lights. With 0 and 255 the picture has holes where its colour is 255.
    public var color: SIMD4<UInt8>

    public init(position: SIMD3<Float>, normal: SIMD3<Float>, uv: SIMD2<Float>, color: SIMD4<UInt8> = SIMD4(repeating: 255)) {
        self.position = position
        self.normal = normal
        self.uv = uv
        self.color = color
    }
}

public struct Mesh: Sendable {
    public var vertices: [Vertex] = []
    public var indices: [UInt32] = []

    public init() {}
}

/// An object ready for drawing: one mesh per picture. The empty name stands for plain colours, and one that ends in
/// ".tmt" for pictures that play by themselves: see `MissionScene.films`.
public struct Model: Sendable {
    /// A part that stands upright at its place and always turns to the viewer, who looks along its z axis.
    public struct Facing: Sendable {
        public var place: SIMD3<Float>
        public var meshes: [String: Mesh] = [:]
    }

    public var meshes: [String: Mesh] = [:]
    public var facing: [Facing] = []

    public init() {}

    var isEmpty: Bool { meshes.isEmpty && facing.isEmpty }

    /// Whether it lies on the ground like a picture, as road junctions, oil and fire do.
    public var isFlat: Bool {
        guard facing.isEmpty, let (low, high) = bounds else { return false }
        return high.y - low.y < 0.02 && min(high.x - low.x, high.z - low.z) > 1
    }

    mutating func add(_ other: Model, at transform: Transform) {
        for (picture, added) in other.meshes {
            var mesh = meshes[picture] ?? Mesh()
            let first = UInt32(mesh.vertices.count)
            mesh.vertices += added.vertices.map {
                Vertex(position: transform.point($0.position), normal: transform.direction($0.normal), uv: $0.uv, color: $0.color)
            }
            mesh.indices += added.indices.map { $0 + first }
            meshes[picture] = mesh
        }
        facing += other.facing.map { Facing(place: transform.point($0.place), meshes: $0.meshes) }
    }

    public var bounds: (low: SIMD3<Float>, high: SIMD3<Float>)? {
        let points = meshes.values.flatMap(\.vertices).map(\.position)
            + facing.flatMap { part in part.meshes.values.flatMap(\.vertices).map { $0.position + part.place } }
        guard let first = points.first else { return nil }
        return points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }
}

/// A model that moves. Its place has double precision: far from the origin of a map `Float` only knows steps of 4 mm.
public struct MovingInstance: Sendable {
    public var model: Int
    public var position: SIMD3<Double>
    /// Orientation, and the offset from `position`.
    public var turn: Transform
}

/// A model at a place in the world.
public struct Instance: Sendable {
    /// One part of an object that breaks by itself, with the models in the object's space.
    public struct Piece: Sendable {
        public var intact: Int?
        public var broken: Int?
    }

    /// The whole object. Objects with pieces are drawn piece by piece, so that flat ones such as car parks lie on the
    /// ground like other flat things.
    public var model: Int
    /// The model after it was destroyed, for objects that break as a whole. Nil for what cannot be destroyed.
    public var broken: Int?
    public var transform: Transform
    /// The parts of an .SDF object, by their place in the file. Empty for objects that break as a whole.
    public var pieces: [Piece] = []
}

/// What has happened to the scenery since the start of a mission, as indices into `MissionScene.instances`.
public struct SceneryChanges: Sendable {
    /// Destroyed as a whole.
    public var broken: Set<Int> = []
    public var gone: Set<Int> = []
    /// The parts that are broken, by their place in the object's file.
    public var brokenParts: [Int: Set<Int>] = [:]

    public init() {}

    /// Hands over the models to draw.
    public func forEachModel(of instance: Instance, at index: Int, _ body: (Int) -> Void) {
        guard !gone.contains(index) else { return }
        guard !instance.pieces.isEmpty else {
            if let model = broken.contains(index) ? instance.broken : instance.model { body(model) }
            return
        }
        let parts = brokenParts[index]
        for (k, piece) in instance.pieces.enumerated() {
            if let model = parts?.contains(k) == true ? piece.broken : piece.intact { body(model) }
        }
    }

    /// Whether a part of an object, or the object as a whole if it has no parts, is broken.
    public func isBroken(_ index: Int, part: Int?) -> Bool {
        part.map { brokenParts[index]?.contains($0) ?? false } ?? broken.contains(index)
    }
}
