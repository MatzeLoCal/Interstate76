/// The program of a mission: the record FSM of an .MSN file. Multiplayer maps have an empty one.
public struct Script: Sendable {
    /// An object of the mission that the program speaks of.
    public struct Thing: Sendable {
        public var name: String
        /// The same as `Mission.Object.mark`.
        public var mark: UInt64
    }

    /// A named way through the mission.
    public struct Path: Sendable {
        public var name: String
        /// x and z. The height is that of the ground.
        public var points: [SIMD2<Float>]
    }

    /// One of the programs that run side by side.
    public struct Machine: Sendable {
        /// Where it starts in `code`.
        public var start: Int
        /// The variables it is called with: places in `variables`.
        public var arguments: [Int]
    }

    public enum Step: Sendable, Equatable {
        case pushNumber(Int), pushAddress(Int), pushValue(Int)
        /// Notes an argument for the next action: the address of a local variable, or an address that one holds.
        case passLocal(Int), passParameter(Int)
        case grow(Int), shrink(Int)
        case jump(Int), jumpIfNot(Int)
        /// Goes on there in the next picture.
        case wait(Int)
        case call(Int)
        /// With the number of arguments to take off the stack.
        case leave(Int)
        /// A place in `actions`.
        case action(Int)
        case not
    }

    /// The names of everything that a program can do.
    public let actions: [String]
    public let things: [Thing]
    /// The radio messages and films, as file names.
    public let clips: [String]
    public let paths: [Path]
    public let machines: [Machine]
    public let variables: [Int32]
    public let code: [Step]

    /// - Parameter bytes: the record without its header.
    public init(_ bytes: [UInt8]) throws(FormatError) { try self.init(ByteReader(bytes)) }

    init(_ source: ByteReader) throws(FormatError) {
        var reader = source
        var actions: [String] = [], things: [Thing] = [], clips: [String] = [], paths: [Path] = [], machines: [Machine] = []
        for _ in 0..<(try reader.count(recordSize: 40)) { actions.append(try reader.text(40)) }
        for _ in 0..<(try reader.count(recordSize: 48)) { things.append(Thing(name: try reader.text(40), mark: try reader.mark())) }
        for _ in 0..<(try reader.count(recordSize: 40)) { clips.append(try reader.text(40).lowercased()) }
        for _ in 0..<(try reader.count(recordSize: 44)) {
            var path = Path(name: try reader.text(40), points: [])
            for _ in 0..<(try reader.count(recordSize: 12)) {
                let point = try reader.vector()
                path.points.append(SIMD2(point.x, point.z))
            }
            paths.append(path)
        }
        for _ in 0..<(try reader.count(recordSize: 168)) {
            let start = Int(try reader.u32()), count = Int(try reader.u32()), end = reader.offset + 160
            guard count <= 40 else { throw .corrupt("a program with \(count) arguments") }
            var machine = Machine(start: start, arguments: [])
            for _ in 0..<count { machine.arguments.append(Int(try reader.u32())) }
            reader.offset = end
            machines.append(machine)
        }
        var variables: [Int32] = []
        for _ in 0..<(try reader.count(recordSize: 4)) { variables.append(try reader.i32()) }
        var code: [Step] = []
        let count = try reader.count(recordSize: 8)
        for _ in 0..<count {
            let number = try reader.u32(), value = Int(try reader.i32())
            let step: Step = switch number {
            case 1: .pushNumber(value)
            case 2: .pushAddress(value)
            case 3: .pushValue(value)
            case 4: .passLocal(value)
            case 5: .passParameter(value)
            case 6: .grow(value)
            case 7: .shrink(value)
            case 8: .jump(value)
            case 9: .jumpIfNot(value)
            case 10: .wait(value)
            case 11: .call(value)
            case 12: .leave(value)
            case 13: .action(value)
            case 14: .not
            default: throw .corrupt("unknown instruction \(number)")
            }
            switch step {
            case .jump(let to), .jumpIfNot(let to), .wait(let to), .call(let to):
                guard 0..<count ~= to else { throw .corrupt("a jump to \(to) of \(count)") }
            case .action(let i): guard actions.indices.contains(i) else { throw .corrupt("action \(i) of \(actions.count)") }
            case .grow(let n), .shrink(let n), .leave(let n): guard 0...1000 ~= n else { throw .corrupt("\(n) places on the stack") }
            default: break
            }
            code.append(step)
        }
        guard machines.allSatisfy({ code.indices.contains($0.start) && $0.arguments.allSatisfy(variables.indices.contains) }) else { throw .corrupt("a program that starts nowhere") }
        guard reader.remaining == 0 else { throw .corrupt("\(reader.remaining) bytes after the script") }
        (self.actions, self.things, self.clips, self.paths) = (actions, things, clips, paths)
        (self.machines, self.variables, self.code) = (machines, variables, code)
    }
}

