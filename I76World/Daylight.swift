import Foundation
import I76Formats
import simd

/// Sunlight by hour, from the table in the original program: eight steps of three hours, starting at 22:00.
public struct Daylight: Sendable, Equatable {
    /// Points towards the sun or moon.
    public let direction: SIMD3<Float>
    public let strength: Float
    public let isNight: Bool

    /// Angle from straight up in radians, and brightness.
    private static let steps: [(angle: Float, strength: Float)] = [
        (0.5236, 0.0938), (1.2217, 0.0312), (1.3090, 0.625), (0.9599, 1), (0.1745, 1), (0.7854, 1), (1.2217, 1), (1.3090, 1),
    ]

    public init(hour: Int) {
        let index = ((hour % 24 + 26) % 24) / 3
        let step = Daylight.steps[index]
        direction = SIMD3(-sin(step.angle), cos(step.angle), 0)
        strength = step.strength
        isNight = index < 2
    }
}

/// How bright things look at each of the original's 32 light levels, per colour channel.
///
/// The original looks every lit pixel up in the mission's .LUM table. For full-colour pictures the same table is
/// reduced to the average change it makes to the brighter palette colours. It also holds the haze: light rises with
/// distance, and the upper levels lean towards the colour of the air.
public struct LightRamp: Sendable {
    public static let levels = 32

    /// From dark (light 0) to bright (light 1).
    public let factors: [SIMD3<Float>]

    public init(table: [UInt8], palette: Palette) throws(FormatError) {
        guard table.count >= LightRamp.levels * 256 else { throw .truncated(needed: LightRamp.levels * 256, at: 0, size: table.count) }
        let bright = (0..<255).filter { palette.colors[$0].max() > 90 }
        func sum(_ colors: some Sequence<SIMD3<UInt8>>) -> SIMD3<Float> { colors.reduce(.zero) { $0 + SIMD3<Float>($1) } }
        let full = simd_max(sum(bright.map { palette.colors[$0] }), SIMD3(repeating: 1))
        factors = (0..<LightRamp.levels).reversed().map { level in
            sum(bright.map { palette.colors[Int(table[level * 256 + $0])] }) / full
        }
    }
}
