import I76Formats
import simd

/// The camera of the scenes that the script plays (0x49d420 to 0x49e0a0).
struct SceneView: Sendable {
    enum Shot: Sendable, Equatable {
        enum Aim: Sendable, Equatable {
            case actor(Actor)
            /// Radians: nose down, roll to the left, to the right.
            case angles(SIMD3<Float>)
        }

        /// Fixed to somebody, at a place in metres along their axes. Angles count from where they look.
        case beside(Actor, SIMD3<Float>, Aim)
        /// On a path at a height above the ground, moving along it.
        case path(Int, height: Float, speed: Float, Aim)
        /// Behind the first one, seen towards the second.
        case behind(Actor, towards: Actor, distance: Float, height: Float)

        /// The same camera, though its numbers may have changed a little.
        func continues(_ other: Shot?) -> Bool {
            switch (self, other) {
            case (.path(let a, _, _, _), .path(let b, _, _, _)): a == b
            default: false
            }
        }
    }

    /// The script has taken the view away from the player.
    private(set) var isOn = false
    private(set) var shot: Shot?
    /// The end of the path was reached since the script last asked.
    var hasArrived = false
    /// The path's point behind the camera, and the part of the way to the next one.
    private var point = 0
    private var part: Float = 0
    /// Where a camera on a path is shown: it follows its place softly.
    private(set) var place: SIMD3<Double>?
    private var lastPlace: SIMD3<Double>?

    /// Never lower than this above the ground.
    static let lowest = 0.5

    mutating func turnOn() { if !isOn { (isOn, shot, place, lastPlace) = (true, nil, nil, nil) } }
    mutating func turnOff() { (isOn, shot, place, lastPlace) = (false, nil, nil, nil) }

    mutating func show(_ shot: Shot) {
        if !shot.continues(self.shot) { (point, part, place, lastPlace) = (0, 0, nil, nil) }
        self.shot = shot
    }

    mutating func advance(_ dt: Float, along paths: [Script.Path], on ground: Ground) {
        guard isOn, case .path(let index, let height, let speed, _) = shot, paths.indices.contains(index), !paths[index].points.isEmpty else { return }
        let points = paths[index].points
        var wanted = points[min(point, points.count - 1)]
        if point + 1 < points.count {
            let way = points[point + 1] - points[point]
            part += dt * speed / max(simd_length(way), 0.01)
            wanted += way * min(part, 1)
            if part > 1 {
                (part, point) = (0, point + 1)
                if point + 1 >= points.count { (hasArrived, point) = (true, 0) }
            }
        } else if speed > 0 {
            hasArrived = true
        }
        var goal = SIMD3(Double(wanted.x), 0, Double(wanted.y))
        goal.y = ground.terrain.contact(x: goal.x, z: goal.z).height + Double(height)
        lastPlace = place ?? goal
        // The original moves it by 0.3 of the way in each of its pictures, about 20 per second.
        place = place.map { $0 + (goal - $0) * Double(1 - pow(0.7, dt * 20)) } ?? goal
    }

    /// Between the last two steps.
    func shownPlace(_ t: Float) -> SIMD3<Double>? { place.map { (lastPlace ?? $0) + ($0 - (lastPlace ?? $0)) * Double(t) } }
}

extension Drive {
    /// Where the script's camera is and how it is turned, as long as it shows a scene.
    public var scene: (position: SIMD3<Double>, turn: Transform)? {
        guard let script, script.view.isOn, let shot = script.view.shot else { return nil }
        let t = remainder / Drive.step
        var place: SIMD3<Double>, turn: Transform
        switch shot {
        case .beside(let actor, let offset, let aim):
            guard let pose = shownPose(of: actor, t) else { return nil }
            place = pose.point(offset)
            lift(&place)
            switch aim {
            case .actor(let other): turn = look(from: place, at: other, t) ?? pose.axes
            case .angles(let angles): turn = pose.axes * Drive.turn(angles)
            }
        case .path(_, _, _, let aim):
            guard let shown = script.view.shownPlace(t) else { return nil }
            place = shown
            lift(&place)
            switch aim {
            case .actor(let other): turn = look(from: place, at: other, t) ?? matrix_identity_float4x4
            case .angles(let angles): turn = Drive.turn(angles)
            }
        case .behind(let actor, let other, let distance, let height):
            guard let pose = shownPose(of: actor, t), var goal = shownPose(of: other, t)?.position else { return nil }
            goal.y -= 2
            let way = goal - pose.position, length = simd_length(way)
            place = pose.position - (length > 0.01 ? way / length : SIMD3(0, 0, 1)) * Double(distance) + SIMD3(0, Double(height), 0)
            lift(&place)
            turn = Drive.turn(towards: goal - place)
        }
        return (place, turn)
    }

    private func lift(_ place: inout SIMD3<Double>) {
        place.y = max(place.y, ground.terrain.contact(x: place.x, z: place.z).height + SceneView.lowest)
    }

    private func look(from place: SIMD3<Double>, at actor: Actor, _ t: Float) -> Transform? {
        middle(of: actor, t).map { Drive.turn(towards: $0 - place) }
    }

    private static func turn(towards way: SIMD3<Double>) -> Transform {
        guard simd_length(way) > 0.01 else { return matrix_identity_float4x4 }
        let forward = simd_normalize(SIMD3<Float>(way)), side = abs(forward.y) > 0.999 ? SIMD3<Float>(1, 0, 0) : simd_normalize(simd_cross(SIMD3(0, 1, 0), forward))
        return Transform(SIMD4(side, 0), SIMD4(simd_cross(forward, side), 0), SIMD4(forward, 0), SIMD4(0, 0, 0, 1))
    }

    /// 0x493e60: first the roll, then up or down, then to the side.
    private static func turn(_ angles: SIMD3<Float>) -> Transform {
        let s = sin(angles.y), c = cos(angles.y)
        let roll = Transform(SIMD4(c, s, 0, 0), SIMD4(-s, c, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
        return Transform(aboutY: angles.z) * Transform(aboutX: angles.x) * roll
    }
}
