import Foundation

/// A Smacker film, as the game keeps its cutscenes in `smk/*.SMK`. Written from the format's description and checked
/// against the game's 29 films, which are all alike: SMK2, 640 x 480, 15 pictures a second, 8-bit mono sound at
/// 22050 Hz (Claude/Docs/FILMS.md). Other kinds of sound, SMK4 and doubled or interlaced lines are refused, since
/// nothing here could check them.
public struct Smacker: Sendable {
    public struct Sound: Sendable, Equatable {
        public let rate: Int
        public let channels: Int
        public let bits: Int
        public let isCompressed: Bool

        public init(rate: Int, channels: Int, bits: Int, isCompressed: Bool) {
            (self.rate, self.channels, self.bits, self.isCompressed) = (rate, channels, bits, isCompressed)
        }
    }

    struct Frame: Sendable {
        let offset: Int
        let size: Int
        /// Bit 0: a new palette comes first; bits 1 to 7: sound for tracks 0 to 6.
        let kind: UInt8
    }

    public let width: Int
    public let height: Int
    /// The ring frame, which some films have for playing in a loop, is not counted.
    public let frameCount: Int
    /// Seconds per picture.
    public let frameDuration: Double
    /// Of the first sound track; nil if the film is silent.
    public let sound: Sound?
    let bytes: [UInt8]
    let frames: [Frame]
    /// Mono block maps, mono block colours, full blocks, block types.
    let trees: [WordTree]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        let signature = String(decoding: try reader.block(4), as: UTF8.self)
        guard signature == "SMK2" else {
            if signature == "SMK4" { throw .corrupt("SMK4 films are not supported") }
            throw .badMagic(expected: "SMK2", found: signature)
        }
        width = Int(try reader.u32())
        height = Int(try reader.u32())
        frameCount = Int(try reader.u32())
        let rate = Int32(bitPattern: try reader.u32())
        let flags = try reader.u32()
        guard (1...4096).contains(width), (1...4096).contains(height), frameCount < 1_000_000 else { throw .corrupt("Smacker film of \(width) x \(height), \(frameCount) frames") }
        guard flags & 6 == 0 else { throw .corrupt("Smacker films with doubled or interlaced lines are not supported") }
        // Positive: milliseconds; negative: hundredths of milliseconds; none: ten pictures a second.
        frameDuration = rate > 0 ? Double(rate) / 1000 : rate < 0 ? Double(-Int64(rate)) / 100_000 : 0.1
        reader.offset = 52
        let treeSize = Int(try reader.u32())
        reader.offset = 72
        let audio = try reader.u32()
        if audio & 0x4000_0000 != 0 {
            let sound = Sound(rate: Int(audio & 0xff_ffff), channels: audio & 0x1000_0000 != 0 ? 2 : 1, bits: audio & 0x2000_0000 != 0 ? 16 : 8,
                              isCompressed: audio & 0x8000_0000 != 0)
            guard audio & 0x0c00_0000 == 0, !sound.isCompressed || sound.channels == 1 && sound.bits == 8 else {
                throw .corrupt("Smacker sound \(String(audio, radix: 16)) is not supported")
            }
            self.sound = sound
        } else {
            sound = nil
        }
        // A ring frame follows the last one if bit 0 is set.
        let entries = frameCount + Int(flags & 1)
        reader.offset = 104
        var sizes: [Int] = []
        for _ in 0..<entries { sizes.append(Int(try reader.u32() & ~3)) }
        let kinds = Array(try reader.block(entries))
        let treeStart = reader.offset
        guard treeSize >= 0, treeSize <= bytes.count - treeStart else { throw .truncated(needed: treeSize, at: treeStart, size: bytes.count) }
        var offset = treeStart + treeSize
        var frames: [Frame] = []
        for (size, kind) in zip(sizes, kinds) {
            guard size <= bytes.count - offset else { throw .truncated(needed: size, at: offset, size: bytes.count) }
            frames.append(Frame(offset: offset, size: size, kind: kind))
            offset += size
        }
        self.frames = frames
        self.bytes = bytes
        let read: Result<[WordTree], FormatError> = bytes.withUnsafeBufferPointer { buffer in
            var bits = BitReader(buffer, from: treeStart, to: treeStart + treeSize)
            do throws(FormatError) {
                var trees: [WordTree] = []
                for _ in 0..<4 { trees.append(try WordTree(&bits)) }
                return .success(trees)
            } catch {
                return .failure(error)
            }
        }
        trees = try read.get()
    }

    /// Bits that follow one another from the lowest of each byte up, as everything in a Smacker film after the header.
    struct BitReader {
        let base: UnsafeBufferPointer<UInt8>
        /// In bits.
        let end: Int
        var position: Int
        /// Something wanted more bits than there are. They read as 0.
        var isOverrun = false

        init(_ base: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) {
            self.base = base
            position = start * 8
            self.end = min(end, base.count) * 8
        }

        @inline(__always) mutating func bit() -> Int32 {
            guard position < end else {
                isOverrun = true
                return 0
            }
            defer { position += 1 }
            return Int32(base[position >> 3] >> UInt8(position & 7)) & 1
        }

        mutating func bits(_ count: Int) -> Int32 {
            var value: Int32 = 0
            for i in 0..<count { value |= bit() << Int32(i) }
            return value
        }

        var spare: Int { end - position }
    }

    /// A Huffman tree of bytes. A 1 opens a branch, a 0 a leaf with its eight bits. A tree that is not there gives 0.
    struct ByteTree: Sendable {
        /// Branch: the place of the second child (the first follows it); leaf: -1 - its value.
        private var nodes: [Int32] = []

        init() {}

        /// Reads the tree that follows a bit saying whether there is one, and the bit after it.
        init(present bits: inout BitReader) throws(FormatError) {
            guard bits.bit() == 1 else { return }
            try read(&bits, depth: 0)
            _ = bits.bit()
        }

        private mutating func read(_ bits: inout BitReader, depth: Int) throws(FormatError) {
            guard depth < 64, nodes.count < 1024, !bits.isOverrun else { throw .corrupt("Smacker tree of bytes is broken") }
            let at = nodes.count
            nodes.append(0)
            if bits.bit() == 1 {
                try read(&bits, depth: depth + 1)
                nodes[at] = Int32(nodes.count)
                try read(&bits, depth: depth + 1)
            } else {
                nodes[at] = -1 - bits.bits(8)
            }
        }

        @inline(__always) func decode(_ bits: inout BitReader) -> Int32 {
            guard !nodes.isEmpty else { return 0 }
            var i = 0
            while true {
                let node = nodes[i]
                if node < 0 { return -1 - node }
                i = bits.bit() == 0 ? i + 1 : Int(node)
            }
        }
    }

    /// A Huffman tree of 16-bit values whose leaves are made of a tree for the low and one for the high byte. Three
    /// leaves are special: they stand for the last three different values decoded, which go back to 0 for every frame.
    struct WordTree: Sendable {
        /// Branch: the place of the second child; leaf: -1 - (value + 0x10000 x number of the special leaf, 3 if none).
        private var nodes: [Int32] = []
        private var recent: (Int32, Int32, Int32) = (0, 0, 0)

        init(_ bits: inout BitReader) throws(FormatError) {
            guard bits.bit() == 1 else { return }
            let low = try ByteTree(present: &bits), high = try ByteTree(present: &bits)
            let specials = [bits.bits(16), bits.bits(16), bits.bits(16)]
            try read(&bits, low, high, specials, depth: 0)
            _ = bits.bit()
            guard !bits.isOverrun else { throw .corrupt("Smacker tree of words is cut off") }
        }

        private mutating func read(_ bits: inout BitReader, _ low: ByteTree, _ high: ByteTree, _ specials: [Int32], depth: Int) throws(FormatError) {
            guard depth < 64, nodes.count < 0x20_0000, !bits.isOverrun else { throw .corrupt("Smacker tree of words is broken") }
            let at = nodes.count
            nodes.append(0)
            if bits.bit() == 1 {
                try read(&bits, low, high, specials, depth: depth + 1)
                nodes[at] = Int32(nodes.count)
                try read(&bits, low, high, specials, depth: depth + 1)
            } else {
                let value = low.decode(&bits) | high.decode(&bits) << 8
                let special = Int32(specials.firstIndex(of: value) ?? 3)
                nodes[at] = -1 - (value | special << 16)
            }
        }

        mutating func forget() { recent = (0, 0, 0) }

        @inline(__always) mutating func decode(_ bits: inout BitReader) -> Int32 {
            guard !nodes.isEmpty else { return 0 }
            var i = 0
            var node = nodes[0]
            while node >= 0 {
                i = bits.bit() == 0 ? i + 1 : Int(node)
                node = nodes[i]
            }
            let leaf = -1 - node
            let value = switch leaf >> 16 {
            case 0: recent.0
            case 1: recent.1
            case 2: recent.2
            default: leaf & 0xffff
            }
            if value != recent.0 { recent = (value, recent.0, recent.1) }
            return value
        }
    }

    /// Plays the film from its start, one frame after another.
    public struct Decoder: Sendable {
        public let film: Smacker
        /// The frame that `decodeNext` decodes.
        public private(set) var next = 0
        /// Palette indices of the picture, `width` x `height`.
        public private(set) var picture: [UInt8]
        /// Red, green, blue and an unused byte for each index.
        public private(set) var palette = [UInt8](repeating: 0, count: 256 * 4)
        /// The sound of the first track that came with the last frame: signed samples, the channels in turn.
        public private(set) var sound: [Int16] = []
        /// For tests: bits that the last frame's picture and sound left over at the end of their chunks.
        public private(set) var spareBits = (picture: 0, sound: 0)
        private var trees: [WordTree]

        public init(_ film: Smacker) {
            self.film = film
            trees = film.trees
            picture = [UInt8](repeating: 0, count: film.width * film.height)
        }

        public var isOver: Bool { next >= film.frameCount }

        /// Decodes the next frame. False at the end of the film.
        public mutating func decodeNext() throws(FormatError) -> Bool {
            guard !isOver else { return false }
            let frame = film.frames[next]
            next += 1
            let bytes = film.bytes
            let outcome: Result<Void, FormatError> = bytes.withUnsafeBufferPointer { buffer in
                do throws(FormatError) {
                    try decode(frame, buffer)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }
            try outcome.get()
            return true
        }

        private mutating func decode(_ frame: Frame, _ bytes: UnsafeBufferPointer<UInt8>) throws(FormatError) {
            var at = frame.offset
            let end = frame.offset + frame.size
            sound = []
            spareBits = (0, 0)
            if frame.kind & 1 != 0 {
                guard at < end else { throw .truncated(needed: 1, at: at, size: end) }
                let size = Int(bytes[at]) * 4
                guard size > 0, size <= end - at else { throw .corrupt("Smacker palette of \(size) bytes at \(at)") }
                try readPalette(bytes, from: at + 1, to: at + size)
                at += size
            }
            for track in 0..<7 where frame.kind & UInt8(2 << track) != 0 {
                guard end - at >= 4 else { throw .truncated(needed: 4, at: at, size: end) }
                let size = Int(UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24)
                guard size >= 4, size <= end - at else { throw .corrupt("Smacker sound of \(size) bytes at \(at)") }
                if track == 0, let kind = film.sound { try readSound(kind, bytes, from: at + 4, to: at + size) }
                at += size
            }
            var bits = BitReader(bytes, from: at, to: end)
            for i in trees.indices { trees[i].forget() }
            readPicture(&bits)
            guard !bits.isOverrun else { throw .corrupt("Smacker picture \(next - 1) is cut off") }
            spareBits.picture = bits.spare
        }

        /// Kept entries, entries taken from the old palette, and new colours of six bits each.
        private mutating func readPalette(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) throws(FormatError) {
            let old = palette
            var at = start, entry = 0
            func byte() throws(FormatError) -> Int {
                guard at < end else { throw .corrupt("Smacker palette is cut off") }
                defer { at += 1 }
                return Int(bytes[at])
            }
            while entry < 256 {
                let code = try byte()
                if code & 0x80 != 0 {
                    entry += (code & 0x7f) + 1
                } else if code & 0x40 != 0 {
                    let count = (code & 0x3f) + 1, from = try byte()
                    guard entry + count <= 256, from + count <= 256 else { throw .corrupt("Smacker palette copies outside of it") }
                    for i in 0..<count { for c in 0..<4 { palette[(entry + i) * 4 + c] = old[(from + i) * 4 + c] } }
                    entry += count
                } else {
                    // Six bits to eight: the top two bits repeat below.
                    let red = code & 0x3f, green = try byte() & 0x3f, blue = try byte() & 0x3f
                    for (c, v) in [red, green, blue].enumerated() { palette[entry * 4 + c] = UInt8(v << 2 | v >> 4) }
                    palette[entry * 4 + 3] = 255
                    entry += 1
                }
            }
        }

        private mutating func readSound(_ kind: Sound, _ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) throws(FormatError) {
            guard kind.isCompressed else {
                if kind.bits == 8 {
                    sound = (start..<end).map { Int16(Int(bytes[$0]) - 128) << 8 }
                } else {
                    sound = stride(from: start, to: end - 1, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
                }
                return
            }
            guard end - start >= 4 else { throw .corrupt("Smacker sound without its length") }
            let count = Int(UInt32(bytes[start]) | UInt32(bytes[start + 1]) << 8 | UInt32(bytes[start + 2]) << 16 | UInt32(bytes[start + 3]) << 24)
            guard count < 0x100_0000 else { throw .corrupt("Smacker sound of \(count) samples") }
            var bits = BitReader(bytes, from: start + 4, to: end)
            guard bits.bit() == 1 else {
                sound = [Int16](repeating: 0, count: count)
                return
            }
            // Stereo and 16 bits, as the header says.
            guard bits.bit() == 0, bits.bit() == 0 else { throw .corrupt("Smacker sound differs from its header") }
            let tree = try ByteTree(present: &bits)
            var value = bits.bits(8)
            var samples = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                if i > 0 { value = (value + tree.decode(&bits)) & 0xff }
                samples[i] = Int16(value - 128) << 8
            }
            guard !bits.isOverrun else { throw .corrupt("Smacker sound \(next - 1) is cut off") }
            sound = samples
            spareBits.sound = bits.spare
        }

        /// Blocks of 4 x 4 pixels, row by row, in runs of one type.
        private mutating func readPicture(_ bits: inout BitReader) {
            let width = film.width, height = film.height
            let across = (width + 3) / 4, blocks = across * ((height + 3) / 4)
            var map = trees[0], colours = trees[1], full = trees[2], types = trees[3]
            defer { trees = [map, colours, full, types] }
            let isWhole = width % 4 == 0 && height % 4 == 0
            picture.withUnsafeMutableBufferPointer { pixels in
                @inline(__always) func put(_ x: Int, _ y: Int, _ value: UInt8) {
                    if isWhole || x < width && y < height { pixels[y * width + x] = value }
                }
                var block = 0
                while block < blocks, !bits.isOverrun {
                    let type = types.decode(&bits)
                    var run = Smacker.runs[Int(type >> 2 & 0x3f)]
                    let kind = type & 3, extra = UInt8(truncatingIfNeeded: type >> 8)
                    while run > 0, block < blocks {
                        let left = block % across * 4, top = block / across * 4
                        switch kind {
                        case 0:
                            let pair = colours.decode(&bits)
                            let high = UInt8(truncatingIfNeeded: pair >> 8), low = UInt8(truncatingIfNeeded: pair)
                            var mask = map.decode(&bits)
                            for y in top..<top + 4 {
                                for x in left..<left + 4 {
                                    put(x, y, mask & 1 != 0 ? high : low)
                                    mask >>= 1
                                }
                            }
                        case 1:
                            for y in top..<top + 4 {
                                var pair = full.decode(&bits)
                                put(left + 2, y, UInt8(truncatingIfNeeded: pair))
                                put(left + 3, y, UInt8(truncatingIfNeeded: pair >> 8))
                                pair = full.decode(&bits)
                                put(left, y, UInt8(truncatingIfNeeded: pair))
                                put(left + 1, y, UInt8(truncatingIfNeeded: pair >> 8))
                            }
                        case 2:
                            break  // as before
                        default:
                            for y in top..<top + 4 { for x in left..<left + 4 { put(x, y, extra) } }
                        }
                        run -= 1
                        block += 1
                    }
                }
            }
        }

        /// Red, green, blue and alpha for each pixel of the picture.
        public func colours(into buffer: inout [UInt8]) {
            let count = picture.count
            if buffer.count != count * 4 { buffer = [UInt8](repeating: 0, count: count * 4) }
            buffer.withUnsafeMutableBufferPointer { out in
                palette.withUnsafeBufferPointer { palette in
                    for (i, index) in picture.enumerated() {
                        let at = Int(index) * 4
                        out[i * 4] = palette[at]
                        out[i * 4 + 1] = palette[at + 1]
                        out[i * 4 + 2] = palette[at + 2]
                        out[i * 4 + 3] = 255
                    }
                }
            }
        }
    }

    /// How many blocks a type stands for.
    static let runs: [Int] = Array(1...59) + [128, 256, 512, 1024, 2048]
}
