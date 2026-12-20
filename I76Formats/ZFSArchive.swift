import Foundation

/// I76.ZFS: the archive that holds nearly all of the game's data.
public struct ZFSArchive: Sendable {
    struct Entry: Sendable {
        var offset: Int
        var size: Int
        var flags: UInt32
    }

    private let data: Data
    let entries: [String: Entry]

    /// All file names, in lower case.
    public var names: [String] { entries.keys.sorted() }

    public init(contentsOf url: URL) throws {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
        var header = ByteReader([UInt8](data.prefix(28)))
        let magic = try header.text(4)
        guard magic == "ZFSF" else { throw FormatError.badMagic(expected: "ZFSF", found: magic) }
        let version = try header.u32(), nameLength = Int(try header.u32()), perDirectory = Int(try header.u32())
        let count = Int(try header.u32()), key = try header.u32()
        guard version == 1, nameLength == 16, key == 0, (1...10_000).contains(perDirectory), count < 1_000_000 else {
            throw FormatError.corrupt("unknown kind of ZFS archive")
        }
        var entries: [String: Entry] = [:]
        entries.reserveCapacity(count)
        var directory = Int(try header.u32()), visited: Set<Int> = [], read = 0
        while directory != 0 {
            let size = 4 + 36 * perDirectory
            guard visited.insert(directory).inserted, directory + size <= data.count else {
                throw FormatError.corrupt("ZFS directory chain is broken")
            }
            var reader = ByteReader([UInt8](data[directory..<directory + size]))
            directory = Int(try reader.u32())
            for _ in 0..<perDirectory where read < count {
                let name = try reader.text(16).lowercased()
                let offset = Int(try reader.u32())
                _ = try reader.u32()  // running number
                let length = Int(try reader.u32())
                _ = try reader.u32()  // time stamp
                let flags = try reader.u32()
                guard !name.isEmpty else { continue }
                guard offset + length <= data.count else { throw FormatError.corrupt("\(name) lies outside the archive") }
                entries[name] = Entry(offset: offset, size: length, flags: flags)
                read += 1
            }
        }
        self.entries = entries
    }

    public func contains(_ name: String) -> Bool { entries[name.lowercased()] != nil }

    /// The unpacked bytes of one file, or nil when the archive has no such file.
    public func read(_ name: String) throws -> [UInt8]? {
        guard let entry = entries[name.lowercased()] else { return nil }
        let raw = [UInt8](data[entry.offset..<entry.offset + entry.size])
        let unpacked = Int(entry.flags >> 8)
        switch entry.flags & 0xFF {
        case 0: return raw
        case 2: return try LZO.unpack(raw[...], size: unpacked, variant: .x)
        case 4: return try LZO.unpack(raw[...], size: unpacked, variant: .y)
        case let other: throw FormatError.corrupt("\(name) uses unknown compression \(other)")
        }
    }
}
