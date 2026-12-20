import simd

/// What a car needs to know about something it hits (a record of 108 bytes in the original).
public struct Impact: Sendable {
    /// Where the car was hit, in its own space.
    public var point: SIMD3<Float>
    /// Points out of the obstacle, towards the car.
    public var normal: SIMD3<Float>
    /// Velocity of the obstacle at that point as seen from the car.
    public var direction: SIMD3<Float>
    /// Seconds until the two touch.
    public var time: Float
    /// Nil for things that do not move.
    public var other: (mass: Float, velocity: SIMD3<Float>)?
    /// What the hit does to the car.
    public var damage = 0

    /// How far ahead to look for a contact. A car that gains speed gets a little further within `dt` than it seems now,
    /// and what is inside already does not count any more. So two centimetres more, but never more than twice the time.
    static func window(_ dt: Float, _ motion: SIMD3<Float>) -> Float { dt + min(dt, 0.02 / max(simd_length(motion), 0.001)) }
}

/// A box that moves: a car as others see it, or with no motion a box-shaped part of an object.
struct MovingBox: Sendable {
    var pose: Pose
    var low: SIMD3<Float>
    var high: SIMD3<Float>
    var velocity = SIMD3<Float>.zero
    /// As in `Car`.
    var rates = SIMD3<Float>.zero

    var middle: SIMD3<Double> { pose.point((low + high) / 2) }
    var radius: Float { simd_distance(low, high) / 2 }

    /// Velocity of a point in the space of the box.
    func velocity(at point: SIMD3<Float>) -> SIMD3<Float> { velocity + pose.direction(simd_cross(point, rates)) }

    /// When a moving point enters the box, and the outward normal of the side it comes through, all in the space of the
    /// box (0x43df10). Nil for points that are inside already.
    func entry(of p: SIMD3<Float>, moving v: SIMD3<Float>) -> (time: Float, normal: SIMD3<Float>)? {
        var enter = -Float.infinity, leave = Float.infinity, side = 0
        for axis in 0..<3 {
            if abs(v[axis]) < 0.0001 {
                guard p[axis] >= low[axis], p[axis] <= high[axis] else { return nil }
                continue
            }
            let a = (low[axis] - p[axis]) / v[axis], b = (high[axis] - p[axis]) / v[axis]
            if min(a, b) > enter { (enter, side) = (min(a, b), axis) }
            leave = min(leave, max(a, b))
        }
        guard enter >= 0, enter <= leave else { return nil }
        var normal = SIMD3<Float>.zero
        normal[side] = v[side] > 0 ? -1 : 1
        return (enter, normal)
    }

    /// The first contact within `dt`, as seen from this box. Points of each box are tested against the other one
    /// (0x43ff80).
    func impact(with other: MovingBox, within dt: Float) -> Impact? {
        if let hit = pointsHit(other, within: dt) {
            return Impact(point: hit.point, normal: other.pose.direction(hit.normal), direction: -hit.motion, time: hit.time)
        }
        if let hit = other.pointsHit(self, within: dt) {
            return Impact(point: hit.place, normal: -pose.direction(hit.normal), direction: hit.motion, time: hit.time)
        }
        return nil
    }

    /// The first of eight points around this box that enters the other: the corners and the middles between them.
    /// - Returns: the point in the space of this box, the place and the normal in that of the other, the motion in the world.
    private func pointsHit(_ other: MovingBox, within dt: Float)
        -> (point: SIMD3<Float>, place: SIMD3<Float>, normal: SIMD3<Float>, motion: SIMD3<Float>, time: Float)? {
        var first: (point: SIMD3<Float>, place: SIMD3<Float>, normal: SIMD3<Float>, motion: SIMD3<Float>, time: Float)?
        for point in points(facing: other) {
            let motion = velocity(at: point) - other.velocity
            let start = other.pose.inside(pose.point(point)), step = other.pose.components(of: motion)
            if let hit = other.entry(of: start, moving: step), hit.time <= Impact.window(dt, motion), hit.time < first?.time ?? .infinity {
                first = (point, start + step * hit.time, hit.normal, motion, hit.time)
            }
        }
        return first
    }

    /// How to get out of another box that this one has turned into: the shortest way, seen from this box. Points that are
    /// more than a metre inside do not count; something that starts inside a building may drive out of it.
    func overlap(with other: MovingBox) -> SIMD3<Float> {
        func deepest(_ box: MovingBox, in other: MovingBox) -> SIMD3<Float> {
            var way = SIMD3<Float>.zero, depth: Float = 0
            for point in box.points(facing: other) {
                let p = other.pose.inside(box.pose.point(point))
                let sides = [(p.x - other.low.x, SIMD3<Float>(-1, 0, 0)), (other.high.x - p.x, SIMD3(1, 0, 0)),
                             (p.z - other.low.z, SIMD3(0, 0, -1)), (other.high.z - p.z, SIMD3(0, 0, 1))]
                guard p.y > other.low.y, p.y < other.high.y, let side = sides.min(by: { $0.0 < $1.0 }), side.0 > depth, side.0 < 1 else { continue }
                (depth, way) = (side.0, other.pose.direction(side.1) * side.0)
            }
            return way
        }
        let own = deepest(self, in: other), others = deepest(other, in: self)
        return simd_length_squared(own) >= simd_length_squared(others) ? own : -others
    }

    /// The corners and the middles between them, in the original's order. It matters: a car that hits a wall dead straight
    /// touches it with three points at once, the first one counts, and as that is a corner the car is turned aside.
    private func points(facing other: MovingBox) -> [SIMD3<Float>] {
        let x = (low.x + high.x) / 2, y = height(facing: other), z = (low.z + high.z) / 2
        return [SIMD3(low.x, y, low.z), SIMD3(x, y, low.z), SIMD3(high.x, y, low.z), SIMD3(high.x, y, z),
                SIMD3(high.x, y, high.z), SIMD3(x, y, high.z), SIMD3(low.x, y, high.z), SIMD3(low.x, y, z)]
    }

    /// The original takes the points at half height. Cars would then drive through the foot of everything that is much
    /// higher than they are, so here they are taken where the two boxes stand side by side.
    private func height(facing other: MovingBox) -> Float {
        let half = (low.y + high.y) / 2
        guard pose.up.y > 0.7, other.pose.up.y > 0.7 else { return half }
        let offset = Float(other.pose.position.y - pose.position.y)
        let from = max(low.y, other.low.y + offset), to = min(high.y, other.high.y + offset)
        guard from <= to else { return half }
        return half >= from && half <= to ? half : (from + to) / 2
    }
}

extension Pose {
    /// A direction of the world in the space of the pose.
    func components(of d: SIMD3<Float>) -> SIMD3<Float> { SIMD3(simd_dot(right, d), simd_dot(up, d), simd_dot(forward, d)) }
    /// A place in the world in the space of the pose.
    func inside(_ p: SIMD3<Double>) -> SIMD3<Float> { components(of: SIMD3<Float>(p - position)) }

    /// Something placed in the space of an object that stands in the world.
    init(_ place: Transform, in object: Transform) {
        self.init(object * place)
        position = SIMD3<Double>(object.origin) + SIMD3<Double>(object.direction(place.origin))
    }

    /// Something placed in the space of a car.
    init(_ place: Transform, in car: Pose) {
        self.init(car.axes * place)
        position = car.point(place.origin)
    }
}
