import I76Formats
import simd

/// A car in pieces, so that its wheels can turn on their own and each of its sides can show what it has been through.
public struct CarModel: Sendable {
    public struct Wheel: Sendable {
        public var model = Model()
        /// With a flat tyre: standing, rolling slowly and fast. The model shows the side that lies on the ground, so it does
        /// not turn; its pictures do.
        public var flat: [Model] = []
        public var place: Transform
    }

    /// What never changes.
    public var rest = Model()
    /// Front, left, right, back and top, each in four states from whole to badly damaged.
    public var sides = [[Model]](repeating: [Model](repeating: Model(), count: 4), count: 5)
    public var wreck = Model()
    /// Six places as in `CarBody.wheelPlaces`.
    public var wheels: [Wheel?] = []
    /// What may fly off, each with its place in the car.
    public var pieces: [(model: Model, place: Transform)] = []
    /// How far behind the middle of the car its smoke rises, as a negative number.
    public var smoke: Float = 0

    /// The body when it is new.
    public var body: Model {
        var body = rest
        for side in sides { body.add(side[0], at: matrix_identity_float4x4) }
        return body
    }
}

/// Puts the parts of scenery and cars together into models.
public struct ModelBuilder {
    private let files: GameFiles
    private var geometries: [String: Geometry] = [:]
    private var tables: [String: TextureTable] = [:]
    /// Pictures named by a mesh or paint job that the installation does not have.
    public private(set) var missing: Set<String> = []
    /// The tables among the pictures of the models so far that play by themselves.
    public var films: [String: Film] {
        tables.compactMapValues { table in table.speed.map { Film(pictures: Array(table.pictures.prefix(table.row)), speed: $0) } }
    }

    public init(files: GameFiles) { self.files = files }

    private mutating func geometry(_ name: String) throws -> Geometry {
        let key = name.lowercased()
        if let known = geometries[key] { return known }
        let geometry = try Geometry(try files.read(key + ".geo"))
        geometries[key] = geometry
        return geometry
    }

    /// The picture to use, or the name of the table where the pictures play by themselves.
    /// - Parameter state: which picture of a table. 0 is the undamaged surface.
    private mutating func resolve(_ texture: String, paint: CarPaint?, state: Int) throws -> String? {
        var name = texture
        if !name.isEmpty, let paint, name.uppercased().hasPrefix("V"), name.contains(" ") {
            guard let painted = paint.picture(for: name) else { return nil }
            name = painted
        }
        name = name.lowercased()
        if name.hasSuffix(".tmt") {
            guard files.contains(name) else { missing.insert(name); return nil }
            let table = try table(name), pictures = table.pictures
            if table.speed != nil { return name }
            // Some tables name damage pictures that the game does not have. The last one before shows instead.
            let found = pictures.indices.contains(state) ? pictures[...state].last(where: files.containsPicture) : nil
            name = found ?? pictures[0]
        }
        return String(name.prefix { $0 != "." })
    }

    private mutating func table(_ name: String) throws -> TextureTable {
        if let known = tables[name] { return known }
        let table = try TextureTable(try files.read(name))
        tables[name] = table
        return table
    }

    /// The parts that have a mesh, each with its place in the object.
    private mutating func placed(_ parts: [Part]) throws -> [(part: Part, geometry: Geometry, place: Transform)] {
        var places: [String: Transform] = [:], found: [(Part, Geometry, Transform)] = []
        for part in parts {
            let place = (places[part.parent.uppercased()] ?? matrix_identity_float4x4) * Transform(part.placement)
            places[part.geometry.uppercased()] = place
            if let geometry = try existing(part) { found.append((part, geometry, place)) }
        }
        return found
    }

    /// Nil, and noted as missing, where the archive does not have the part's mesh.
    private mutating func existing(_ part: Part) throws -> Geometry? {
        guard files.contains(part.geometry + ".geo") else {
            missing.insert(part.geometry.lowercased() + ".geo")
            return nil
        }
        return try geometry(part.geometry)
    }

    private mutating func add(_ parts: [Part], paint: CarPaint?, state: Int = 0, to model: inout Model) throws {
        let fixed = ModelBuilder.gates(parts).isEmpty ? try placed(parts) : try placed(parts).filter { $0.part.slide == nil }
        for (part, geometry, place) in fixed { try add(part, geometry, at: place, paint: paint, state: state, to: &model) }
    }

    private mutating func add(_ part: Part, _ geometry: Geometry, at place: Transform, paint: CarPaint? = nil, state: Int = 0, to model: inout Model) throws {
        var own = Model()
        for face in geometry.faces { try add(face, of: geometry, at: part.facesViewer ? matrix_identity_float4x4 : place, paint: paint, state: state, to: &own) }
        if part.facesViewer { model.facing.append(Model.Facing(place: place.origin, meshes: own.meshes)) } else { model.add(own, at: matrix_identity_float4x4) }
    }

