import I76Formats

/// Groove asks Taurus for a poem over the radio, and says what he thinks of it (0x49c400 and 0x49c4a0).
struct Poetry: Sendable {
    static let question = "gdsgc40.wav"
    static let poems = (1...15).map { ($0 < 10 ? "posta0" : "posta") + "\($0).wav" }
    static let comments = (42...46).map { "gdsgc\($0).wav" }
    static var clips: [String] { [question] + poems + comments }

    private var poems: [String] = []
    private var comments: [String] = []

    /// Each is heard once before any comes again.
    mutating func next() -> (poem: String, comment: String) {
        if poems.isEmpty { poems = Poetry.poems.shuffled() }
        if comments.isEmpty { comments = Poetry.comments.shuffled() }
        return (poems.removeLast(), comments.removeLast())
    }
}

extension Drive {
    /// Asks for a poem. Only heard while the radio is silent.
    public mutating func askForPoem() {
        guard var script, script.radio.isEmpty, outcome == nil, !isInScene, isAlive(0) else { return }
        let words = script.poetry.next()
        func say(_ clip: String, _ priority: Int) {
            if let duration = script.scene.poetry[clip] { script.radio.send(clip, duration: duration, priority: priority, at: time) }
        }
        say(Poetry.question, 5)
        // The dead do not recite.
        let taurus = script.scene.script.things.firstIndex { $0.name.lowercased() == "taurus" }.map { script.scene.actors[$0] }
        if case .car(let i) = taurus, !isAlive(i) {} else { say(words.poem, 6) }
        say(words.comment, 6)
        self.script = script
    }
}
