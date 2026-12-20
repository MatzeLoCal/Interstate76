import simd

/// The smoke of damaged cars and of Chemical Mortar shells (0x4414a0).
struct Smoke: Sendable {
    /// The fourth, xcp1, is the gas of a Chemical Mortar shell that lies on the ground (0x441470 gives it 3).
    enum Colour: Int, Sendable { case white, grey, black, chemical }

    private struct Puff: Sendable {
        var colour: Colour
        var position: SIMD3<Double>
        /// The way of the car that it comes from, and the speed along it.
        var way: SIMD3<Float>
        var speed: Float
        let finalSpeed: Float
        /// In frames of the original.
        var age: Float = 0

        var velocity: SIMD3<Float> { way * speed + SIMD3(0, Smoke.rise, 0) }
    }

    private var puffs: [Puff] = []
    private var wait: Float = 0
    private static let rise: Float = 1.2
    private static let lifetime: Float = 20
    private static let most = 256
    /// Which of a colour's twelve pictures to show at which age. White smoke starts a little differently.
    private static let pictures = [0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 6, 7, 4, 5, 6, 7, 8, 9, 10, 11]
    private static let whitePictures = [0, 1, 2, 3, 2, 2, 3, 3, 4, 5, 6, 7, 4, 5, 6, 7, 8, 9, 10, 11]

    /// Lets time pass.
    /// - Returns: whether cars give off new smoke in this step, which they do as often as the original draws a frame.
    mutating func step(_ dt: Float) -> Bool {
        for i in puffs.indices {
            puffs[i].position += SIMD3<Double>(puffs[i].velocity * dt)
            puffs[i].speed = approach(puffs[i].speed, puffs[i].finalSpeed, 2 * dt)
            puffs[i].age += dt / originalFrame
        }
        puffs.removeAll { $0.age >= Smoke.lifetime }
        wait += dt
        guard wait >= originalFrame * 0.999 else { return false }
        wait -= originalFrame
        return true
    }

    /// Two puffs above the back of a car.
    mutating func rise(_ colour: Colour, from pose: Pose, behind: Float, velocity: SIMD3<Float>, _ chance: inout Chance) {
        let speed = simd_length(velocity)
        for _ in 0..<2 {
            let place = SIMD3(chance.even() - 0.5, 1.2 + chance.even() * 0.5, behind - 1 + chance.even() - 0.5)
            if puffs.count == Smoke.most { puffs.removeFirst() }
            puffs.append(Puff(colour: colour, position: pose.point(place), way: speed > 0.001 ? velocity / speed : .zero, speed: speed, finalSpeed: 0.75 * speed))
        }
    }

    /// - Parameter ahead: seconds since the last step.
    func sprites(_ pictures: [[Int]], ahead: Float) -> [Sprite] {
        return puffs.compactMap { puff in
            guard pictures.indices.contains(puff.colour.rawValue) else { return nil }
            let frame = min(Int(puff.age), 19), order = puff.colour == .white ? Smoke.whitePictures : Smoke.pictures
            return Sprite(picture: pictures[puff.colour.rawValue][order[frame]], position: puff.position + SIMD3<Double>(puff.velocity * ahead),
                          low: SIMD2(repeating: -0.4), high: SIMD2(repeating: 0.4), isUpright: false, opacity: 140.0 / 255)
        }
    }
}