    private mutating func add(_ face: Geometry.Face, of geometry: Geometry, at place: Transform, paint: CarPaint?, state: Int, to model: inout Model) throws {
        guard face.corners.count >= 3 else { return }
        let key = try resolve(face.texture, paint: paint, state: state) ?? ""
        // Colour 255 is black. Only faces with the flag have holes there.
        let isSolid = !face.hasHoles
        let color = SIMD4(key.isEmpty ? face.color : SIMD3(repeating: 255), face.glows ? (isSolid ? 1 : 0) : (isSolid ? 254 : 255))
        let first = UInt32(model.meshes[key]?.vertices.count ?? 0)
        let vertices = face.corners.map { corner in
            Vertex(position: place.point(geometry.positions[corner.position]),
                   normal: -place.direction(geometry.normals[corner.normal]),  // stored pointing inwards
                   uv: corner.uv, color: color)
        }
        model.meshes[key, default: Mesh()].vertices += vertices
        // Stored counterclockwise as seen from outside; everything drawn here is clockwise.
        for i in 1..<UInt32(face.corners.count - 1) { model.meshes[key]!.indices += [first, first + i + 1, first + i] }
    }

    /// - Parameter parts: `intact` or `broken` of the object's definition. The same goes for the two functions below.
    public mutating func scenery(_ parts: [Part]) throws -> Model {
        var model = Model()
        try add(parts, paint: nil, to: &model)
        return model
    }

    /// The parts that slide open. Those that carry other parts stay where they are.
    private static func gates(_ parts: [Part]) -> [Part] {
        let gates = parts.filter { $0.slide != nil }
        return gates.contains { gate in parts.contains { $0.parent.uppercased() == gate.geometry.uppercased() } } ? [] : gates
    }

    /// An .SDF object part by part. In the original each part is an object of its own that breaks by itself. It then shows
    /// its part of set 1 where it stands (0x4465b0), and so does everything that hangs on it (0x46b220). The places in set 1
    /// say the same in all files, some of them from another parent.
    public struct SceneryParts: Sendable {
        public struct Piece: Sendable {
            /// Empty where the file names no part.
            public var name = ""
            public var kind = 0
            /// The part it hangs on, by its place in the file. Nil for one that stands on the world.
            public var parent: Int?
            /// Empty for a part that slides open, which is a model of its own.
            public var intact = Model()
            public var broken = Model()
            /// Of the intact part, where splinters fly off when it breaks.
            public var middle: SIMD3<Float>?
            /// What goes off, and where.
            public var explosion: (kind: Part.Explosion, place: SIMD3<Float>)?
            /// Faces that cars can drive on.
            public var intactDeck: [[SIMD3<Float>]] = []
            public var brokenDeck: [[SIMD3<Float>]] = []
            /// For a part that slides open: its model, its place in the object, its way there and the time it takes.
            public var gate: (model: Model, place: Transform, way: SIMD3<Float>, time: Float)?
        }

        /// By their place in the file.
        public var pieces: [Piece] = []
        /// What cars hit, each with its way if it slides open.
        public var intactSolids: [(solid: Solid, way: SIMD3<Float>?)] = []
        public var brokenSolids: [Solid] = []
    }

    /// - Parameters:
    ///   - standard: the shape of parts that do not name one.
    ///   - markedDecks: cars drive only on the parts of kind 13, not on all of them.
    public mutating func sceneryParts(_ sets: PartSets, standard: Part.Solidity, markedDecks: Bool) throws -> SceneryParts {
        let intact = sets.sets.first ?? [], broken = sets.sets.count > 1 ? sets.sets[1] : []
        let names = intact.map { $0?.geometry.uppercased() }, hasGates = !ModelBuilder.gates(intact.compactMap(\.self)).isEmpty
        var places: [String: Transform] = [:], result = SceneryParts()
        func solid(_ part: Part, _ geometry: Geometry, at place: Transform, number: Int) -> Solid? {
            guard var solid = Solid(geometry, at: place, as: part.solidity == .standard ? standard : part.solidity) else { return nil }
            solid.part = number
            solid.kind = part.kind
            solid.health = part.health
            // Signs (kind 4) only fly off; that is up to the object.
            solid.isHarmless = ![2, 3, 11, 12, 92].contains(part.kind)
            return solid
        }
        for (i, part) in intact.enumerated() {
            var piece = SceneryParts.Piece()
            defer { result.pieces.append(piece) }
            guard let part else { continue }
            let place = (places[part.parent.uppercased()] ?? matrix_identity_float4x4) * Transform(part.placement)
            places[part.geometry.uppercased()] = place
            piece.name = part.geometry.uppercased()
            piece.kind = part.kind
            piece.parent = names.firstIndex(of: part.parent.uppercased()).flatMap { $0 == i ? nil : $0 }
            if let geometry = try existing(part) {
                let middle = place.point(ModelBuilder.middle(geometry))
                if hasGates, let slide = part.slide {
                    piece.gate = (try mesh(part.geometry), place, place.direction(slide.way), slide.time)
                } else {
                    try add(part, geometry, at: place, to: &piece.intact)
                }
                piece.middle = middle
                piece.explosion = part.explosion.map { ($0, $0 == .named ? place.origin : middle) }
                if !markedDecks || part.kind == 13 { piece.intactDeck = ModelBuilder.faces(of: geometry, at: place) }
                if let found = solid(part, geometry, at: place, number: i) { result.intactSolids.append((found, hasGates ? part.slide.map { place.direction($0.way) } : nil)) }
            }
            guard broken.indices.contains(i), let other = broken[i], let geometry = try existing(other) else { continue }
            try add(other, geometry, at: place, to: &piece.broken)
            if !markedDecks || other.kind == 13 { piece.brokenDeck = ModelBuilder.faces(of: geometry, at: place) }
            if let found = solid(other, geometry, at: place, number: i) { result.brokenSolids.append(found) }
        }
        return result
    }

