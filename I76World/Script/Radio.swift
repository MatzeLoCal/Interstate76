import I76Formats

/// The messages that the player hears over the radio, one after the other (0x423620).
public struct Radio: Sendable {
    public struct Message: Sendable, Equatable {
        /// The name of its .WAV file.
        public let clip: String
        /// Seconds.
        public let duration: Double
        /// Counts all messages, so that two with the same words can be told apart.
        public let number: Int
        fileprivate let priority: Int
        /// When it was sent, or when it began to play.
        fileprivate var time: Double
    }

    private var queue: [Message] = []
    private var count = 0
    /// Once the script has said so, nobody speaks any more.
    private(set) var isClosed = false

    /// What is to be heard now.
    public var playing: Message? { queue.first }
    var isEmpty: Bool { queue.isEmpty }

    /// - Parameter priority: 1 is the most urgent.
    mutating func send(_ clip: String, duration: Double, priority: Int, at time: Double) {
        guard !isClosed else { return }
        let current = queue.first?.priority
        if priority == 5, current != nil { return }
        if priority == 6, let current, current < 5 { return }
        count += 1
        let message = Message(clip: clip, duration: duration, number: count, priority: priority, time: time)
        if priority == 1 || priority < 5 && (current ?? 0) >= 5 {
            queue = [message]
        } else if priority == 2, current != nil {
            queue[0] = message
        } else {
            queue.append(message)
        }
    }

    mutating func clear() { queue = [] }
    mutating func close() { isClosed = true }

    mutating func advance(to time: Double) {
        while let first = queue.first, time >= first.time + first.duration {
            queue.removeFirst()
            // News that had to wait for too long is old.
            while let next = queue.first, next.priority == 4, time - next.time > 10 { queue.removeFirst() }
            if !queue.isEmpty { queue[0].time = time }
        }
    }
}

/// What the player has to do, as it stands on the notepad (0x45dea0 and what follows it).
public struct Notepad: Sendable {
    public struct Goal: Sendable, Equatable {
        public let text: String
        public fileprivate(set) var isHidden: Bool
        public fileprivate(set) var isReached = false
        public fileprivate(set) var hasFailed = false
    }

    public private(set) var goals: [Goal]
    let failures: [String]
    /// How often something was written down. Each time a pencil can be heard.
    public private(set) var notes = 0

    init(_ assignment: Assignment) {
        goals = assignment.goals.map { Goal(text: $0.text, isHidden: $0.isHidden) }
        failures = assignment.failures
    }

    mutating func reach(_ i: Int) {
        guard goals.indices.contains(i), !goals[i].isReached, !goals[i].hasFailed else { return }
        goals[i].isReached = true
        notes += 1
    }

    mutating func fail(_ i: Int) {
        guard goals.indices.contains(i), !goals[i].isReached else { return }
        goals[i].hasFailed = true
    }

    mutating func reveal(_ i: Int) {
        guard goals.indices.contains(i), goals[i].isHidden else { return }
        goals[i].isHidden = false
        notes += 1
    }
}

/// How a mission ended.
public enum Outcome: Sendable, Equatable {
    case won
    /// With the reason, if the mission names one.
    case lost(String?)
}
