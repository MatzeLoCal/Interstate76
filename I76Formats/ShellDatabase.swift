/// DATABASE.MW2: the pictures, drawings, fonts and sounds of the original's shell, the screens between missions.
///
/// A u32 count, then the offset of each entry; an entry runs to the next one. The shell counts the entries from 1
/// (`i76shell.dll` 0x10008240); here they are counted from 0, as they lie in the file. Claude/Docs/SHELL.md lists them.
public struct ShellDatabase: Sendable {
    private let bytes: [UInt8]
    private let starts: [Int]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        let count = Int(try reader.u32())
        guard count > 0, count < 4096 else { throw .corrupt("DATABASE.MW2 says it holds \(count) entries") }
        var starts: [Int] = []
        for _ in 0..<count { starts.append(Int(try reader.u32())) }
        starts.append(bytes.count)
        for i in 0..<count where starts[i] < reader.offset || starts[i] > starts[i + 1] {
            throw .corrupt("DATABASE.MW2 entry \(i) begins at \(starts[i])")
        }
        self.bytes = bytes
        self.starts = starts
    }

    public var count: Int { starts.count - 1 }

    /// An entry as it is in the file.
    public func entry(_ i: Int) throws(FormatError) -> [UInt8] {
        guard i >= 0, i < count else { throw .corrupt("DATABASE.MW2 has no entry \(i)") }
        return Array(bytes[starts[i]..<starts[i + 1]])
    }

    /// One of the 640 x 480 screens (entries 0 to 31).
    public func picture(_ i: Int) throws(FormatError) -> ShellPicture { try ShellPicture(pcx: ShellDatabase.unpack(try entry(i))) }

    /// A set of drawings (entries 32 to 63).
    public func drawings(_ i: Int) throws(FormatError) -> [ShellDrawing] { try ShellDrawing.set(try entry(i)) }

    /// A font (entries 64 to 70).
    public func font(_ i: Int) throws(FormatError) -> ShellFont { try ShellFont(try entry(i)) }

    /// The pictures' packing: a u32 size, then LZSS. A ring of 4096 bytes, zero at first, written from its start (the
    /// pictures only come out whole from there). A flag byte for each eight steps, its lowest bit first: 1 is one
    /// byte as it is, 0 two bytes b0 b1 that repeat (b1 >> 4) + 3 bytes of the ring from b0 | (b1 & 15) << 8.
    static func unpack(_ data: [UInt8]) throws(FormatError) -> [UInt8] {
        var reader = ByteReader(data)
        let size = Int(try reader.u32())
        guard size < 1 << 24 else { throw .corrupt("a packed picture of \(size) bytes") }
        var ring = [UInt8](repeating: 0, count: 4096), place = 0, out: [UInt8] = []
        out.reserveCapacity(size)
        var i = 4
        while out.count < size, i < data.count {
            let flags = data[i]
            i += 1
            for bit in 0..<8 where out.count < size && i < data.count {
                if flags >> bit & 1 == 1 {
                    out.append(data[i])
                    ring[place] = data[i]
                    place = (place + 1) & 0xfff
                    i += 1
                } else {
                    guard i + 1 < data.count else { break }
                    let from = Int(data[i]) | Int(data[i + 1] & 0x0f) << 8, length = Int(data[i + 1] >> 4) + 3
                    i += 2
                    for k in 0..<length {
                        let byte = ring[(from + k) & 0xfff]
                        out.append(byte)
                        ring[place] = byte
                        place = (place + 1) & 0xfff
                    }
                }
            }
        }
        guard out.count >= size else { throw .truncated(needed: size, at: out.count, size: out.count) }
        return Array(out.prefix(size))
    }
}

/// A screen of the shell: colours by their place in its palette.
public struct ShellPicture: Sendable {
    public let width: Int
    public let height: Int
    /// From the top row down.
    public let pixels: [UInt8]
    /// 256 colours of red, green and blue, 0 to 255.
    public let palette: [UInt8]

    /// An 8-bit PCX file with one plane, packed by runs, its palette after a 12 at the end. One picture (entry 12) has
    /// a few rows fewer than it says; they are left black.
    init(pcx data: [UInt8]) throws(FormatError) {
        guard data.count > 128 + 769, data[0] == 10, data[3] == 8, data[65] == 1 else { throw .corrupt("not an 8-bit PCX picture") }
        var reader = ByteReader(data, from: 4)
        let left = Int(try reader.u16()), top = Int(try reader.u16()), right = Int(try reader.u16()), bottom = Int(try reader.u16())
        reader.offset = 66
        let line = Int(try reader.u16())
        let width = right - left + 1, height = bottom - top + 1
        guard width > 0, height > 0, line >= width, data[data.count - 769] == 12 else { throw .corrupt("PCX picture of \(width) x \(height)") }
        let end = data.count - 769
        var packed = [UInt8](repeating: 0, count: line * height), at = 0, i = 128
        while at < packed.count, i < end {
            let byte = data[i]
            i += 1
            if byte >= 0xc0 {
                guard i < end else { break }
                let value = data[i]
                i += 1
                for _ in 0..<Int(byte & 0x3f) where at < packed.count {
                    packed[at] = value
                    at += 1
                }
            } else {
                packed[at] = byte
                at += 1
            }
        }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height)
        for y in 0..<height { pixels += packed[y * line..<y * line + width] }
        self.width = width
        self.height = height
        self.pixels = pixels
        palette = Array(data[(data.count - 768)...])
    }
}