    /// All faces of a mesh in its place, corners clockwise seen from outside.
    private static func faces(of geometry: Geometry, at place: Transform) -> [[SIMD3<Float>]] {
        geometry.faces.filter { $0.corners.count >= 3 }.map { $0.corners.reversed().map { place.point(geometry.positions[$0.position]) } }
    }

    private static func middle(_ geometry: Geometry) -> SIMD3<Float> {
        guard let first = geometry.positions.first else { return .zero }
        return (geometry.positions.reduce(first, simd_min) + geometry.positions.reduce(first, simd_max)) / 2
    }

    /// A single mesh from the archive.
    public mutating func mesh(_ name: String) throws -> Model {
        var model = Model()
        let geometry = try geometry(name)
        for face in geometry.faces { try add(face, of: geometry, at: matrix_identity_float4x4, paint: nil, state: 0, to: &model) }
        return model
    }

    /// An effect's picture: its edges in metres and one picture per frame.
    public mutating func billboard(_ effect: EffectDefinition) throws -> (low: SIMD2<Float>, high: SIMD2<Float>, pictures: [String]) {
        guard let part = effect.parts.intact.first else { throw FormatError.corrupt("an effect without a picture") }
        let geometry = try geometry(part.geometry)
        guard let first = geometry.positions.first, let name = geometry.faces.first?.texture.lowercased() else { throw FormatError.corrupt("an effect without a picture") }
        let low = geometry.positions.reduce(first, simd_min), high = geometry.positions.reduce(first, simd_max)
        let pictures = name.hasSuffix(".tmt") ? Array(try table(name).pictures.prefix(effect.frames)) : [String(name.prefix { $0 != "." })]
        return (SIMD2(low.x, low.y), SIMD2(high.x, high.y), pictures)
    }

    /// A shot drawn as a picture that faces the viewer: its edges in metres and every picture of its surface's table. A model that
    /// lies flat gives its length and width.
    public mutating func sprite(_ parts: [Part]) throws -> (low: SIMD2<Float>, high: SIMD2<Float>, pictures: [String])? {
        guard let part = parts.first else { return nil }
        let geometry = try geometry(part.geometry)
        guard let first = geometry.positions.first, let texture = geometry.faces.first?.texture.lowercased() else { return nil }
        let low = geometry.positions.reduce(first, simd_min), high = geometry.positions.reduce(first, simd_max)
        let stem = String(texture.prefix { $0 != "." }), table = texture.hasSuffix(".tmt") ? texture : stem + ".tmt"
        let pictures = files.contains(table) ? try self.table(table).pictures.map { String($0.prefix { $0 != "." }) } : [stem]
        let isFlat = high.y - low.y < 0.01
        return (SIMD2(low.x, isFlat ? low.z : low.y), SIMD2(high.x, isFlat ? high.z : high.y), pictures)
    }

    /// The section of the car that a part belongs to (65 to 68), or that of the part it is fixed to.
    private static func sections(_ parts: [Part]) -> [String: Int] {
        var sections: [String: Int] = [:]
        for part in parts {
            sections[part.geometry.uppercased()] = (65...68).contains(part.kind) ? part.kind : sections[part.parent.uppercased()]
        }
        return sections
    }

