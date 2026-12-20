import Foundation

/// The original advances by whole frames, and parts of its driving depend on how long a frame lasts. Its clock starts at
/// about 17 frames per second, and its players recommend 20 to 30. This is the frame time those parts are scaled to,
/// so that the car drives the same at any step length.
let originalFrame: Float = 1 / 20

/// Spring of one wheel (0x46dc10 in the original).
struct Suspension: Sendable {
    /// How far the wheel can move up and down.
    let limit: Float
    /// Present position, positive up.
    private(set) var travel: Float = 0

    private var height: Float?
    private var change: Float = 0
    private var past: (Float, Float) = (0, 0)

    init(wheelHeight: Float) { limit = 0.25 * abs(wheelHeight) }

    /// - Parameters:
    ///   - push: from the car's weight moving when it speeds up, brakes or turns.
    ///   - ground: height under the wheel.
    ///   - hanging: the car is in the air.
    mutating func update(push: Float, ground: Float, hanging: Bool, dt: Float) {
        let frames = dt / originalFrame
        let newChange = ground - (height ?? ground)
        let input = hanging ? -limit : max(push + 5 * (newChange - change) / (frames * frames), -limit)
        change = newChange
        height = ground
        // A swinging filter: a period of 15 frames, fading by 0.7 per frame.
        let fade = pow(0.7, frames), turn = 2 * Float.pi / 15 * frames
        let a = 2 * fade * cos(turn), b = fade * fade
        let output = (1 - a + b) * input + a * past.0 - b * past.1
        past = (output, past.0)
        travel = min(max(output, -limit), limit)
    }

    /// Unevenness of the ground in metres, repeating every 8 metres (table at 0x4be398).
    static func bump(x: Double, z: Double) -> Float { bumps[(Int(z) & 7) * 8 + (Int(x) & 7)] ? 0.1 : 0 }

    private static let bumps: [Bool] = [
        true, false, true, false, false, true, false, true,
        false, false, false, false, true, false, false, false,
        false, false, true, false, false, true, true, false,
        true, false, false, true, false, false, false, false,
        false, false, true, false, false, true, false, true,
        false, true, false, false, true, false, false, false,
        false, false, false, false, false, false, true, false,
        false, true, false, true, false, false, false, true,
    ]
}