/// A drawing laid onto a screen: a part of the car, a list that opens, a message, a mark.
public struct ShellDrawing: Sendable {
    public let width: Int
    public let height: Int
    /// From the top row down: a place in the palette of the screen underneath, or nil where the screen shows through.
    public let pixels: [UInt8?]

    /// "1.10", a u32 count, then for each drawing a u32 offset and a u32 0.
    static func set(_ data: [UInt8]) throws(FormatError) -> [ShellDrawing] {
        guard data.starts(with: Array("1.10".utf8)) else { throw .badMagic(expected: "1.10", found: String(gameText: data.prefix(4))) }
        var reader = ByteReader(data, from: 4)
        let count = Int(try reader.u32())
        guard count < 4096 else { throw .corrupt("a set of \(count) drawings") }
        var starts: [Int] = []
        for _ in 0..<count {
            starts.append(Int(try reader.u32()))
            try reader.skip(4)
        }
        starts.append(data.count)
        var set: [ShellDrawing] = []
        for i in 0..<count {
            guard starts[i] <= starts[i + 1] else { throw .corrupt("drawing \(i) begins at \(starts[i])") }
            set.append(try ShellDrawing(data, from: starts[i], to: starts[i + 1]))
        }
        return set
    }

    /// A u16 height - 1, a u16 width - 1, five u32 (0, left, top, right, bottom), then the rows. In a row 0 ends it,
    /// 1 n leaves n pixels clear, an even n repeats the next byte n / 2 times and an odd n copies the next n / 2 bytes.
    init(_ data: [UInt8], from start: Int, to end: Int) throws(FormatError) {
        var reader = ByteReader(data, from: start, to: end)
        height = Int(try reader.u16()) + 1
        width = Int(try reader.u16()) + 1
        try reader.skip(20)
        let (width, height) = (width, height)
        var drawn = [UInt8?](repeating: nil, count: width * height), x = 0, y = 0
        while reader.remaining > 0, y < height {
            let code = Int(try reader.u8())
            if code == 0 {
                (x, y) = (0, y + 1)
            } else if code == 1 {
                x += Int(try reader.u8())
            } else {
                let run: [UInt8] = code & 1 == 0 ? Array(repeating: try reader.u8(), count: code / 2) : Array(try reader.block(code / 2))
                for byte in run {
                    if x < width { drawn[y * width + x] = byte }
                    x += 1
                }
            }
        }
        pixels = drawn
    }
}

/// The shell's lettering: it draws all its words itself, with no font of the system (`i76shell.dll` 0x100395b0).
public struct ShellFont: Sendable {
    public struct Glyph: Sendable {
        public let width: Int
        /// From the top row down: a place in the palette, or nil where the screen shows through.
        public let pixels: [UInt8?]
    }

    public let height: Int
    /// By the character's code in Windows-1252.
    public let glyphs: [Glyph]

    /// "1.", two zero bytes, a u32 count, a u32 height, a u32 255, the offsets of the glyphs; a glyph is a u32 width,
    /// then its rows. 255 is clear, and so is 0: the shell lays the glyphs through a table that turns 0 into 255.
    init(_ data: [UInt8]) throws(FormatError) {
        guard data.starts(with: Array("1.".utf8)) else { throw .badMagic(expected: "1.", found: String(gameText: data.prefix(2))) }
        var reader = ByteReader(data, from: 4)
        let count = Int(try reader.u32())
        height = Int(try reader.u32())
        try reader.skip(4)
        guard count <= 256, height > 0, height < 128 else { throw .corrupt("a font of \(count) glyphs, \(height) high") }
        var glyphs: [Glyph] = []
        for _ in 0..<count {
            let start = Int(try reader.u32())
            var glyph = ByteReader(data, from: start)
            let width = Int(try glyph.u32())
            guard width < 128 else { throw .corrupt("a glyph \(width) wide") }
            let rows = try glyph.block(width * height)
            glyphs.append(Glyph(width: width, pixels: rows.map { $0 == 255 || $0 == 0 ? nil : $0 }))
        }
        self.glyphs = glyphs
    }

    /// The glyph for a character; characters the font does not have take no room.
    public func glyph(_ code: UInt8) -> Glyph? { glyphs.indices.contains(Int(code)) ? glyphs[Int(code)] : nil }

    /// How wide the words are: the glyphs side by side with nothing between them.
    public func width(_ text: String) -> Int { ShellFont.codes(text).reduce(0) { $0 + (glyph($1)?.width ?? 0) } }

    /// The characters of the text as the game has them (Windows-1252; others become "?").
    public static func codes(_ text: String) -> [UInt8] {
        text.unicodeScalars.map { $0.value < 256 ? UInt8($0.value) : UInt8(ascii: "?") }
    }
}