    /// Which side's damage a face shows: 0 to 4 for front, left, right, back and top.
    private static func side(section: Int?, texture: String) -> Int? {
        switch section {
        case 65: 0
        case 67: 3
        case 68: 4
        case 66: texture.uppercased().hasPrefix("V1 MD LF") ? 1 : texture.uppercased().hasPrefix("V1 MD RT") ? 2 : nil
        default: nil
        }
    }

    public mutating func carInPieces(_ name: String) throws -> CarModel {
        let configuration = try CarConfiguration(try files.read(name + ".vcf"))
        let body = try CarBody(try files.read(configuration.body))
        let paint = files.contains(configuration.paint) ? try CarPaint(try files.read(configuration.paint)) : nil
        var car = CarModel()
        // Each state has its own shape and its own pictures.
        for (state, (shape, picture)) in [(0, 0), (0, 1), (1, 1), (2, 2)].enumerated() {
            let parts = body.parts.sets[shape].compactMap(\.self), sections = ModelBuilder.sections(parts)
            for (part, geometry, place) in try placed(parts) {
                let section = sections[part.geometry.uppercased()]
                // The original takes the back edge of the rear part in that part's own space and goes another metre back.
                if state == 0, part.kind == 67 { car.smoke = geometry.positions.map(\.z).min() ?? 0 }
                for face in geometry.faces {
                    if let side = ModelBuilder.side(section: section, texture: face.texture) {
                        // Only the paint of the sides has pictures of damage.
                        let isPaint = ["FT", "MD", "BK", "TP"].contains(face.texture.uppercased().split(separator: " ").dropFirst().first ?? "")
                        try add(face, of: geometry, at: place, paint: paint, state: isPaint ? picture : 0, to: &car.sides[side][state])
                    } else if state == 0 {
                        try add(face, of: geometry, at: place, paint: paint, state: 0, to: &car.rest)
                    }
                }
            }
        }
        try add(body.parts.sets[3].compactMap(\.self), paint: paint, state: 3, to: &car.wreck)
        for (i, place) in body.wheelPlaces.enumerated() {
            guard let place, let name = configuration.wheels[i / 2] else { car.wheels.append(nil); continue }
            let definition = try WheelDefinition(try files.read(name))
            var wheel = CarModel.Wheel(place: Transform(place))
            try add(i % 2 == 0 ? definition.right : definition.left, paint: nil, to: &wheel.model)
            for state in [0, 12, 24] {
                var flat = Model()
                try add(i % 2 == 0 ? definition.flatRight : definition.flatLeft, paint: nil, state: state, to: &flat)
                wheel.flat.append(flat)
            }
            car.wheels.append(wheel)
        }
        for piece in body.pieces where files.contains(piece.geometry + ".geo") {
            var model = Model()
            let geometry = try geometry(piece.geometry)
            for face in geometry.faces { try add(face, of: geometry, at: matrix_identity_float4x4, paint: paint, state: 3, to: &model) }
            car.pieces.append((model, Transform(piece.placement)))
        }
        return car
    }

    /// What the driver sees from their seat. Nil for cars without an inside.
    public mutating func cockpit(_ name: String) throws -> CockpitModel? {
        let configuration = try CarConfiguration(try files.read(name + ".vcf"))
        let body = try CarBody(try files.read(configuration.body))
        guard let eye = body.place(of: .driversEye), !body.interior.isEmpty else { return nil }
        let paint = files.contains(configuration.paint) ? try CarPaint(try files.read(configuration.paint)) : nil
        var cockpit = CockpitModel(eye: Transform(eye))
        var hasDials = false
        for (part, geometry, place) in try placed(body.interior) {
            // Every instrument is there twice, once with small pictures for small screens. 43 and 44 are muzzle flashes.
            let end = part.geometry.uppercased().suffix(4)
            guard !["CMP3", "SYS3", "WEP3", "SPC3", "CHS3", "RTC1"].contains(end), part.kind != 43, part.kind != 44 else { continue }
            if end == "DASH" { hasDials = true }
            for face in geometry.faces {
                if part.kind == 29 {
                    try add(face, of: geometry, at: place, paint: paint, state: 0, to: &cockpit.mirror)
                } else {
                    try add(face, of: geometry, at: place, paint: paint, state: 0, to: &cockpit.inside)
                }
            }
        }
        // The release does not have the dashboard of the tractor.
        if hasDials {
            cockpit.speedNeedle = body.place(of: .speedNeedle).map { Transform($0) }
            cockpit.engineNeedle = body.place(of: .engineNeedle).map { Transform($0) }
            cockpit.needle = try mesh("needle")
        }
        return cockpit
    }

    /// A car standing still, as one model.
    public mutating func car(_ name: String) throws -> Model {
        let car = try carInPieces(name)
        var model = car.body
        for wheel in car.wheels.compactMap(\.self) { model.add(wheel.model, at: wheel.place) }
        return model
    }
}
