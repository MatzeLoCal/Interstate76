import I76Formats
import simd

/// What the driver does.
public struct Controls: Sendable {
    /// -1 brakes fully, 1 is full throttle.
    public var throttle: Float = 0
    /// -1 is fully right, 1 fully left.
    public var steering: Float = 0
    public var handbrake = false
    /// The trigger: for the chosen weapons, or for the pistol while a hand is out of the window.
    public var fire = false
    /// Triggers for single weapons, one bit for each line of the dashboard.
    public var rows: UInt8 = 0
    /// The window that the driver holds the pistol out of.
    public var hand: FittedWeapon.Aim?
    /// The player honks for as long as it is down (G in the original's input.map).
    public var horn = false
    /// Where a driver who follows orders wants the lever of the gearbox.
    var lever = GearSelector.drive

    public init() {}

    public init(throttle: Float, steering: Float, handbrake: Bool = false) {
        self.throttle = throttle
        self.steering = steering
        self.handbrake = handbrake
    }
}

/// Place and orientation of a car. Positions need double precision: the maps are 50 km wide.
public struct Pose: Sendable {
    public var position: SIMD3<Double>
    public var right: SIMD3<Float>
    public var up: SIMD3<Float>
    public var forward: SIMD3<Float>

    public init(_ transform: Transform) {
        position = SIMD3<Double>(transform.origin)
        right = transform.direction(SIMD3(1, 0, 0))
        up = transform.direction(SIMD3(0, 1, 0))
        forward = transform.direction(SIMD3(0, 0, 1))
        straighten()
    }

    func direction(_ d: SIMD3<Float>) -> SIMD3<Float> { right * d.x + up * d.y + forward * d.z }
    public func point(_ p: SIMD3<Float>) -> SIMD3<Double> { position + SIMD3<Double>(direction(p)) }

    /// Turns about the car's own axes. Positive pitch lowers the nose, positive yaw turns right, positive roll leans left.
    mutating func turn(pitch: Float, yaw: Float, roll: Float) {
        let (sx, cx) = (sin(pitch), cos(pitch)), (sy, cy) = (sin(yaw), cos(yaw)), (sz, cz) = (sin(roll), cos(roll))
        let m = simd_float3x3(SIMD3(cy, 0, -sy), SIMD3(0, 1, 0), SIMD3(sy, 0, cy))
            * simd_float3x3(SIMD3(1, 0, 0), SIMD3(0, cx, sx), SIMD3(0, -sx, cx))
            * simd_float3x3(SIMD3(cz, sz, 0), SIMD3(-sz, cz, 0), SIMD3(0, 0, 1))
        let old = self
        right = old.direction(m.columns.0)
        up = old.direction(m.columns.1)
        forward = old.direction(m.columns.2)
        straighten()
    }

    /// Stands the car on a plane without changing where it points.
    mutating func align(to normal: SIMD3<Float>) {
        guard normal.y > 0.0001 else { return }
        up = normal
        forward.y = -(normal.x * forward.x + normal.z * forward.z) / normal.y
        straighten()
    }

    /// Keeps the three axes at right angles. `up` stays as it is.
    private mutating func straighten() {
        up = simd_normalize(up)
        right = simd_normalize(simd_cross(up, forward))
        forward = simd_cross(right, up)
    }
}

/// A moving car. The rules are those of the original (0x438fd0 and what it calls), with its constants; they are listed
/// in Claude/Docs/DRIVING.md and COLLISION.md. It is an arcade model: the velocity follows the heading until the wheels lose their grip.
public struct Car: Sendable {
    public let spec: CarSpec
    public private(set) var pose: Pose
    public private(set) var velocity = SIMD3<Float>.zero
    /// By the engine, the brakes and the wheels in the last step. None in the air.
    public private(set) var acceleration = SIMD3<Float>.zero
    public private(set) var engine: Engine
    public private(set) var selector = GearSelector.drive
    public private(set) var controls = Controls()
    /// The wheels slide: driven too hard, locked, or still going sideways.
    public private(set) var skidding = false
    public private(set) var airborne = false
    public private(set) var condition: Condition
    public internal(set) var armament: Armament
    public private(set) var extras: Extras
    /// Seconds that oil still covers the tyres. They have no grip then.
    private(set) var oiled: Float = 0
    private let isPlayer: Bool
    private var wheels: [Suspension?]

