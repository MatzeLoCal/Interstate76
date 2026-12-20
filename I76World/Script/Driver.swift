import I76Formats
import simd

/// Something in a mission that its script speaks of.
public enum Actor: Sendable, Hashable {
    /// A place in the drive's list of cars. 0 is the player's.
    case car(Int)
    /// Scenery: an index into `MissionScene.instances`.
    case object(Int)
    /// A helicopter: an index into `MissionScene.flyers`.
    case flyer(Int)
    case nothing
}

/// What the script of a mission can tell a driver to do (0x412830 and the table at 0x4c3e50).
enum Order: Sendable, Equatable {
    case sit, hide
    /// Fights in the ways of Claude/Docs/FIGHTING.md.
    case attack(Actor)
    /// Stays where it is and shoots at somebody who comes into sight (0x40af00 and 0x414ef0).
    case protect(Actor)
    /// Along a path, from one of its points to the next.
    case drive(path: Int, speed: Float)
    /// The same away from somebody, and the same from the nearest point on.
    case evade(path: Int, speed: Float, Actor), race(path: Int, speed: Float, Actor)
    /// Stays at a place beside somebody, in metres to the right and ahead.
    case follow(Actor, right: Float, ahead: Float)

    var path: (index: Int, speed: Float)? {
        switch self {
        case .drive(let path, let speed), .evade(let path, let speed, _), .race(let path, let speed, _): (path, speed)
        default: nil
        }
    }

    /// The same order, though perhaps at another speed.
    func isLike(_ other: Order?) -> Bool {
        switch (self, other) {
        case (.drive(let a, _), .drive(let b, _)): a == b
        case (.evade(let a, _, let x), .evade(let b, _, let y)), (.race(let a, _, let x), .race(let b, _, let y)): a == b && x == y
        case (.follow(let a, _, _), .follow(let b, _, _)): a == b
        default: self == other
        }
    }
}

/// Somebody at the wheel who follows orders.
struct Driver: Sendable {
    private enum Maneuver: Sendable {
        /// Out of a place where it is stuck, then straight on.
        case backOut(seconds: Float, steering: Float), straightOn(seconds: Float)
    }

    private(set) var order: Order?
    /// The script gave the order in its last run. Otherwise hands and feet stay where they are.
    var isOrdered = false
    /// It has reached the end of its path since it was last asked.
    var hasArrived = false
    /// It is at its place beside the one it follows.
    var isBeside = false
    /// How well it uses the pedals and the wheel, 0 to 1 (+0xa81c and +0xa820). The original begins every driver with
    /// the lowest skill (0x415640); scripts give more.
    var throttleSkill: Float = Driver.skills[4]
    var steeringSkill: Float = Driver.skills[4]
    /// How readily and how carefully it shoots, 0 to 1 (+0xa824 and +0xa828).
    var fireSkill: Float = Driver.fireSkills[4]
    var accuracy: Float = Driver.accuracies[4]
    /// 0 to 4: what setAgg calls 1 to 5 (+0xa818). The original begins with 4.
    var aggression = 4
    var fight = Fight()
    /// A shot has hit the car since the driver last thought about it.
    var wasShot = false
    /// Its own throws of the dice.
    var dice = Chance()
    /// Looks for a way around ground that cannot be driven on.
    var avoids = true
    var controls = Controls()
    private(set) var pathPoint = 0
    private(set) var route: [SIMD2<Double>] = []
    private var next = 0
    private var maneuver: Maneuver?
    /// Seconds without getting anywhere.
    private var stuck: Float = 0
    /// Seconds until it looks again for a way to somebody who moves.
    private var patience: Float = 0

    /// What setSkill calls 1 to 5 (0x40bc70): for driving, and for shooting.
    static let skills: [Float] = [1, 0.8, 0.6, 0.5, 0.4]
    static let fireSkills: [Float] = [1, 0.8, 0.6, 0.4, 0.2]
    static let accuracies: [Float] = [1, 0.9, 0.8, 0.7, 0.6]

    mutating func take(_ order: Order) {
        isOrdered = true
        if !order.isLike(self.order) {
            (route, next, pathPoint, maneuver, stuck, hasArrived, isBeside) = ([], 0, 0, nil, 0, false, false)
            fight = Fight()
        }
        self.order = order
    }

    /// Forgets the way but not the order, after the car was put elsewhere.
    mutating func lookAgain() { (route, next, maneuver, stuck) = ([], 0, nil, 0) }

    mutating func start(at point: Int) { pathPoint = point }

    var plan: String {
        let ahead = route.dropFirst(next).prefix(4).map { "\(Int($0.x)) \(Int($0.y))" }.joined(separator: ", ")
        return "point \(pathPoint), \(next) of \(route.count): \(ahead)\(maneuver == nil ? "" : ", \(maneuver!)")"
    }

