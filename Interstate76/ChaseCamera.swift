import I76World
import simd

/// Follows a car from behind. The original's outside view was not taken over; this one is made for this version.
struct ChaseCamera {
    private static let distance: Float = 7
    private static let height: Float = 2.3

    /// Where the camera looks from behind the car, in radians.
    private var yaw: Float
    /// The point it looks at.
    private var target: SIMD3<Double>
    /// How much the ground pushes it up.
    private var lift = 0.0
    private(set) var camera = Camera()

    init(_ pose: Pose, on ground: Ground) {
        yaw = atan2(pose.forward.x, pose.forward.z)
        target = ChaseCamera.target(pose)
        place(on: ground, ease: 1)
    }

    private static func target(_ pose: Pose) -> SIMD3<Double> { pose.position + SIMD3(0, 1.3, 0) }

    mutating func follow(_ pose: Pose, on ground: Ground, seconds: Float) {
        // A car that stands on its nose points nowhere; the camera keeps its direction then.
        let level = SIMD2(pose.forward.x, pose.forward.z)
        if simd_length(level) > 0.3 {
            let turn = remainder(atan2(level.x, level.y) - yaw, 2 * .pi)
            yaw = remainder(yaw + turn * (1 - exp(-seconds * 5)), 2 * .pi)
        }
        // Sideways it stays with the car, in height it smooths the bumps out.
        let goal = ChaseCamera.target(pose), rise = goal.y - target.y
        target = SIMD3(goal.x, goal.y - min(max(rise * Double(exp(-seconds * 12)), -2), 2), goal.z)
        place(on: ground, ease: Double(1 - exp(-seconds * 8)))
    }

    private mutating func place(on ground: Ground, ease: Double) {
        let back = SIMD3<Double>(Double(-sin(yaw)), 0, Double(-cos(yaw)))
        let spot = target + back * Double(ChaseCamera.distance) + SIMD3(0, Double(ChaseCamera.height) - 1.3, 0)
        // High enough that no hill stands between it and the car.
        var needed = 0.0
        for part in stride(from: 0.25, through: 1, by: 0.125) {
            let p = target + (spot - target) * part
            needed = max(needed, (ground.contact(p).height + 0.7 - p.y) / part)
        }
        lift = needed > lift ? max(lift + (needed - lift) * ease, needed - 0.5) : lift + (needed - lift) * ease
        camera.position = spot + SIMD3(0, lift, 0)
        let view = SIMD3<Float>(target - camera.position)
        camera.yaw = yaw
        camera.pitch = atan2(view.y + 0.35, simd_length(SIMD2(view.x, view.z)))
    }
}