    /// Radians per second: nose up, left, right side down.
    private var rates = SIMD3<Float>.zero
    private var ground: Ground.Contact
    private var surface: Surface
    private var clearance = 0.0
    /// The body touches steep ground.
    public private(set) var colliding = false
    /// What the car is about to hit. It answers at the start of its next step.
    var impact: Impact?
    /// The way out of something that the car has turned into.
    var overlap = SIMD3<Float>.zero
    /// What the ground has done to the car in the last step.
    private(set) var blow: Blow?
    /// It has hit the ground hard in this step (vtcoll.wav in 0x438fd0).
    private(set) var thumped = false
    /// It fell too far, or came to rest on its roof, and will blow up.
    private(set) var isDoomed = false
    /// Turns no tighter than its wheels hold and is turned back onto its wheels from its roof: flag 0x10000 of the
    /// original, which Taurus's car has always and the player's with Arcade Phys. (0x438f1c).
    public internal(set) var isArcade = false
    /// Where it last stood on the ground.
    private var footing = 0.0
    private var chance = Chance()

    private struct Surface { var grip: Float, rolling: Float, bumpiness: Float, wear: Int }

    private static let gravity: Float = 9.8
    private static let yawResponse: Float = 2.65618
    /// The original takes off once the ground lies this far below the path of a falling body one frame ahead.
    private static let takeOff = 0.5
    /// A car that falls deeper than this is lost.
    private static let deepestFall = 35.0
    /// A flat tyre has this much of its radius left.
    private static let flatRadius: Float = 0.688

    /// - Parameter isPlayer: the player's car is tougher than others.
    public init(_ spec: CarSpec, weapons: [FittedWeapon] = [], specials: [Special] = [], at start: Transform, on ground: Ground, selector: GearSelector = .drive,
                isPlayer: Bool = false) {
        self.spec = spec
        self.isPlayer = isPlayer
        extras = Extras(specials)
        condition = Condition(spec, isPlayer: isPlayer, extras: extras)
        armament = Armament(weapons, toughness: Float(Condition.toughness(isPlayer: isPlayer)) * (extras.has(.heated) ? 1.1 : 1))
        self.selector = selector
        pose = Pose(start)
        engine = Engine(power: spec.power)
        wheels = spec.wheels.map { $0.map { Suspension(wheelHeight: $0.place.y) } }
        self.ground = ground.contact(pose.position)
        surface = Surface(grip: 0, rolling: 0, bumpiness: 0, wear: 0)
        pose.position.y = self.ground.height
        footing = pose.position.y
        lookAtGround(ground)
        feelDamage()
    }

    public var speed: Float { simd_length(velocity) }
    /// Positive when the car moves the way it points.
    public var forwardSpeed: Float { simd_dot(velocity, pose.forward) }
    public func travel(wheel: Int) -> Float { wheels[wheel]?.travel ?? 0 }
    /// The car as others can hit it.
    var box: MovingBox { MovingBox(pose: pose, low: spec.low, high: spec.high, velocity: velocity, rates: rates) }
    /// Nothing moves but perhaps the springs.
    var isAtRest: Bool { velocity == .zero && !airborne && !skidding && impact == nil && overlap == .zero && simd_length(rates) < 0.01 }

    // MARK: Lever

    public mutating func shiftUp() { selector = GearSelector(rawValue: selector.rawValue + 1) ?? selector }
    public mutating func shiftDown() { selector = GearSelector(rawValue: selector.rawValue - 1) ?? selector }
    public mutating func reverse() { selector = selector == .reverse ? .drive : .reverse }
    mutating func select(_ lever: GearSelector) { selector = lever }

    /// Puts the car elsewhere, on its wheels.
    /// - Parameters:
    ///   - heading: radians, 0 looks along +z, positive turns right.
    ///   - speed: metres per second, forwards.
    mutating func place(at p: SIMD2<Double>, heading: Float, speed: Float, on world: Ground) {
        pose = Pose(Transform(aboutY: heading))
        pose.position = SIMD3(p.x, world.terrain.contact(x: p.x, z: p.y).height, p.y)
        lookAtGround(world)
        pose.align(to: ground.normal)
        velocity = pose.forward * speed
        (rates, acceleration) = (.zero, .zero)
        (airborne, skidding, colliding, clearance) = (false, false, false, 0)
        (impact, overlap) = (nil, .zero)
        footing = pose.position.y
    }