    /// Where it drives.
    struct Surroundings {
        var roads: RoadMap
        var ground: Ground
        var paths: [Script.Path]
        var obstacles = Obstacles()
        /// The one it follows.
        var leader: (pose: Pose, velocity: SIMD3<Float>)?
        /// The one it fights.
        var target: Opponent?
        /// The other cars nearby.
        var others: [(place: SIMD3<Double>, velocity: SIMD3<Float>, radius: Float)] = []
    }

    /// Decides what to do with the pedals and the wheel until the next step.
    mutating func drive(_ car: Car, in world: Surroundings, _ dt: Float) {
        guard isOrdered, let order else { return }
        switch order {
        case .sit, .hide:
            controls = Controls(throttle: -1, steering: 0)
        case .attack:
            guard let target = world.target else { controls = Controls(throttle: -1, steering: 0); break }
            fight(car, target, in: world, dt)
        case .protect:
            controls = Controls(throttle: -1, steering: 0)
        case .drive, .evade, .race:
            followPath(order, car, in: world, dt)
        case .follow(_, let right, let ahead):
            guard let leader = world.leader else { controls = Controls(throttle: -1, steering: 0); break }
            follow(leader, right: right, ahead: ahead, car, in: world, dt)
        }
    }

    // MARK: Paths

    /// 0x420d30 looks for a way to the next point of the path, 0x420ed0 follows it.
    private mutating func followPath(_ order: Order, _ car: Car, in world: Surroundings, _ dt: Float) {
        guard let (index, speed) = order.path, world.paths.indices.contains(index), !world.paths[index].points.isEmpty else { return }
        let points = world.paths[index].points.map { SIMD2<Double>($0) }, here = SIMD2(car.pose.position.x, car.pose.position.z)
        pathPoint = min(pathPoint, points.count - 1)
        if route.isEmpty { look(for: points[pathPoint], from: here, in: world) }
        // Close enough to go on to the next one.
        if simd_distance(here, points[pathPoint]) < 40 {
            let isLast = pathPoint == points.count - 1
            if isLast { hasArrived = true }
            pathPoint = isLast ? 0 : pathPoint + 1
            if points.count > 1 { look(for: points[pathPoint], from: here, in: world) }
        }
        while next + 1 < route.count, hasPassed(route[next], on: here) { next += 1 }
        if next + 1 >= route.count, simd_distance(here, route.last ?? here) < 10, simd_distance(points[pathPoint], route.last ?? here) > 20 {
            // The search had ended before the goal. If it does not get any further, straight on.
            let reached = simd_distance(points[pathPoint], here)
            look(for: points[pathPoint], from: here, in: world)
            if simd_distance(points[pathPoint], route.last ?? here) > reached - 20 { (route, next) = ([points[pathPoint]], 0) }
        }
        steer(car, towards: goal(from: here), beyond: goal(from: here, in: 40), speed: speed, in: world, dt)
    }

    mutating func look(for goal: SIMD2<Double>, from here: SIMD2<Double>, in world: Surroundings) {
        route = world.roads.way(from: here, to: goal, on: world.ground, avoids: avoids)
        if route.isEmpty { route = [goal] }
        // Not back to where it just came from.
        next = 0
        while next + 1 < route.count, simd_distance(route[next], here) > simd_distance(route[next + 1], here) || hasPassed(route[next], on: here) { next += 1 }
    }

    func hasPassed(_ point: SIMD2<Double>, on here: SIMD2<Double>) -> Bool {
        let way = route[next + 1] - point, back = here - point
        let lengths = simd_length(way) * simd_length(back)
        return lengths < 1e-6 || simd_dot(way, back) / lengths > -0.1 || simd_length(back) < 3
    }

    /// The place so many metres further along the way. The original's drivers look 11 metres ahead.
    func goal(from here: SIMD2<Double>, in distance: Double = 11) -> SIMD2<Double> {
        guard var point = route.indices.contains(next) ? route[next] : route.last else { return here }
        var rest = distance - simd_distance(here, point), i = next
        while rest > 0, i + 1 < route.count {
            let way = route[i + 1] - route[i], length = simd_length(way)
            if length >= rest { return route[i] + way * (rest / max(length, 1e-6)) }
            rest -= length
            i += 1
            point = route[i]
        }
        return point
    }

    // MARK: Beside somebody