extension ByteReader {
    /// The eight letters that name an object, with their top bits, as a number.
    mutating func mark() throws(FormatError) -> UInt64 { try block(8).reduce(0) { $0 << 8 | UInt64($1) } }
}

/// An .NPT file: what the player has to do in a mission, and how it can fail.
public struct Assignment: Sendable {
    public struct Goal: Sendable, Equatable {
        public var text: String
        /// It is not on the notepad until the script reveals it.
        public var isHidden: Bool

        public init(_ text: String, isHidden: Bool = false) {
            self.text = text
            self.isHidden = isHidden
        }
    }

    public var goals: [Goal] = []
    /// Why a mission can be lost.
    public var failures: [String] = []

    public init() {}

    public init(_ bytes: [UInt8]) {
        var inFailures = false
        for part in String(gameText: bytes).split(whereSeparator: \.isNewline) {
            let line = part.trimmed
            guard !line.isEmpty else { continue }
            if line.lowercased().hasPrefix("(failure)") {
                inFailures = true
            } else if inFailures {
                if failures.count < 16 { failures.append(line) }
            } else if goals.count < 6 {
                let mark = "(hidden)", isHidden = line.lowercased().hasPrefix(mark)
                goals.append(Goal(isHidden ? line.dropFirst(mark.count).trimmed : line, isHidden: isHidden))
            }
        }
    }
}

extension StringProtocol {
    fileprivate var trimmed: String {
        var text = Substring(self)
        while text.first?.isWhitespace == true { text.removeFirst() }
        while text.last?.isWhitespace == true { text.removeLast() }
        return String(text)
    }
}

/// The head of a .WAV file.
public struct SoundClip: Sendable {
    /// Seconds.
    public let duration: Double
    public let samplesPerSecond: Int
    public let bitsPerSample: Int
    public let channels: Int

    public init(_ bytes: [UInt8]) throws(FormatError) {
        var reader = ByteReader(bytes)
        let magic = try reader.text(4)
        guard magic == "RIFF" else { throw .badMagic(expected: "RIFF", found: magic) }
        try reader.skip(8)
        var format: (channels: Int, rate: Int, perSecond: Int, bits: Int)?
        while reader.remaining >= 8 {
            let tag = try reader.text(4), size = Int(try reader.u32()), next = reader.offset + size + size % 2
            if tag == "fmt " {
                try reader.skip(2)
                let channels = Int(try reader.u16()), rate = Int(try reader.u32()), perSecond = Int(try reader.u32())
                try reader.skip(2)
                format = (channels, rate, perSecond, Int(try reader.u16()))
            } else if tag == "data", let format, format.perSecond > 0 {
                duration = Double(min(size, reader.remaining)) / Double(format.perSecond)
                (samplesPerSecond, bitsPerSample, channels) = (format.rate, format.bits, format.channels)
                return
            }
            guard next <= reader.end else { break }
            reader.offset = next
        }
        throw .corrupt("a sound without sound")
    }
}
