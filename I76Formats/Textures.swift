/// 256 colours of an .ACT file.
public struct Palette: Sendable {
    public let colors: [SIMD3<UInt8>]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        guard bytes.count >= 768 else { throw .truncated(needed: 768, at: 0, size: bytes.count) }
        colors = (0..<256).map { SIMD3(bytes[$0 * 3], bytes[$0 * 3 + 1], bytes[$0 * 3 + 2]) }
    }
}

/// A decoded picture, four bytes per pixel (red, green, blue, alpha). Colour index 255 is see-through.
public struct Picture: Sendable {
    public let width: Int
    public let height: Int
    public private(set) var pixels: [UInt8]
    public private(set) var hasHoles = false

    public static let clear = 255

    init(width: Int, height: Int) throws(FormatError) {
        guard (1...4096).contains(width), (1...4096).contains(height) else { throw .corrupt("picture size \(width)x\(height)") }
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    /// A see-through picture to draw on.
    public init(clear width: Int, _ height: Int) {
        (self.width, self.height) = (width, height)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        hasHoles = true
    }

    /// Copies a part of another picture onto this one. Its holes leave what is there. Places are counted from the top left
    /// as in a `PictureLayout`, while the first row of a picture is the bottom one.
    public mutating func draw(_ piece: Picture, _ area: PictureLayout.Area? = nil, x: Int, y: Int) {
        let area = area ?? PictureLayout.Area(x: 0, y: 0, width: piece.width, height: piece.height)
        for row in 0..<area.height {
            let from = piece.height - 1 - area.y - row, to = height - 1 - y - row
            guard (0..<piece.height).contains(from), (0..<height).contains(to) else { continue }
            for column in 0..<area.width {
                let left = area.x + column, right = x + column
                guard (0..<piece.width).contains(left), (0..<width).contains(right) else { continue }
                let source = (from * piece.width + left) * 4, target = (to * width + right) * 4
                guard piece.pixels[source + 3] != 0 else { continue }
                for i in 0..<4 { pixels[target + i] = piece.pixels[source + i] }
            }
        }
    }

    /// Sets a pixel, with row 0 at the bottom.
    public mutating func dot(_ x: Int, _ row: Int, _ color: SIMD3<UInt8>) {
        guard (0..<width).contains(x), (0..<height).contains(row) else { return }
        set(x, row, 0, color)
    }

    private mutating func set(_ x: Int, _ y: Int, _ index: Int, _ color: SIMD3<UInt8>) {
        guard index != Picture.clear else { hasHoles = true; return }
        let p = (y * width + x) * 4
        pixels[p] = color.x
        pixels[p + 1] = color.y
        pixels[p + 2] = color.z
        pixels[p + 3] = 255
    }

    /// A .MAP picture: one palette index per pixel.
    /// - Parameter clear: the indices that are see-through.
    public init(map bytes: [UInt8], palette: Palette, clear: Set<Int> = [Picture.clear]) throws(FormatError) {
        var reader = ByteReader(bytes)
        try self.init(width: Int(try reader.u32()), height: Int(try reader.u32()))
        // One picture of the release (I2AYJ_13.MAP) is 8 bytes short; its last pixel fills the gap.
        let stored = min(width * height, reader.remaining)
        guard stored >= width * height - 8 else { throw .truncated(needed: width * height, at: 8, size: bytes.count) }
        let indices = try reader.block(stored)
        for i in 0..<width * height {
            let index = Int(indices[indices.startIndex + min(i, stored - 1)])
            set(i % width, i / width, clear.contains(index) ? Picture.clear : 0, palette.colors[index])
        }
    }

    /// An .M16 picture: palette indices, followed by the picture's own 16-bit colours.
    public init(m16 bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        try self.init(width: Int(try reader.u32()), height: Int(try reader.u32() & 0x7FFF_FFFF))
        let indices = try reader.block(width * height)
        let count = try reader.count(recordSize: 2)
        guard count <= 256 else { throw .corrupt("M16 with \(count) colours") }
        var colors = [SIMD3<UInt8>](repeating: .zero, count: 256)
        for i in 0..<count {
            let v = Int(try reader.u16())  // 5 bits red, 6 green, 5 blue
            colors[i] = SIMD3(UInt8(v >> 11 * 255 / 31), UInt8(v >> 5 & 63 * 255 / 63), UInt8(v & 31 * 255 / 31))
        }
        for (i, index) in indices.enumerated() { set(i % width, i / width, Int(index), colors[Int(index)]) }
    }

    /// A .VQM picture: 4x4 blocks taken from a code book. `codeBook` returns the .CBK file of the given name.
    public init(vqm bytes: [UInt8], palette: Palette, codeBook: (String) throws(FormatError) -> CodeBook) throws(FormatError) {
        var reader = ByteReader(bytes)
        try self.init(width: Int(try reader.u32()), height: Int(try reader.u32()))
        let book = try codeBook(try reader.text(12))
        _ = try reader.u32()
        for blockY in 0..<(height + 3) / 4 {
            for blockX in 0..<(width + 3) / 4 {
                let code = Int(try reader.u16())
                // With the top bit set the low byte is one colour for the whole block.
                let solid = code & 0x8000 != 0 ? code & 0xFF : nil
                guard solid != nil || code < book.count else { throw .corrupt("VQM block \(code) is not in its code book") }
                for y in 0..<min(4, height - blockY * 4) {
                    for x in 0..<min(4, width - blockX * 4) {
                        let index = solid ?? Int(book.indices[code * 16 + y * 4 + x])
                        set(blockX * 4 + x, blockY * 4 + y, index, palette.colors[index])
                    }
                }
            }
        }
    }
}

/// A .CBK file: the 4x4 blocks that .VQM pictures are put together from.
public struct CodeBook: Sendable {
    public let count: Int
    let indices: [UInt8]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        count = try reader.count(recordSize: 16)
        indices = Array(try reader.block(count * 16))
    }
}

/// A .TMT file: the pictures one surface shows, such as those of a car as it takes damage or those of an explosion.
public struct TextureTable: Sendable {
    /// Picture names without extension.
    public let pictures: [String]
    /// How many pictures belong together: the steps of damage, or the frames of an animation. Further rows of the same
    /// length hold other states, such as lights that are on.
    public let row: Int
    /// Pictures per second for those that play by themselves, over and over. Nil where the game picks the picture.
    public let speed: Float?

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        try reader.skip(0x14)
        let dimensions = Int(try reader.u32())
        guard (1...4).contains(dimensions) else { throw .corrupt("TMT with \(dimensions) dimensions") }
        var sizes: [Int] = []
        for _ in 0..<dimensions { sizes.append(Int(try reader.u32())) }
        reader.offset = 0x28
        let speed = try reader.f32()
        self.speed = try reader.u32() & 1 != 0 && speed > 0 && speed < 1000 ? speed : nil
        reader.offset = 0x40
        guard sizes.allSatisfy({ (1...1024).contains($0) }), sizes.reduce(1, *) <= reader.remaining / 8 else { throw .corrupt("TMT with sizes \(sizes)") }
        var pictures: [String] = []
        for _ in 0..<sizes.reduce(1, *) { pictures.append(try reader.text(8).lowercased()) }
        self.pictures = pictures
        row = sizes[dimensions - 1]
    }
}
