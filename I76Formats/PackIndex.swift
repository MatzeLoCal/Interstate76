/// A .PIX file: the text index of the .PAK file of the same name.
public struct PackIndex: Sendable {
    public struct Entry: Sendable {
        public var name: String
        public var offset: Int
        public var size: Int
    }

    public let entries: [Entry]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let lines = String(gameText: bytes).split(whereSeparator: \.isNewline)
        guard let first = lines.first, let count = Int(first.trimmingPrefix { $0 == " " }), lines.count > count else {
            throw .corrupt("PIX index has no valid count")
        }
        var entries: [Entry] = []
        entries.reserveCapacity(count)
        for line in lines[1...count] {
            let fields = line.split(separator: " ")
            guard fields.count >= 3, let offset = Int(fields[fields.count - 2]), let size = Int(fields[fields.count - 1]),
                  offset >= 0, size >= 0 else {
                throw .corrupt("PIX line \"\(line)\" is malformed")
            }
            // Names may contain spaces, the two numbers may not.
            entries.append(Entry(name: fields.dropLast(2).joined(separator: " ").lowercased(), offset: offset, size: size))
        }
        self.entries = entries
    }
}
