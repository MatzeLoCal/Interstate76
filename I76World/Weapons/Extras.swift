import I76Formats

/// The special equipment of a car (0x467760 to 0x467e30). Most of it just works; three kinds are switched by the driver.
public struct Extras: Sendable {
    public struct Slot: Sendable {
        public let special: Special
        /// How often it can still be used.
        public fileprivate(set) var uses: Int
        /// Seconds until it stops.
        fileprivate var rest: Float = 0
        public fileprivate(set) var isOn = false
    }

    /// As on the dashboard.
    public private(set) var slots: [Slot]

    init(_ specials: [Special]) { slots = specials.map { Slot(special: $0, uses: $0.uses) } }

    func has(_ special: Special) -> Bool { slots.contains { $0.special == special } }
    func runs(_ special: Special) -> Bool { slots.contains { $0.special == special && $0.isOn } }

    /// The driver presses the key of a slot.
    mutating func use(_ i: Int) {
        guard slots.indices.contains(i) else { return }
        let seconds: Float
        switch slots[i].special {
        case .nitrous: seconds = 15
        case .radarJammer: seconds = 8
        case .exhaust:
            slots[i].isOn.toggle()
            return
        default: return
        }
        guard !slots[i].isOn, slots[i].uses > 0 else { return }
        slots[i].uses -= 1
        (slots[i].isOn, slots[i].rest) = (true, seconds)
    }

    /// - Returns: true if something has stopped.
    mutating func step(_ dt: Float) -> Bool {
        var stopped = false
        for i in slots.indices where slots[i].isOn && slots[i].special != .exhaust {
            slots[i].rest -= dt
            if slots[i].rest <= 0 { (slots[i].isOn, stopped) = (false, true) }
        }
        return stopped
    }

    /// Times the power of the engine.
    var power: Float { (has(.blower) ? 1.25 : 1) * (runs(.nitrous) ? 5 : 1) }
    /// Times the force of the brakes, which halves the way to a stop.
    var brakes: Float { runs(.exhaust) ? 2 : 1 }
}