    // MARK: One step

    public mutating func step(_ dt: Float, _ controls: Controls, on world: Ground) {
        if condition.end == nil {
            self.controls = controls
            self.controls.throttle = min(max(controls.throttle, -0.9999), 0.9999)
            self.controls.steering = min(max(pulled(controls.steering), -0.9999), 0.9999)
        } else {
            // Nobody is at the wheel. The car rolls to a stop.
            self.controls = Controls(throttle: -0.9999, steering: 0)
        }
        blow = nil
        thumped = false
        acceleration = .zero
        oiled = max(oiled - dt, 0)
        if extras.step(dt) { feelDamage() }
        if let impact {
            answer(impact, dt)
            self.impact = nil
        } else {
            hitSteepGround(world, dt)
        }
        if overlap != .zero { makeRoom(dt) }
        rightItself()
        let wasSkidding = skidding
        if airborne || leavesTheGround(world) {
            fly(dt)
            if staysUp(world) {
                for i in wheels.indices {
                    guard let place = spec.wheels[i]?.place else { continue }
                    wheels[i]?.update(push: 0, ground: Float(world.contact(pose.point(place)).height), hanging: true, dt: dt)
                }
                updateEngine(dt)
                return
            }
            airborne = false
            if abs(simd_dot(pose.right, velocity)) > 1 { skidding = true }
            lookAtGround(world)
            let landing = damage(by: ground.normal)
            if landing > blow?.amount ?? 0 { blow = Blow(.collision, landing, at: SIMD3(0, -0.2, 0)) }
            settle(acceleration: .zero, sliding: wasSkidding, on: world, dt: dt)
        } else {
            acceleration = drive(dt)
            lookAtGround(world)
            settle(acceleration: acceleration, sliding: wasSkidding, on: world, dt: dt)
            condition.drive(over: surface.wear, speed: speed, dt, &armament, &chance)
            feelDamage()
        }
        footing = pose.position.y
        updateEngine(dt)
    }

    // MARK: Damage

    /// Damage by something that does not move (0x4a7c80), from the speed against it.
    private func damage(by normal: SIMD3<Float>) -> Int {
        let speed = simd_dot(velocity, normal)
        return Car.damage(mass: spec.mass, speed: speed)
    }

    static func damage(mass: Float, speed: Float) -> Int { Int(mass * speed * speed * 0.000100096) }

    mutating func take(_ blow: Blow, _ chance: inout Chance) {
        condition.take(blow, &armament, &chance)
        feelDamage()
    }

    /// What the car brings along from the last mission of the trip: its parts as they are, the weapons by their mount.
    public mutating func carry(_ car: TripCar) {
        condition.carry(car, spec)
        for i in armament.weapons.indices {
            guard let mount = armament.weapons[i].fitted.mountNumber, let points = car.weapons[mount]?.condition else { continue }
            armament.weapons[i].health = armament.weapons[i].health.with(points, of: armament.weapons[i].definition.health)
        }
        feelDamage()
    }

    private mutating func feelDamage() { engine.power = spec.power * condition.enginePower * extras.power }

    /// Switches a special on, or off if it can be.
    public mutating func useSpecial(_ i: Int) {
        extras.use(i)
        feelDamage()
    }

    /// Drives over oil (0x4a92e0).
    mutating func slip() { oiled = 2 }

    /// Caltrops under the car hurt the tyre nearest to them (0x466eb0).
    /// - Returns: whether it bursts now.
    mutating func puncture(at place: SIMD3<Double>) -> Bool {
        let p = pose.inside(place), tyres = spec.wheels.indices.filter { spec.wheels[$0] != nil && condition.tyres[$0] != nil }
        guard let wheel = tyres.min(by: { simd_distance(spec.wheels[$0]!.place, p) < simd_distance(spec.wheels[$1]!.place, p) }) else { return false }
        return condition.puncture(wheel, covered: extras.has(.tyreCover))
    }

