import I76Formats
import simd

/// The game's space is left-handed: x to the right, y up, z forward, in metres.
public typealias Transform = simd_float4x4

extension simd_float4x4 {
    public init(_ placement: Placement) {
        self.init(SIMD4(placement.right, 0), SIMD4(placement.up, 0), SIMD4(placement.forward, 0), SIMD4(placement.origin, 1))
    }

    public var origin: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }

    public func point(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let r = self * SIMD4(p, 1)
        return SIMD3(r.x, r.y, r.z)
    }

    public func direction(_ d: SIMD3<Float>) -> SIMD3<Float> {
        let r = self * SIMD4(d, 0)
        return SIMD3(r.x, r.y, r.z)
    }
}
