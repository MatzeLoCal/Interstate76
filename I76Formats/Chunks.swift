/// One record of a BWD2 file: a four-letter tag and its contents.
public struct Chunk: Sendable {
    public let tag: String
    public let reader: ByteReader

    /// The records of a BWD2 file, without the file's own header.
    public static func file(_ bytes: [UInt8]) throws(FormatError) -> [Chunk] {
        var reader = ByteReader(bytes)
        let magic = try reader.text(4)
        guard magic == "BWD2" else { throw .badMagic(expected: "BWD2", found: magic) }
        return try list(ByteReader(bytes, from: 8))
    }

    /// The records nested in this one.
    public var children: [Chunk] {
        get throws(FormatError) { try Chunk.list(reader) }
    }

    private static func list(_ source: ByteReader) throws(FormatError) -> [Chunk] {
        var reader = source, chunks: [Chunk] = []
        while reader.remaining >= 8 {
            let start = reader.offset
            let tag = try reader.text(4), size = Int(try reader.u32())
            guard size >= 8, start + size <= reader.end else { throw .corrupt("chunk \(tag) at \(start) has size \(size)") }
            chunks.append(Chunk(tag: tag, reader: ByteReader(reader.bytes, from: start + 8, to: start + size)))
            reader.offset = start + size
        }
        return chunks
    }
}

extension [Chunk] {
    public func first(_ tag: String) -> ByteReader? { first { $0.tag == tag }?.reader }
}