    /// Ends the car and throws it into the air (0x466180).
    mutating func explode(_ chance: inout Chance) {
        condition.blowUp()
        let pitch: Float = chance.even() < 0.5 ? -0.3927 : 0.3927, roll: Float = chance.even() < 0.5 ? -0.19635 : 0.19635
        rates = SIMD3(pitch, 0, roll) * 2 * (chance.even() + 1)
        velocity.y = min(velocity.y + 6 * (chance.even() + 1), 20)
        clearance = -.infinity
        airborne = true
        skidding = false
        isDoomed = false
    }

    /// Grip of the four wheels at the corners together.
    private var grip: Float { Car.cornerWheels.reduce(0) { $0 + condition.grip($1, new: spec.wheels[$1]!.grip) } }
    private var rearGrip: Float { [4, 5].reduce(0) { $0 + condition.grip($1, new: spec.wheels[$1]!.grip) } }
    private var rollingResistance: Float { Car.cornerWheels.reduce(0) { $0 + condition.rollingResistance($1, new: spec.wheels[$1]!.rollingResistance) } }
    private func radius(_ wheel: Int) -> Float { spec.wheels[wheel]!.place.y * (condition.isFlat(wheel) ? Car.flatRadius : 1) }
    /// How much lower the car stands on a flat tyre.
    func drop(wheel: Int) -> Float { condition.isFlat(wheel) ? spec.wheels[wheel]!.place.y * (1 - Car.flatRadius) : 0 }

    /// A flat front tyre pulls the player's car to its side.
    private mutating func pulled(_ steering: Float) -> Float {
        guard isPlayer else { return steering }
        switch (condition.isFlat(1), condition.isFlat(0)) {
        case (true, true): return steering + (chance.even() < 0.5 ? 0.3 : -0.3)
        case (true, false): return steering + 0.3
        case (false, true): return steering - 0.3
        case (false, false): return steering
        }
    }

    private mutating func updateEngine(_ dt: Float) {
        engine.update(throttle: controls.throttle, speed: speed, selector: selector, loose: skidding || airborne, dt: dt)
    }

    /// The point of the car that stands for it on the ground: the roof if it lies on it.
    private var reference: SIMD3<Double> { pose.up.y > 0 ? pose.position : pose.point(SIMD3(0, spec.high.y, 0)) }

    private mutating func lookAtGround(_ world: Ground) {
        let p = reference
        let kind = world.surface(x: p.x, z: p.z)
        surface = Surface(grip: oiled > 0 ? 0 : kind.grip, rolling: kind.rollingResistance, bumpiness: kind.bumpiness, wear: kind.wear)
        ground = world.contact(p)
    }

    /// The strongest pull to the side that the car takes without sliding.
    var holding: Float { pressure * condition.stiffness(spec.stiffness) * surface.grip * grip / 4 }
    /// The same along the car: with all wheels, and with those that the engine turns.
    var fullHolding: Float { grip * surface.grip * pressure / 4 * extras.brakes }
    var rearHolding: Float { rearGrip * surface.grip * pressure / 4 }
    /// What slows the car down by itself, in m/s².
    var resistance: Float { speed >= 1 ? 0.1 * spec.drag * speed * speed + rollingResistance * surface.rolling * pressure / 4 : 0 }

    /// Gravity that presses the car onto the ground.
    private var pressure: Float { let y = ground.normal.y; return y * y * y * Car.gravity }

    /// A car that has come to rest on its roof (0x436ff0) is turned back onto its wheels in arcade mode. Otherwise it is
    /// wrecked (0x4652b0) and blows up.
    private mutating func rightItself() {
        guard condition.end == nil, !airborne, abs(rates.x) < 0.6283185, abs(rates.z) < 0.6283185, simd_dot(pose.up, ground.normal) < -0.8 else { return }
        guard isArcade else {
            isDoomed = true
            return
        }
        pose.up = -pose.up
        pose.right = -pose.right
    }

    /// Unlim. Armor and Unlim. Chas. Rein. for the player's car.
    mutating func protect(armour: Bool, chassis: Bool) {
        condition.isArmoured = armour
        condition.isReinforced = chassis
    }

