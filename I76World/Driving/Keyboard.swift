/// Turns keys that are either up or down into pedal and wheel positions, as the original does (0x44f1c0).
public struct KeyboardDriver: Sendable {
    public struct Keys: Sendable {
        public var up = false, down = false, left = false, right = false, handbrake = false

        public init() {}
        public var isEmpty: Bool { !(up || down || left || right || handbrake) }
    }

    /// Seconds each key has been down, 3 at most.
    private var held = (up: Float(0), down: Float(0), left: Float(0), right: Float(0))
    private var controls = Controls()

    public init() {}

    public mutating func update(_ keys: Keys, dt: Float) -> Controls {
        func count(_ down: Bool, _ time: Float) -> Float { down ? min(time + dt, 3) : 0 }
        held = (count(keys.up, held.up), count(keys.down, held.down), count(keys.left, held.left), count(keys.right, held.right))
        let frames = dt / originalFrame
        if keys.up { controls.throttle += 0.4 * (1 - held.up / 3) * frames }
        if keys.down { controls.throttle -= 0.5 * (1 - held.down / 3) * frames }
        controls.throttle = keys.up || keys.down ? min(max(controls.throttle, -1), 1) : 0
        // The longer a key is held, the further the wheel is turned.
        controls.steering = keys.left ? (held.left / 3).squareRoot() : keys.right ? -(held.right / 3).squareRoot() : 0
        controls.handbrake = keys.handbrake
        return controls
    }
}
