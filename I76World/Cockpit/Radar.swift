import simd

/// Shows the cars around the player's (0x45f780 and what follows). A line goes round and wakes the dots it passes; they
/// fade until it comes back.
struct Radar: Sendable {
    /// What can be seen of it.
    struct Look: Sendable, Equatable {
        struct Dot: Sendable, Equatable {
            /// Pixels of the picture, with row 0 at the bottom.
            var x: Int
            var y: Int
            /// Number in the palette.
            var color: Int
        }

        /// 0 to 29 is the line's place, clockwise from ahead.
        var line = 0
        var dots: [Dot] = []
    }

    private static let steps = 30
    private static let secondsPerStep = 0.2
    private static let middle = SIMD2<Float>(99, 65)
    private static let radius: Float = 51
    /// The colour of a dot that the line has not passed yet.
    private static let faded = 105

    private(set) var look = Look()
    private var step = 0
    /// The second of the game in which the line passed a car, by its place in `Drive.otherCars`.
    private var passed: [Int: Int] = [:]

    mutating func update(_ drive: Drive) {
        let me = drive.car.pose, last = step
        step = Int(drive.time / Radar.secondsPerStep)
        look.line = step % Radar.steps
        look.dots = []
        for (i, car) in drive.otherCars.enumerated() where car.condition.end == nil {
            let way = SIMD3<Float>(car.pose.position - me.position)
            guard simd_length(way) < drive.radarRange, !car.extras.runs(.radarJammer) else { passed[i] = nil; continue }
            let place = SIMD2(simd_dot(way, me.right), simd_dot(way, me.forward))
            let turn = atan2(place.x, place.y) / (2 * .pi), angle = (turn - turn.rounded(.down)) * Float(Radar.steps)
            for passing in max(last + 1, step - Radar.steps + 1)..<max(step + 1, last + 1) where Int(angle.rounded()) % Radar.steps == passing % Radar.steps {
                passed[i] = Int(drive.time)
            }
            let color = passed[i].map { min((Int(drive.time) - $0) * 3, Radar.faded) } ?? Radar.faded
            let spot = Radar.middle + place / drive.radarRange * Radar.radius
            look.dots.append(Look.Dot(x: Int(spot.x), y: Int(spot.y), color: color))
        }
    }
}