    // MARK: Hitting things with the body

    /// Bounces off something (0x43918a for cars, 0x439468 for everything else).
    private mutating func answer(_ impact: Impact, _ dt: Float) {
        guard let other = impact.other else { return bounce(off: impact.normal, at: impact.point, always: true, dt) }
        let shared = (velocity * spec.mass + other.velocity * other.mass) / (spec.mass + other.mass), own = velocity - shared
        var away = own * 0.5 - impact.normal * simd_dot(impact.normal, own)
        if simd_length_squared(away) < 16 { away = impact.normal * 4 }
        velocity = shared + away
        spin(by: simd_cross(pose.components(of: impact.direction), impact.point) / max(simd_length_squared(impact.point), 0.0001), dt)
    }

    /// Leaves something that the car has turned into at 3 m/s. The original only notices points that enter, so there a car
    /// can stay in a wall.
    private mutating func makeRoom(_ dt: Float) {
        let depth = simd_length(overlap), way = overlap / depth
        pose.position += SIMD3<Double>(way * min(depth, 3 * dt))
        velocity -= way * min(simd_dot(way, velocity), 0)
        overlap = .zero
    }

    /// Mirrors the velocity off something that does not move. The more directly the car hits it, the more speed it loses.
    /// - Parameter always: at little speed the car is pushed away even if it flies or lies on its roof.
    private mutating func bounce(off normal: SIMD3<Float>, at point: SIMD3<Float>, always: Bool, _ dt: Float) {
        let speed = speed, along = simd_dot(normal, velocity)
        let kept = speed > 0.0001 ? min(max(1 - along / speed * along / speed * 0.75, 0.25), 1) : 1
        velocity = (velocity - normal * (2 * along)) * kept
        if simd_length_squared(velocity) <= 16, always || !airborne && pose.up.y > 0 { velocity = normal * 4 }
        if velocity.y > 1 { velocity.y *= 0.2 }
        spin(by: simd_cross(pose.components(of: normal), point) * (speed * 0.1), dt)
    }

    /// Adds to the turning rates after an impact and moves the car away. Its wheels have lost their grip (0x4396a8).
    private mutating func spin(by change: SIMD3<Float>, _ dt: Float) {
        rates += change * (Car.yawResponse / spec.wheelbase)
        for (axis, limit) in [(0, Float.pi / 2), (1, Float.pi), (2, Float.pi / 4)] where abs(rates[axis]) > limit { rates *= limit / abs(rates[axis]) }
        pose.position += SIMD3<Double>(velocity * dt)
        pose.turn(pitch: -rates.x * dt, yaw: -rates.y * dt, roll: -rates.z * dt)
        skidding = true
    }

    /// The car bounces off ground that is too steep for its wheels (0x440740 finds the contact, 0x439468 answers it).
    private mutating func hitSteepGround(_ world: Ground, _ dt: Float) {
        let middle = (spec.low.y + spec.high.y) / 2
        var hit: (depth: Double, corner: SIMD3<Float>, place: SIMD3<Double>)?
        for side in Car.sides {
            let corner = SIMD3(side.x > 0 ? spec.high.x : spec.low.x, middle, side.y > 0 ? spec.high.z : spec.low.z)
            let motion = velocity + pose.direction(simd_cross(corner, rates))
            let place = pose.point(corner) + SIMD3<Double>(motion * dt)
            let depth = world.terrain.contact(x: place.x, z: place.z).height - place.y
            if depth > hit?.depth ?? 0 { hit = (depth, corner, place) }
        }
        guard let hit else { colliding = false; return }
        let normal = world.terrain.contact(x: hit.place.x, z: hit.place.z).normal
        guard !colliding else {
            // The original does nothing more until the contact ends. With shorter steps the car would sink in meanwhile.
            velocity -= normal * min(simd_dot(normal, velocity), 0)
            return
        }
        colliding = true
        let damage = damage(by: normal)
        bounce(off: normal, at: hit.corner, always: false, dt)
        if speed > 4 {
            blow = Blow(.collision, damage, at: hit.corner)
            thumped = true
        }
    }

    // MARK: In the air

