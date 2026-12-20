/// A .GEO file: one mesh. Positions are in metres.
public struct Geometry: Sendable {
    public struct Corner: Sendable {
        public var position: Int
        public var normal: Int
        public var uv: SIMD2<Float>
    }

    public struct Face: Sendable {
        /// Used where the face has no picture.
        public var color: SIMD3<UInt8>
        public var plane: SIMD4<Float>
        /// Three bytes that control how the original draws the face. Only partly understood.
        public var flags: SIMD3<UInt8>
        /// Lamps, flames and the like. The sun does not change how bright they are (5 stands for lit faces, table at 0x4f71b8).
        public var glows: Bool { flags.x != 5 }
        /// Colour 255 of the picture is see-through. Otherwise it is black, as in the palettes.
        public var hasHoles: Bool { flags.y & 4 != 0 }
        /// File name of the picture, empty for a plain colour. "V1 FT TP.MAP" and the like stand for car paint.
        public var texture: String
        public var corners: [Corner]
    }

    public let name: String
    public let positions: [SIMD3<Float>]
    public let normals: [SIMD3<Float>]
    public let faces: [Face]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        let magic = try reader.text(4)
        guard magic == "OEG." else { throw .badMagic(expected: "OEG.", found: magic) }
        _ = try reader.u32()
        name = try reader.text(16)
        let vertexCount = try reader.count(recordSize: 24), faceCount = Int(try reader.u32())
        _ = try reader.u32()
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        positions.reserveCapacity(vertexCount)
        normals.reserveCapacity(vertexCount)
        for _ in 0..<vertexCount { positions.append(try reader.vector()) }
        for _ in 0..<vertexCount { normals.append(try reader.vector()) }
        guard faceCount <= reader.remaining / 55 else { throw .corrupt("\(faceCount) faces do not fit the data") }
        var faces: [Face] = []
        faces.reserveCapacity(faceCount)
        for _ in 0..<faceCount {
            _ = try reader.u32()  // running number
            let cornerCount = Int(try reader.u32())
            let color = SIMD3(try reader.u8(), try reader.u8(), try reader.u8())
            let plane = SIMD4(try reader.f32(), try reader.f32(), try reader.f32(), try reader.f32())
            try reader.skip(4)
            let flags = SIMD3(try reader.u8(), try reader.u8(), try reader.u8())
            let texture = try reader.text(13)
            try reader.skip(8)
            guard cornerCount <= reader.remaining / 16 else { throw .corrupt("\(cornerCount) corners do not fit the data") }
            var corners: [Corner] = []
            corners.reserveCapacity(cornerCount)
            for _ in 0..<cornerCount {
                let corner = Corner(position: Int(try reader.u32()), normal: Int(try reader.u32()),
                                    uv: SIMD2(try reader.f32(), try reader.f32()))
                guard corner.position < vertexCount, corner.normal < vertexCount else { throw .corrupt("corner points past the vertices") }
                corners.append(corner)
            }
            faces.append(Face(color: color, plane: plane, flags: flags, texture: texture, corners: corners))
        }
        guard reader.remaining == 0 else { throw .corrupt("\(reader.remaining) bytes left over in \(name)") }
        self.positions = positions
        self.normals = normals
        self.faces = faces
    }
}
