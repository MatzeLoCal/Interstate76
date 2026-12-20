import I76Formats

/// Keys pressed by a launch argument instead of a person, for tests: "3:up,1.5:up+left,2:" holds the throttle for three
/// seconds, adds the left key for one and a half and then lets go for two. The names are those in `Key.names`.
struct DriveScript {
    private var parts: [(seconds: Double, keys: Set<UInt16>)] = []
    private var time = 0.0

    var duration: Double { parts.reduce(0) { $0 + $1.seconds } }

    init(_ text: String) throws {
        for part in text.split(separator: ",") {
            let halves = part.split(separator: ":", omittingEmptySubsequences: false)
            guard halves.count == 2, let seconds = Double(halves[0]), seconds > 0 else { throw FormatError.corrupt("-I76Drive: \(part)") }
            let keys = try halves[1].split(separator: "+").map { name in
                guard let key = Key.names[String(name)] else { throw FormatError.corrupt("-I76Drive: \(name)") }
                return key
            }
            parts.append((seconds, Set(keys)))
        }
    }

    /// The keys that are down now. None after the end.
    mutating func next(_ seconds: Double) -> Set<UInt16> {
        var rest = time
        time += seconds
        for part in parts {
            if rest < part.seconds { return part.keys }
            rest -= part.seconds
        }
        return []
    }
}
