import I76Formats
import simd

/// A helicopter as a mission places it.
public struct SceneFlyer: Sendable {
    public let model: Int
    public let start: Transform
    public let low: SIMD3<Float>
    public let high: SIMD3<Float>
    /// How much damage it takes.
    public let health: Int
    public let side: Int
}

/// A helicopter on its way. Only its orders are those of the original; how it flies was made for this version.
struct Flyer: Sendable {
    let scene: SceneFlyer
    private(set) var pose: Pose
    private(set) var last: Pose
    private(set) var velocity = SIMD3<Float>.zero
    var health: Int
    var isGone = false
    /// Metres above the ground.
    var height: Float
    var order: Order?
    var isOrdered = false
    var hasArrived = false
    var contacts = Contacts()
    private var point = 0

    init(_ scene: SceneFlyer, on ground: Ground) {
        self.scene = scene
        pose = Pose(scene.start)
        last = pose
        health = scene.health
        height = max(Float(pose.position.y - ground.terrain.contact(x: pose.position.x, z: pose.position.z).height), 0)
    }

    var box: MovingBox { MovingBox(pose: pose, low: scene.low, high: scene.high, velocity: velocity) }

    mutating func take(_ order: Order) {
        if !order.isLike(self.order) { (point, hasArrived) = (0, false) }
        (self.order, isOrdered) = (order, true)
    }

    mutating func place(at p: SIMD2<Double>, heading: Float, speed: Float, on ground: Ground) {
        pose = Pose(Transform(aboutY: heading))
        pose.position = SIMD3(p.x, ground.terrain.contact(x: p.x, z: p.y).height + Double(height), p.y)
        velocity = pose.forward * speed
        last = pose
        point = 0
    }

    /// - Parameter goal: where somebody is that it follows or attacks.
    mutating func fly(_ dt: Float, along paths: [Script.Path], to goal: SIMD3<Double>?, on ground: Ground) {
        last = pose
        var wanted = SIMD2<Float>.zero, aim: SIMD2<Float>?
        let here = SIMD2(pose.position.x, pose.position.z)
        if isOrdered, let order, let (index, speed) = order.path, paths.indices.contains(index), !paths[index].points.isEmpty {
            let points = paths[index].points
            if simd_distance(here, SIMD2<Double>(points[point])) < 40 {
                if point == points.count - 1 { (hasArrived, point) = (true, 0) } else { point += 1 }
            }
            let way = SIMD2<Float>(SIMD2<Double>(points[point]) - here)
            if simd_length(way) > 1 { wanted = simd_normalize(way) * speed }
            aim = way
        } else if isOrdered, let goal {
            let way = SIMD2<Float>(SIMD2(goal.x, goal.z) - here), distance = simd_length(way)
            if distance > 40 { wanted = way / distance * min(distance - 40, 25) }
            aim = way
        }
        let level = SIMD2(velocity.x, velocity.z), change = wanted - level, most = 8 * dt
        let next = simd_length(change) > most ? level + simd_normalize(change) * most : wanted
        let floor = ground.terrain.contact(x: pose.position.x, z: pose.position.z).height + Double(height)
        let climb = min(max(Float(floor - pose.position.y) * 0.8, -8), 8)
        velocity = SIMD3(next.x, climb, next.y)
        pose.position += SIMD3<Double>(velocity * dt)
        // It turns to where it goes and leans into its way.
        var heading = atan2(pose.forward.x, pose.forward.z)
        if let aim, simd_length(aim) > 1 { heading += min(max(remainder(atan2(aim.x, aim.y) - heading, 2 * .pi), -dt), dt) }
        let position = pose.position, tilt = min(simd_length(next) * 0.006, 0.25)
        pose = Pose(Transform(aboutY: heading) * Transform(aboutX: tilt))
        pose.position = position
    }
}

/// Who has done something to a car or a building, and when: the number of the script's run.
struct Contacts: Sendable {
    var shotBy: Actor = .nothing
    var rammedBy: Actor = .nothing
    /// Whichever came last.
    var attackedBy: Actor = .nothing
    private var shot = -10
    private var rammed = -10
    /// The player has brought it to its end.
    var isPlayersFault = false

    init() {}

    enum Kind { case shot, rammed }

    mutating func note(_ kind: Kind, by actor: Actor, at run: Int) {
        attackedBy = actor
        switch kind {
        case .shot: (shotBy, shot) = (actor, run)
        case .rammed: (rammedBy, rammed) = (actor, run)
        }
    }

    /// In this run or the one before. Asking forgets it.
    mutating func wasShot(at run: Int) -> Bool { defer { shot = -10 }; return run - shot <= 1 }
    mutating func wasRammed(at run: Int) -> Bool { defer { rammed = -10 }; return run - rammed <= 1 }
    mutating func wasAttacked(at run: Int) -> Bool { defer { (shot, rammed) = (-10, -10) }; return run - max(shot, rammed) <= 1 }
}

/// A part of a building that slides open, such as a gate or a garage door (0x46d210 and 0x46d2e0).
public struct SceneGate: Sendable {
    /// Of the building: an index into `MissionScene.instances`.
    public let instance: Int
    /// The part of the building's file that the gate is.
    public let part: Int
    public let model: Int
    /// The gate in the building while it is closed, and how far it goes, in metres along the building's axes.
    public let place: Transform
    public let way: SIMD3<Float>
    /// Seconds in which it would be there if it did not slow down.
    public let time: Float
}

struct Gate: Sendable {
    let scene: SceneGate
    let building: Transform
    /// 0 is closed, 1 open.
    private(set) var opening: Float = 0
    private(set) var last: Float = 0
    private var goal: Float = 0

    init(_ scene: SceneGate, of building: Transform) {
        self.scene = scene
        self.building = building
    }

    /// Opens it, or closes it again. While it moves nothing happens.
    mutating func trigger() { if opening == goal { goal = 1 - goal } }

    /// - Returns: whether it has moved.
    mutating func step(_ dt: Float) -> Bool {
        last = opening
        guard opening != goal else { return false }
        opening += (goal - opening) * min(dt / max(scene.time, 0.01), 1)
        if abs(goal - opening) * simd_length(scene.way) < 0.2 { opening = goal }
        return true
    }

    func instance(_ t: Float) -> MovingInstance {
        var place = scene.place
        place.columns.3 += SIMD4(scene.way * (last + (opening - last) * t), 0)
        let pose = Pose(place, in: building)
        return MovingInstance(model: scene.model, position: pose.position, turn: pose.axes)
    }
}