    private mutating func leavesTheGround(_ world: Ground) -> Bool {
        let t = originalFrame
        let ahead = reference + SIMD3<Double>(velocity * t - SIMD3(0, Car.gravity * t * t / 2, 0))
        guard ahead.y - world.contact(ahead).height > Car.takeOff else { return false }
        let p = reference
        clearance = p.y - world.contact(p).height
        airborne = true
        skidding = false
        return true
    }

    private mutating func fly(_ dt: Float) {
        if footing - pose.position.y > Car.deepestFall { isDoomed = true }
        pose.position += SIMD3<Double>(velocity * dt - SIMD3(0, Car.gravity * dt * dt / 2, 0))
        velocity.y -= Car.gravity * dt
        if rates.x > -0.1570796 { rates.x = approach(rates.x, -0.1570796, dt) }
        pose.turn(pitch: -rates.x * dt, yaw: -rates.y * dt, roll: -rates.z * dt)
    }

    /// The car flies while it gets higher above the ground, and then until something touches.
    private mutating func staysUp(_ world: Ground) -> Bool {
        let p = reference, above = p.y - world.contact(p).height
        defer { clearance = above }
        if above > clearance { return true }
        let touching = resting(wheels: true) + resting(wheels: false)
        return !touching.contains { $0.y <= world.contact($0).height }
    }

    // MARK: On the ground

    /// Moves the car and returns its acceleration.
    private mutating func drive(_ dt: Float) -> SIMD3<Float> {
        let start = pose.position, before = velocity, speed = speed
        let forward = pose.forward, right = pose.right, normal = ground.normal
        let direction: Float = selector == .reverse ? -1 : 1
        let onItsSide = simd_dot(normal, pose.up) < 0.1
        let signedSpeed = simd_dot(velocity, forward) < 0 ? -speed : speed

        var demand = controls.throttle
        if onItsSide || controls.handbrake || selector == .park { demand = -1 }
        if demand > 0, selector == .neutral { demand = 0 }

        var slips = false  // the wheels lose their grip in this step
        var slides = skidding
        var kick: Float = 1
        if signedSpeed * direction < -1, demand > 0.0001 {
            slips = true
        } else if controls.handbrake, speed > 2 {
            slips = true
            // Pulling the handbrake throws the tail around.
            if !skidding { kick = signedSpeed * 0.1 }
        }
        let push = pedals(demand, direction: direction, sliding: slides || slips, locked: onItsSide, slips: &slips)
        slides = slides || slips

        var yaw: Float = 0, hold: Float = 1
        if !slides, !onItsSide {
            (yaw, hold) = steer(signedSpeed, slips: &slips)
            slides = slips
        }

        // Air, rolling resistance, then everything that changes the velocity before the engine does.
        var drag = SIMD3<Float>.zero
        if speed >= 1 {
            drag = velocity / speed * (-0.1 * spec.drag * speed * speed - rollingResistance * surface.rolling * pressure / 4)
        }
        let grip = grip * surface.grip * pressure / 4
        let downhill = SIMD3<Float>(0, -Car.gravity, 0) + normal * (normal.y * Car.gravity)
        if simd_length_squared(downhill) > grip * grip {
            slips = true
            slides = true
        }
        var pull = forward * simd_dot(forward, downhill)
        if onItsSide || slides && speed >= 1 {
            pull = downhill
            if speed > 0 { drag -= right * (simd_dot(right, velocity) / speed * grip) }
        }

        var later: SIMD3<Float>
        if slides {
            skidding = true
            later = forward * push + pull
        } else {
            if hold >= 1 {
                // The car goes where it points. While its nose dips or rises the ground takes a little of its speed in
                // every frame of the original, so shorter steps must take less.
                let level = forward - normal * simd_dot(normal, forward), part = simd_length(level)
                velocity = level * (signedSpeed / part * (1 - (1 - part) * dt / originalFrame))
            }
            drag -= right * (min(hold, 1) * yaw * signedSpeed)
            if demand < 0 { drag += forward * push }
            later = pull
            if demand > 0 { later += forward * push }
        }
        move(drag, dt)
        if simd_dot(velocity, before) < 0 {
            // Friction stops a car, it does not push it back.
            pose.position = start
            velocity = .zero
        }
        pose.position += SIMD3<Double>(later * (dt * dt / 2))
        velocity += later * dt

        if slides {
            var target = controls.steering * direction * .pi
            if speed < 1 { target *= speed }
            yaw = approach(rates.y, target, Car.yawResponse / spec.wheelbase * dt) * kick
        }
        rates.y = yaw

        let axle = pose.position + SIMD3<Double>(pose.forward * spec.rearAxle)
        pose.turn(pitch: 0, yaw: -yaw * dt, roll: 0)
        pose.position = axle - SIMD3<Double>(pose.forward * spec.rearAxle)
        velocity -= normal * simd_dot(normal, velocity)

        if demand < 0, self.speed < 1 {
            velocity = .zero
            skidding = false
        } else if slides, !slips, abs(simd_dot(pose.right, velocity)) < 3 {
            skidding = false
        }
        return drag + later
    }