    /// 0x41ef40.
    mutating func follow(_ leader: (pose: Pose, velocity: SIMD3<Float>), right: Float, ahead: Float, _ car: Car, in world: Surroundings, _ dt: Float) {
        let level = simd_normalize(SIMD2(leader.pose.forward.x, leader.pose.forward.z) + SIMD2(1e-6, 0))
        let offset = SIMD2(level.y, -level.x) * right + level * ahead
        let goal = SIMD2(leader.pose.position.x, leader.pose.position.z) + SIMD2<Double>(offset), here = SIMD2(car.pose.position.x, car.pose.position.z)
        let distance = Float(simd_distance(goal, here)), pace = simd_length(leader.velocity)
        if distance < 2.5 { isBeside = true }
        // Far away it looks for a road, like everybody who has to get somewhere.
        var aim = goal, beyond: SIMD2<Double>?
        if distance > 60 {
            patience -= dt
            if route.isEmpty || patience <= 0 && simd_distance(route[route.count - 1], goal) > Double(distance) / 3 {
                look(for: goal, from: here, in: world)
                patience = 2
            }
            while next + 1 < route.count, hasPassed(route[next], on: here) { next += 1 }
            aim = self.goal(from: here)
            beyond = self.goal(from: here, in: 40)
        } else {
            route = []
            // A place that moves away is aimed at a little ahead, so that the car does not weave behind it.
            if pace > 1 { aim += SIMD2<Double>(SIMD2(leader.velocity.x, leader.velocity.z)) * Double(min(distance / max(car.speed, 5), 1.5)) }
        }
        if pace < 1 {
            if distance < 4 { controls = Controls(throttle: -1, steering: 0); return }
            steer(car, towards: aim, beyond: beyond, speed: max(0.3 * (distance - 1), 1), in: world, dt)
        } else {
            let faster = distance > 150 ? 1000 : distance > 50 ? pace + 0.7 * (distance - 2) : pace + 0.4 * (distance - 1)
            // Already in front of its place, it waits for the leader.
            let isAhead = simd_dot(SIMD2<Float>(here - goal), level) > 0 && distance < 60
            steer(car, towards: isAhead ? here + SIMD2<Double>(level * 20) : aim, beyond: isAhead ? nil : beyond, speed: isAhead ? max(pace - 0.4 * distance, 0) : faster, in: world, dt)
        }
    }

    // MARK: Pedals and wheel

    /// - Parameter beyond: where the way leads after the goal, to see in time what stands there.
    /// - Parameter rams: goes into other cars instead of around them.
    mutating func steer(_ car: Car, towards goal: SIMD2<Double>, beyond: SIMD2<Double>? = nil, speed: Float, in world: Surroundings, rams: Bool = false, _ dt: Float) {
        let here = SIMD2(car.pose.position.x, car.pose.position.z)
        var way = SIMD2<Float>(goal - here), wanted = speed
        if !rams { (way, wanted) = avoid(world.others, car, way, wanted) }
        if maneuver == nil { way = open(way, beyond.map { SIMD2<Float>($0 - here) }, car, in: world) }
        let ahead = atan2(car.pose.forward.x, car.pose.forward.z), turn = simd_length(way) > 0.1 ? remainder(ahead - atan2(way.x, way.y), 2 * .pi) : 0

        switch maneuver {
        case .backOut(let seconds, let steering):
            let isOver = seconds <= 0 || car.speed > 8 && seconds < 2 || seconds < 2 && abs(turn) < 0.2
            maneuver = isOver ? .straightOn(seconds: 1.5) : .backOut(seconds: seconds - dt, steering: steering)
            controls = Controls(throttle: car.speed > 8 ? 0 : 0.6, steering: steering)
            controls.lever = .reverse
            return
        case .straightOn(let seconds):
            maneuver = seconds > 0 ? .straightOn(seconds: seconds - dt) : nil
            if car.forwardSpeed > -0.5 {
                controls = Controls(throttle: car.pedal(for: min(wanted, car.cruisingSpeed), skill: throttleSkill), steering: car.wheel(for: turn, skill: steeringSkill) / 2)
                return
            }
        case nil: break
        }

        if car.forwardSpeed < -0.05 {
            // Rolling backwards it brakes first.
            controls = Controls(throttle: -1, steering: turn > 0 ? -1 : 1)
            return
        }
        let steering = car.wheel(for: turn, skill: steeringSkill)
        if abs(steering) > 0.45 { wanted = min(wanted, car.cruisingSpeed) }
        controls = Controls(throttle: car.pedal(for: wanted, skill: throttleSkill), steering: steering)

        stuck = wanted > 2 && car.speed < 1 ? stuck + dt : 0
        if stuck > 1.5 {
            stuck = 0
            maneuver = .backOut(seconds: 4, steering: turn > 0 ? -0.95 : 0.95)
        }
    }

