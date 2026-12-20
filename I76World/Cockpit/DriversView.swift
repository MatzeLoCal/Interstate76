import simd

/// Where the driver looks (0x406ab0 in the original). The head turns to one of eight directions and leans with the car.
public struct DriversView: Sendable {
    /// What the driver wants to look at, for as long as it is held.
    public struct Glance: Sendable, Equatable {
        public var left = false, right = false
        /// Over the right shoulder.
        public var back = false
        /// From the road down to the dials.
        public var down = false

        public init(left: Bool = false, right: Bool = false, back: Bool = false, down: Bool = false) {
            (self.left, self.right, self.back, self.down) = (left, right, back, down)
        }

        /// The column of `DriversView.next`.
        fileprivate var column: Int {
            if left { return down ? 1 : 0 }
            if right { return down ? 5 : 4 }
            if back { return down ? 7 : 6 }
            return down ? 3 : 2
        }
    }

    /// Degrees: positive yaw looks right, positive pitch down, and positive roll leans the head to the left.
    private static let directions: [(yaw: Float, pitch: Float, roll: Float)] = [
        (-88, -3, -2), (-45, 0, -2),  // left, half left
        (0, -13, 0), (0, 6, 0),       // the road with the instruments under the roof, the dials
        (93, -3, 2), (45, 0, 2),      // right, half right
        (160, -2, 2), (160, 0, 2),    // back
    ]

    /// Which direction comes next, by the present one and what is held (table at 0x4f5240). The way back goes by way of the right.
    private static let next: [[Int]] = [
        [0, 1, 2, 3, 2, 3, 2, 3], [0, 1, 2, 3, 2, 3, 2, 3],
        [0, 1, 2, 3, 4, 5, 4, 5], [0, 1, 2, 3, 4, 5, 4, 5],
        [2, 3, 2, 3, 4, 5, 6, 6], [2, 3, 2, 3, 4, 5, 6, 6],
        [4, 5, 4, 5, 4, 5, 6, 6], [4, 5, 4, 5, 4, 5, 6, 6],
    ]

    private var direction = 2
    /// The driver aims out of a side window (0x44fe54).
    public var aimsLeft: Bool { direction == 0 && yaw < -53 }
    public var aimsRight: Bool { direction == 4 && yaw > 58 }

    /// Where the head points now, in degrees.
    public private(set) var yaw: Float = 0
    public private(set) var pitch: Float = -13
    public private(set) var roll: Float = 0
    /// How far the front wheels, their difference and the rear wheels would move under the car's weight.
    private var sway = SIMD3<Float>.zero
    private let track: Float
    private let wheelbase: Float

    public init(track: Float, wheelbase: Float) {
        self.track = track
        self.wheelbase = wheelbase
    }

    /// - Parameter acceleration: of the car, in its own directions.
    public mutating func advance(_ seconds: Float, glance: Glance, acceleration: SIMD3<Float>) {
        direction = DriversView.next[direction][glance.column]
        let goal = DriversView.directions[direction], turn = 4 * seconds
        // The head never turns through the left side of the seat to look back.
        yaw = approach(yaw, goal.yaw, turn)
        pitch = approach(pitch, goal.pitch, turn)
        roll = approach(roll, goal.roll, turn)
        let dive = acceleration.z * -0.008, lean = acceleration.x * -0.008, goals = SIMD3(dive, lean, -16 * dive)
        for i in 0..<3 { sway[i] += (goals[i] - sway[i]) * min(2 * seconds, 1) }
    }

    /// From the driver's head to the car, without its place.
    public var turn: Transform {
        // A plane through both front wheels and the middle of the rear axle (0x437f90); the head stands upright on it.
        let up = simd_normalize(SIMD3(-sway.y / (2 * track), 1, (sway.z - sway.x) / (4 * wheelbase)))
        let right = simd_normalize(simd_cross(up, SIMD3(0, 0, 1)))
        let lean = Transform(SIMD4(right, 0), SIMD4(up, 0), SIMD4(simd_cross(right, up), 0), SIMD4(0, 0, 0, 1))
        let radians = SIMD3(yaw, pitch, roll) * (.pi / 180)
        return lean * Transform(aboutY: radians.x) * Transform(aboutX: radians.y) * Transform(aboutZ: radians.z)
    }
}
