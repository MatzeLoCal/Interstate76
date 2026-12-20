import simd

/// Something that was torn off and flies through the air, such as a road sign (0x4a2070).
struct Debris: Sendable {
    let model: Int
    private(set) var pose: Pose
    /// Centre in the space of the model. It turns about this point.
    private let middle: SIMD3<Float>
    private var velocity: SIMD3<Float>
    private var rates: SIMD3<Float>
    private var age: Float = 0
    private let lifetime: Float

    private static let gravity: Float = 9.8

    /// - Parameters:
    ///   - velocity: a little more in any direction is added.
    ///   - lifetime: seconds until it disappears.
    init(model: Int, pose: Pose, middle: SIMD3<Float> = .zero, velocity: SIMD3<Float>, lifetime: Float = 15, chance: inout Chance) {
        self.model = model
        self.middle = middle
        self.pose = pose
        self.lifetime = lifetime
        self.velocity = velocity + SIMD3(chance.centred(), chance.centred(), chance.centred()) * 10
        rates = SIMD3(chance.centred(), chance.centred(), chance.centred()) * 20
    }

    /// A sign: up to 5 m/s sideways and 20 upwards.
    init(sign model: Int, place: Transform, middle: SIMD3<Float>, chance: inout Chance) {
        let velocity = SIMD3((chance.even() - 0.5) * 10, chance.even() * 20, (chance.even() - 0.5) * 10)
        self.init(model: model, pose: Pose(place), middle: middle, velocity: velocity, chance: &chance)
    }

    /// - Returns: false once it has disappeared.
    mutating func step(_ dt: Float, on ground: Ground) -> Bool {
        age += dt
        guard age <= lifetime else { return false }
        var place = pose.point(middle) + SIMD3<Double>(velocity * dt - SIMD3(0, Debris.gravity * dt * dt / 2, 0))
        velocity.y -= Debris.gravity * dt
        pose.turn(pitch: -rates.x * dt, yaw: -rates.y * dt, roll: -rates.z * dt)
        let contact = ground.contact(place)
        if place.y <= contact.height {
            place.y = contact.height
            velocity = (velocity - contact.normal * (2 * simd_dot(velocity, contact.normal))) * 0.25
            if abs(velocity.y) < 0.1 {
                velocity = .zero
                rates = .zero
            }
        }
        pose.position = place - SIMD3<Double>(pose.direction(middle))
        return true
    }
}

/// Random numbers as the original makes them (the C library's `rand`). Every drive gets the same ones.
struct Chance: Sendable {
    private var state: UInt32 = 1

    init(seed: UInt32 = 1) { state = seed }

    /// 0 to 1.
    mutating func even() -> Float { Float(next()) / 32768 }

    /// 0 to n - 1, as `rand() % n`.
    mutating func roll(_ n: Int) -> Int { n > 0 ? next() % n : 0 }

    private mutating func next() -> Int {
        state = state &* 214_013 &+ 2_531_011
        return Int(state >> 16 & 0x7FFF)
    }

    /// -1 to 1, mostly close to 0.
    mutating func centred() -> Float { (0..<10).reduce(0) { sum, _ in sum + even() } * 0.2 - 1 }
}