    /// The direction nearest to the wanted one in which no scenery stands in the way. Also a rule of this version.
    private func open(_ near: SIMD2<Float>, _ beyond: SIMD2<Float>?, _ car: Car, in world: Surroundings) -> SIMD2<Float> {
        let way = beyond ?? near, length = simd_length(way), needed = min(length, max(car.speed * 1.5, 10))
        guard simd_length(near) > 1, length > 1 else { return near }
        let here = SIMD2(car.pose.position.x, car.pose.position.z), half = car.spec.high.x + 0.4
        func free(_ direction: SIMD2<Float>) -> Float {
            let side = SIMD2(direction.y, -direction.x) * half
            return min(world.obstacles.free(from: here + SIMD2<Double>(side), along: direction, needed, on: world.ground.terrain),
                       world.obstacles.free(from: here - SIMD2<Double>(side), along: direction, needed, on: world.ground.terrain))
        }
        if free(simd_normalize(near)) >= needed { return near }
        let direct = way / length
        var best = (way: direct, free: free(direct))
        if best.free >= needed { return way }
        for angle: Float in [0.12, 0.25, 0.4, 0.6, 0.85, 1.15] {
            for turn in [angle, -angle] {
                let direction = SIMD2(direct.x * cos(turn) + direct.y * sin(turn), direct.y * cos(turn) - direct.x * sin(turn)), open = free(direction)
                if open >= needed { return direction * length }
                if open > best.free + 3 { best = (direction, open) }
            }
        }
        return best.way * length
    }

    /// Goes around cars that are in the way, or slows down behind them. The original tries out many movements in advance
    /// (0x41b270); this is a simple rule of this version.
    private func avoid(_ others: [(place: SIMD3<Double>, velocity: SIMD3<Float>, radius: Float)], _ car: Car, _ way: SIMD2<Float>, _ speed: Float) -> (SIMD2<Float>, Float) {
        let own = SIMD2(car.velocity.x, car.velocity.z), pace = simd_length(own)
        guard pace > 1, simd_length(way) > 0.1 else { return (way, speed) }
        let ahead = simd_normalize(way), right = SIMD2(ahead.y, -ahead.x)
        var nearest: (time: Float, side: Float, room: Float, pace: Float)?
        for other in others {
            let there = SIMD2<Float>(Float(other.place.x - car.pose.position.x), Float(other.place.z - car.pose.position.z))
            let motion = SIMD2(other.velocity.x, other.velocity.z), along = simd_dot(there, ahead), closing = pace - simd_dot(motion, ahead)
            guard along > 0, closing > 1 else { continue }
            let time = along / closing, side = simd_dot(there, right) + simd_dot(motion, right) * time, room = other.radius + 1.6
            guard time < 2.5, abs(side) < room, time < nearest?.time ?? .infinity else { continue }
            nearest = (time, side, room, simd_dot(motion, ahead))
        }
        guard let nearest else { return (way, speed) }
        // Past it on the side where there is more room.
        let shift = nearest.side > 0 ? nearest.side - nearest.room : nearest.side + nearest.room, length = max(nearest.time * pace, 6)
        return (ahead * length + right * shift, nearest.time < 1 ? min(speed, max(nearest.pace, 4)) : speed)
    }
}

// MARK: What a driver knows about the car

extension Car {
    /// The seconds between two pictures that the original's drivers reckon with (0x49c7a0).
    private static let moment: Float = 0.06

    /// Turning rate per speed at full lock.
    private var curvature: Float { 1 / (2 * spec.wheelbase) }

    /// The speed at which the wheels just hold at full lock on good ground (0x40f8f0).
    var cruisingSpeed: Float { (goodGrip / curvature).squareRoot() }
    /// In arcade mode the limit of grip (0x40ffd2).
    private var goodGrip: Float { isArcade ? holding : [0, 1, 4, 5].reduce(0) { $0 + (spec.wheels[$1]?.grip ?? 0) } * Car.turning }

    /// How far to turn the wheel (0x40fe80).
    /// - Parameter turn: radians to the left.
    func wheel(for turn: Float, skill: Float) -> Float {
        guard !airborne, speed > 0.1 else { return 0 }
        let needed = curvature * speed * speed
        let wheel = turn * skill / Car.moment * (needed > holding ? speed / max(holding, 0.001) : 1 / (curvature * speed))
        // Less on ground that does not hold the car as well as a road (0x43c6f0).
        let most = min(1, fullHolding / max(min(needed, goodGrip), 0.001), 0.9999)
        return min(max(wheel, -most), most)
    }

    /// How far to press the throttle, or the brake below 0, to get to a speed without sliding (0x40f9c0).
    func pedal(for wanted: Float, skill: Float) -> Float {
        guard !airborne else { return 0 }
        let change = (wanted - speed) / Car.moment, needed = change * (change > 0 ? skill : 1) + resistance
        if needed > 0 {
            let full = max(engine.output / spec.mass / max(speed, 1), 0.0001)
            return min(needed / full, 0.75 + 0.25 * skill, rearHolding / full * 0.9999)
        }
        let full = max(spec.brakes * condition.brakeForce * 8 * extras.brakes, 0.0001)
        return -min(-needed / full, 1, fullHolding / full * 0.9999)
    }
}
