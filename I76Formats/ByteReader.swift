import Foundation

/// What can go wrong while reading one of the game's files.
public enum FormatError: Error, CustomStringConvertible, Equatable {
    case truncated(needed: Int, at: Int, size: Int)
    case badMagic(expected: String, found: String)
    case corrupt(String)
    case missingFile(String)

    public var description: String {
        switch self {
        case .truncated(let needed, let at, let size): "needs \(needed) bytes at \(at), the data has \(size)"
        case .badMagic(let expected, let found): "expected \"\(expected)\", found \"\(found)\""
        case .corrupt(let what): what
        case .missingFile(let name): "\(name) is missing"
        }
    }
}

/// Reads little-endian values in sequence. Every read is checked against the end of the data.
public struct ByteReader: Sendable {
    public let bytes: [UInt8]
    public let end: Int
    public var offset: Int

    public init(_ bytes: [UInt8], from offset: Int = 0, to end: Int? = nil) {
        self.bytes = bytes
        self.offset = offset
        self.end = min(end ?? bytes.count, bytes.count)
    }

    public var remaining: Int { end - offset }

    private mutating func take(_ count: Int) throws(FormatError) -> Int {
        guard count >= 0, offset >= 0, count <= end - offset else {
            throw .truncated(needed: count, at: offset, size: end)
        }
        defer { offset += count }
        return offset
    }

    public mutating func skip(_ count: Int) throws(FormatError) { _ = try take(count) }

    public mutating func u8() throws(FormatError) -> UInt8 { bytes[try take(1)] }

    public mutating func u16() throws(FormatError) -> UInt16 {
        let p = try take(2)
        return UInt16(bytes[p]) | UInt16(bytes[p + 1]) << 8
    }

    public mutating func u32() throws(FormatError) -> UInt32 {
        let p = try take(4)
        return UInt32(bytes[p]) | UInt32(bytes[p + 1]) << 8 | UInt32(bytes[p + 2]) << 16 | UInt32(bytes[p + 3]) << 24
    }

    public mutating func i32() throws(FormatError) -> Int32 { Int32(bitPattern: try u32()) }
    public mutating func f32() throws(FormatError) -> Float { Float(bitPattern: try u32()) }

    public mutating func vector() throws(FormatError) -> SIMD3<Float> {
        SIMD3(try f32(), try f32(), try f32())
    }

    /// A count that is about to be used for an allocation: refused when the data cannot hold that many records.
    public mutating func count(recordSize: Int) throws(FormatError) -> Int {
        let at = offset
        let value = Int(try u32())
        guard value <= remaining / max(recordSize, 1) else { throw .corrupt("count \(value) at \(at) does not fit the data") }
        return value
    }

    public mutating func block(_ count: Int) throws(FormatError) -> ArraySlice<UInt8> {
        let p = try take(count)
        return bytes[p..<p + count]
    }

    /// A fixed-size text field that ends at its first zero byte.
    public mutating func text(_ size: Int) throws(FormatError) -> String { String(gameText: try block(size)) }
}

extension String {
    /// The game's 8-bit text up to the first zero byte.
    public init(gameText bytes: some Sequence<UInt8>) {
        self = String(String.UnicodeScalarView(bytes.prefix { $0 != 0 }.map { Unicode.Scalar($0) }))
    }
}
