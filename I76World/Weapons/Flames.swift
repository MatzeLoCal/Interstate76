import I76Formats
import simd

/// The stream of a flamethrower (0x443a90 to 0x444e0e): up to 19 pieces of one metre, one more with every shot. It bends
/// down only a little.
public enum Flames {
    static let longest: Float = 19

    /// What a flame does to the first thing in its way, twenty times a second: the difficulty counts before the rounding,
    /// and it is at least 1 (0x4443a8 to 0x444424).
    /// - Parameter factor: the difficulty's, for the player's flames; 1 for others.
    public static func damage(_ damage: Int, factor: Float) -> Int { max(Int(Float(damage) * factor * originalFrame), 1) }

    /// Places along the stream.
    static func places(_ pieces: Float, from muzzle: Pose) -> [SIMD3<Double>] {
        let count = max(Int(pieces), 1)
        var place = muzzle.position, places = [place]
        for k in 1...count {
            let t = Float(k) / Float(count) * originalFrame
            place += SIMD3<Double>(muzzle.forward - SIMD3(0, Shot.gravity * 0.65 * t * t, 0))
            places.append(place)
        }
        return places
    }

    /// Metres across.
    private static func width(_ piece: Int) -> Float { 0.3 * (1 + 2.3 * Float(piece) * originalFrame) }

    static func streaks(_ places: [SIMD3<Double>], _ pictures: [[Int]], time: Double) -> [Streak] {
        guard places.count > 1, pictures.count == 3 else { return [] }
        return (1..<places.count).map { i in
            // The first picture is the narrow end at the muzzle, the last one the tip.
            let part = pictures[i == places.count - 1 ? 2 : i == 1 ? 0 : 1]
            return Streak(picture: part[(Int(time * 20) + i) % part.count], from: places[i - 1], to: places[i], startWidth: width(i - 1) * 2, endWidth: width(i) * 2)
        }
    }
}