    private mutating func move(_ acceleration: SIMD3<Float>, _ dt: Float) {
        pose.position += SIMD3<Double>((velocity + acceleration * (dt / 2)) * dt)
        velocity += acceleration * dt
    }

    /// Engine or brakes: acceleration along the car (0x43c310).
    private func pedals(_ demand: Float, direction: Float, sliding: Bool, locked: Bool, slips: inout Bool) -> Float {
        let load = surface.grip * pressure / 4
        if demand < -0.0001 {
            guard speed > 1 else { return 0 }
            let along = simd_dot(velocity, pose.forward)
            var limit = grip * load * extras.brakes
            if sliding { limit *= abs(along) / speed }
            if controls.handbrake { limit /= 2 }
            var force = -demand * spec.brakes * condition.brakeForce * 8 * extras.brakes
            if locked {
                force = 2 * limit
            } else if force > limit {
                force = limit
                slips = true
            }
            return along < 0 ? force : -force
        }
        guard demand > 0.0001 else { return 0 }
        let watts = sliding ? engine.power : engine.output
        let wanted = max(watts / spec.mass / max(speed, 1), 0.0001) * demand, limit = rearGrip * load
        if wanted > limit { slips = true }
        return min(wanted, limit) * direction
    }

    /// Turning rate, and how well the car holds its line: 1 fully, 0 not at all (0x43ce10). In arcade mode it turns no
    /// tighter than the limit of grip, so it never drifts; otherwise as tight as the wheels' grip x 7.84 allows, beyond
    /// the limit.
    private func steer(_ speed: Float, slips: inout Bool) -> (yaw: Float, hold: Float) {
        let limit = pressure * condition.stiffness(spec.stiffness) * surface.grip * grip / 4
        let most = isArcade ? limit : grip * Car.turning
        let tightest = speed * speed / (2 * spec.wheelbase)
        let yaw = tightest <= most ? controls.steering * speed / (2 * spec.wheelbase) : controls.steering * most / speed
        let sideways = abs(yaw * speed)
        if sideways > 2 * limit {
            slips = true
            return (yaw, 1)
        }
        return (yaw, sideways <= limit ? 1 : 2 - sideways / limit)
    }

    // MARK: Standing on the ground

    /// The points a car can rest on: below the wheels, or the edge of its roof. In the order of `corners`.
    private func resting(wheels upright: Bool) -> [SIMD3<Double>] {
        if upright {
            return Car.cornerWheels.map { i in
                let place = spec.wheels[i]!.place
                var p = pose.point(place + SIMD3(0, travel(wheel: i), 0))
                p.y -= Double(radius(i))
                return p
            }
        }
        let l = spec.low, h = spec.high
        return [SIMD3(h.x, h.y, h.z), SIMD3(l.x, h.y, h.z), SIMD3(h.x, h.y, l.z), SIMD3(l.x, h.y, l.z)].map { pose.point($0) }
    }

    private static let cornerWheels = [0, 1, 4, 5]
    /// What each unit of wheel grip allows for turning outside arcade mode, in m/s² (0x4bd1e0).
    static let turning: Float = 7.84
    /// For each corner: 1 in front and -1 behind, 1 on the right and -1 on the left.
    private static let sides: [SIMD2<Float>] = [SIMD2(1, 1), SIMD2(-1, 1), SIMD2(1, -1), SIMD2(-1, -1)]

