import simd

/// A camera in the game's left-handed space.
struct Camera {
    var position: SIMD3<Double> = .zero
    /// Radians, 0 looks along +z, positive turns right.
    var yaw: Float = 0
    /// Radians, positive looks up.
    var pitch: Float = 0
    /// Vertical field of view in radians.
    var fieldOfView: Float = 60 * .pi / 180
    /// Set for a camera that is fixed to something, such as the driver's head: its directions instead of `yaw` and `pitch`.
    var turn: simd_float4x4?

    init() {}

    init(_ eye: (position: SIMD3<Double>, turn: simd_float4x4), fieldOfView: Float) {
        position = eye.position
        turn = eye.turn
        self.fieldOfView = fieldOfView
    }

    /// Behind and above a place in the world.
    init(behind start: simd_float4x4) {
        let forward = start.columns.2
        yaw = atan2(forward.x, forward.z)
        pitch = -0.12
        position = SIMD3<Double>(Double(start.columns.3.x - forward.x * 9), Double(start.columns.3.y + 3), Double(start.columns.3.z - forward.z * 9))
    }

    private func axis(_ column: SIMD4<Float>?) -> SIMD3<Float>? { column.map { SIMD3($0.x, $0.y, $0.z) } }
    var forward: SIMD3<Float> { axis(turn?.columns.2) ?? SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
    var right: SIMD3<Float> { axis(turn?.columns.0) ?? SIMD3(cos(yaw), 0, -sin(yaw)) }
    var up: SIMD3<Float> { simd_cross(forward, right) }

    static let near: Float = 0.1

    private var rotation: simd_float4x4 {
        simd_float4x4(rows: [SIMD4(right, 0), SIMD4(up, 0), SIMD4(forward, 0), SIMD4(0, 0, 0, 1)])
    }

    /// Reversed depth: 1 at the near plane, 0 infinitely far away, or at `far`; what lies beyond is not drawn.
    private func projection(aspect: Float, far: Float?) -> simd_float4x4 {
        let y = 1 / tan(fieldOfView / 2), n = Camera.near
        guard let far, far > n else {
            return simd_float4x4(SIMD4(y / aspect, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, 0, 1), SIMD4(0, 0, n, 0))
        }
        return simd_float4x4(SIMD4(y / aspect, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, -n / (far - n), 1), SIMD4(0, 0, n * far / (far - n), 0))
    }

    /// For places relative to the camera.
    func viewProjection(aspect: Float, far: Float? = nil) -> simd_float4x4 { projection(aspect: aspect, far: far) * rotation }

    /// Turns a point on the screen (-1...1) into a direction.
    func clipToWorld(aspect: Float) -> simd_float4x4 {
        let y = tan(fieldOfView / 2)
        return simd_float4x4(SIMD4(right * y * aspect, 0), SIMD4(up * y, 0), .zero, SIMD4(forward, 0))
    }
}
