/// An .ELT file: named places in the pictures of the instruments, where one picture is laid onto another.
public struct PictureLayout: Sendable {
    /// Counted from the top left. A place that only says where something goes has no size.
    public struct Area: Sendable, Equatable {
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            (self.x, self.y, self.width, self.height) = (x, y, width, height)
        }
    }

    private let areas: [String: [String: Area]]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var areas: [String: [String: Area]] = [:], picture = ""
        for line in String(gameText: bytes).split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let first = words.first else { continue }
            if words.count == 2, first == "src" || first == "dst" {
                picture = words[1].prefix { $0 != "." }.lowercased()
            } else if words.count == 6, first == "label" {
                let numbers = words[2...].compactMap { Int($0) }
                guard numbers.count == 4 else { throw .corrupt("layout line \"\(line)\"") }
                areas[picture, default: [:]][words[1].lowercased()] = Area(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            } else {
                throw .corrupt("layout line \"\(line)\"")
            }
        }
        self.areas = areas
    }

    public func area(_ label: String, in picture: String) -> Area? { areas[picture]?[label.lowercased()] }
    public var count: Int { areas.values.reduce(0) { $0 + $1.count } }
}