    /// Puts the car onto the ground and leans it the way its wheels stand (0x437230).
    private mutating func settle(acceleration: SIMD3<Float>, sliding: Bool, on world: Ground, dt: Float) {
        let along = simd_dot(acceleration, pose.forward)
        let dive = along * -0.008, lean = simd_dot(acceleration - pose.forward * along, pose.right) * -0.008
        let pushes = [dive + lean, dive - lean, 0, 0, lean - dive, -dive - lean]
        var heights = [Double](repeating: 0, count: 6)
        for i in wheels.indices {
            guard let place = spec.wheels[i]?.place else { continue }
            let p = pose.point(place + SIMD3(0, travel(wheel: i), 0))
            let height = world.contact(p).height
            wheels[i]?.update(push: pushes[i], ground: Float(height) + Suspension.bump(x: p.x, z: p.z) * surface.bumpiness, hanging: false, dt: dt)
            heights[i] = height
        }

        let upright = pose.up.y > 0.1
        let points = resting(wheels: upright)
        let under = upright ? Car.cornerWheels.map { heights[$0] } : points.map { world.contact($0).height }
        // The original puts the car onto the highest point at once. Between rocks that makes it jump by metres, so here it
        // rises and sinks no faster than it could drive up the steepest ground that still counts as ground.
        let most = Double(simd_length(velocity) * 2.5 * dt + 3 * dt)
        var wanted = zip(under, points).map { $0 - $1.y }.max()!
        if abs(pose.up.y) < 0.5 {
            // It lies on its side, so it rests on wheels and roof. The original only looks at one of the two and lets it sink.
            wanted = max(wanted, resting(wheels: !upright).map { world.contact($0).height - $0.y }.max()!)
        }
        let lift = min(max(wanted, -most), most)
        pose.position += SIMD3<Double>(ground.normal) * lift

        // Corners that hang pull the car down on their side.
        var target = SIMD2<Float>.zero, touching: [SIMD2<Float>] = []
        for i in 0..<4 {
            if points[i].y + lift - under[i] > 0.0001 {
                target += SIMD2(-Car.sides[i].y, Car.sides[i].x / 2) * .pi
            } else {
                touching.append(Car.sides[i])
            }
        }
        if !upright { target = -target }
        let pitch = approach(rates.x, target.x, 2 * dt), roll = approach(rates.z, target.y, 2 * dt)
        var tipped = pose
        if pitch * pitch >= 1e-8 || roll * roll >= 1e-8 {
            // It turns about what touches: one wheel, one axle or one side.
            var pivot = SIMD2<Float>.zero
            if touching.count == 1 || touching.count == 2 {
                let sum = touching.reduce(.zero, +)
                pivot = SIMD2(abs(sum.x) == Float(touching.count) ? sum.x.sign == .minus ? -1 : 1 : 0,
                              abs(sum.y) == Float(touching.count) ? sum.y.sign == .minus ? -1 : 1 : 0)
            }
            let arm = SIMD3(pivot.x * spec.track / 2, 0, pivot.y * spec.wheelbase / 2)
            let fixed = pose.point(arm)
            tipped.turn(pitch: -pitch * dt, yaw: 0, roll: -roll * dt)
            tipped.position = fixed - SIMD3<Double>(tipped.direction(arm))
        }

        // The plane the wheels stand on, with their springs taken into account.
        func foot(_ i: Int) -> SIMD3<Float> {
            let p = pose.point(spec.wheels[i]!.place) - pose.position
            return SIMD3(Float(p.x), Float(heights[i] - pose.position.y) - travel(wheel: i) - drop(wheel: i), Float(p.z))
        }
        let frontRight = foot(0), frontLeft = foot(1), rear = (foot(4) + foot(5)) / 2
        var plane = simd_cross(frontRight - rear, frontLeft - rear)
        plane = simd_length(plane) > 1e-6 ? simd_normalize(plane) : pose.up
        if plane.y < 0 { plane = -plane }
        if !sliding, simd_dot(pose.up, tipped.up) < simd_dot(pose.up, plane) {
            pose.align(to: plane)
            rates.x = 0
            rates.z = 0
        } else {
            pose = tipped
            rates.x = pitch
            rates.z = roll
        }
    }
}
