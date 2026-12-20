import I76Formats
import simd

/// What the shots of a weapon look like: indices into the scene's models and into `Fireworks`.
struct ShotLook: Sendable {
    var model: Int?
    /// Explosions to show at a hit, by `Projectile.Target`.
    var effects: [Int?] = [nil, nil, nil, nil]
    /// The flash at the muzzle: models of what is seen from the front and from the side.
    var flash: (front: Int?, side: Int?)
    /// Pictures of a trail of smoke: where it is new, in between, and at its end.
    var smoke: [Int] = []
    /// The picture of a shell's bright trace.
    var trace: Int?
    /// Flames where they leave the weapon, in the middle and at the end, four pictures each.
    var flames: [[Int]] = []
    /// A picture that always faces the viewer and plays by itself, instead of a model: the Ball O'Flame (0x4a0156).
    var sprite: (low: SIMD2<Float>, high: SIMD2<Float>, frames: [Int])?
}

/// Something that flies: a bullet, a shell, a grenade or a missile (0x49fb40 and 0x4a6e90 to 0x4ad300).
struct Shot: Sendable {
    let look: ShotLook
    let projectile: Projectile
    let damage: Int
    let life: Float
    /// Who fired it: a place in the drive's list of cars.
    let shooter: Int
    var target: Int?
    private(set) var position: SIMD3<Double>
    private(set) var forward: SIMD3<Float>
    private(set) var age: Float = 0
    /// Metres since it was fired.
    private(set) var flown: Float = 0
    private var speed: Float
    private var fall: Float = 0
    var trail: Trail?

    static let gravity: Float = 9.8

    /// - Parameters:
    ///   - place: of the muzzle. Like in the original a shot does not get the speed of the car on top.
    ///   - age: seconds since it was due.
    init(_ weapon: WeaponDefinition, _ look: ShotLook, from place: Pose, by shooter: Int, at target: Int?, age: Float, _ chance: inout Chance) {
        self.look = look
        projectile = weapon.projectile
        damage = weapon.damage
        life = weapon.life > 0 ? weapon.life : 5
        self.shooter = shooter
        self.target = target
        speed = weapon.speed
        position = place.position
        forward = place.forward
        // Only some of the shots go astray, and only to one side. That is how the original does it.
        let spread = weapon.spread * .pi / 180, a = chance.even() * 2 * spread - spread, b = chance.even() * 2 * spread - spread
        var pitch: Float = 0, yaw: Float = 0, ahead: Float = 0
        switch projectile.kind {
        case .rocket, .radarSeeker, .forgetMeNot:
            (pitch, yaw) = (max(a, 0), max(b, 0))
            ahead = chance.even() * 0.75 - 0.375
        case .heatSeeker: break
        default:
            if a > 0, b > 0 { (pitch, yaw) = (a, b - spread) }
            ahead = chance.even() * 0.6
        }
        forward = simd_normalize(place.forward + place.up * pitch + place.right * yaw)
        position += SIMD3<Double>(forward * (ahead + speed * age))
        if !look.smoke.isEmpty { trail = Trail(look.smoke, at: position) }
    }

    var velocity: SIMD3<Float> { forward * speed - SIMD3(0, fall, 0) }

    /// It cannot hit the car that it comes from at once.
    var sparesShooter: Bool {
        switch projectile.kind {
        case .rocket, .heatSeeker, .radarSeeker, .forgetMeNot: flown < 70
        default: age < 1
        }
    }

    /// How it would fly on.
    mutating func steer(_ dt: Float) -> SIMD3<Float> {
        age += dt
        let lag = projectile.kind == .rocket ? dt / 2 : dt
        speed += (projectile.topSpeed - speed) * lag
        fall += projectile.gravity * Shot.gravity * dt
        return velocity * dt
    }

    mutating func move(by way: SIMD3<Float>) {
        position += SIMD3<Double>(way)
        flown += simd_length(way)
        trail?.grow(to: position)
        // What falls points along its path.
        if projectile.gravity > 0, simd_length(velocity) > 0.1 {
            let path = velocity
            speed = simd_length(path)
            forward = path / speed
            fall = 0
        }
    }

    mutating func point(to way: SIMD3<Float>) { forward = simd_normalize(way) }

    /// Turns a missile that follows the radar, by at most so much as it did in a picture of the original (0x4aa9f0).
    mutating func turn(to goal: SIMD3<Float>, _ dt: Float) {
        let goal = simd_normalize(goal), cosine = min(max(simd_dot(forward, goal), -1), 1)
        guard cosine < 0.998 else { return }
        let angle = acos(cosine), most: Float = (flown < 15 ? 3 : flown < 150 ? 15 : 20) * .pi / 180
        let step = min(0.75 * sin(angle), most) * dt / originalFrame
        var side = goal - forward * cosine
        if simd_length(side) < 0.001 { side = simd_cross(forward, SIMD3(0, 1, 0)) }
        forward = simd_normalize(forward * cos(step) + simd_normalize(side) * sin(max(step, 0)))
    }

    /// Keeps it above the ground.
    mutating func rise(to height: Double) { position.y = max(position.y, height) }

    /// The trace that it draws through the air, `ahead` seconds after the last step.
    func streaks(ahead: Float) -> [Streak] {
        let place = position + SIMD3<Double>(velocity * ahead), length = min(flown + speed * ahead, speed * originalFrame)
        switch projectile.kind {
        case .bullet, .pistolBullet:
            return [Streak(picture: nil, from: place - SIMD3<Double>(forward * length * 0.35), to: place, startWidth: 0.02, endWidth: 0.04)]
        case .shell:
            return [Streak(picture: look.trace, from: place - SIMD3<Double>(forward * length), to: place, startWidth: 0.07, endWidth: 0.07)]
        default:
            return trail?.streaks(to: place) ?? []
        }
    }

    /// The Ball O'Flame: six pictures a second, over and over (0x4a0156 passes 1/6 s and 6 to 0x44b1b0).
    func sprite(ahead: Float) -> Sprite? {
        guard let sprite = look.sprite, !sprite.frames.isEmpty else { return nil }
        let frame = Int((age + ahead) * 6) % sprite.frames.count
        return Sprite(picture: sprite.frames[frame], position: position + SIMD3<Double>(velocity * ahead), low: sprite.low, high: sprite.high, isUpright: true, opacity: 1)
    }
}

/// The smoke behind a rocket or grenade: a tube of up to 22 pieces of two metres (0x442f20 and what follows).
struct Trail: Sendable {
    private let pictures: [Int]
    /// The oldest place comes first.
    private var places: [SIMD3<Double>]
    /// Seconds since the shot ended.
    private var rest: Float = 0

    private static let step = 2.0
    private static let longest = 22
    private static let width: Float = 0.35

    init(_ pictures: [Int], at place: SIMD3<Double>) {
        self.pictures = pictures
        places = [place]
    }

    mutating func grow(to place: SIMD3<Double>) {
        while let last = places.last, simd_distance(last, place) >= Trail.step { places.append(last + simd_normalize(place - last) * Trail.step) }
        if places.count > Trail.longest { places.removeFirst(places.count - Trail.longest) }
    }

    /// It hangs in the air for two seconds, then its pieces go quickly.
    mutating func fade(_ dt: Float) -> Bool {
        rest += dt
        if rest > 2 { places.removeFirst(min(places.count, max(Int(4 * dt / originalFrame), 1))) }
        return places.count > 1
    }

    func streaks(to head: SIMD3<Double>? = nil) -> [Streak] {
        let places = places + (head.map { [$0] } ?? [])
        guard places.count > 1, pictures.count == 3 else { return [] }
        return (1..<places.count).map { i in
            let picture = i == places.count - 1 ? pictures[0] : i == 1 ? pictures[2] : pictures[1]
            return Streak(picture: picture, from: places[i - 1], to: places[i], startWidth: Trail.width, endWidth: Trail.width, glows: i == places.count - 1)
        }
    }
}

/// A picture or a bright line between two places, turned about its length so that the viewer sees its broad side.
public struct Streak: Sendable {
    /// Index into `Fireworks.pictures`. Nil for a plain bright line.
    public var picture: Int?
    public var from: SIMD3<Double>
    public var to: SIMD3<Double>
    /// Metres.
    public var startWidth: Float
    public var endWidth: Float
    /// Otherwise it is as bright as the day.
    public var glows = true
    public var opacity: Float = 1
}

/// Something that lies on the road and waits for a car: mines, blocks, oil, caltrops and fire (0x4a92e0, 0x4aa150, 0x4aa2d0,
/// 0x4aa450), and a Chemical Mortar's shell once it has come down (0x4ac800).
struct Trap: Sendable {
    let look: ShotLook
    let projectile: Projectile
    let damage: Int
    let life: Float
    let shooter: Int
    private(set) var position: SIMD3<Double>
    private(set) var axes: Transform
    private(set) var age: Float = 0
    private var velocity: SIMD3<Float>
    private(set) var isResting: Bool

    /// Oil, caltrops and fire lie flat on the ground and stay after a car has touched them.
    var isFlat: Bool { [.oil, .caltrops, .flames].contains(projectile.kind) }
    /// The car that dropped it has two seconds to get away. A Chemical Mortar spares its car for a second after the shot, as
    /// in the air (0x4aca7c).
    var sparesShooter: Bool { age < (projectile.kind == .chemical ? 1 : 2) }

    init(_ weapon: WeaponDefinition, _ look: ShotLook, from place: Pose, by shooter: Int, velocity carried: SIMD3<Float>, age: Float, on ground: Ground, _ chance: inout Chance) {
        self.look = look
        projectile = weapon.projectile
        damage = weapon.damage
        life = weapon.life > 0 ? weapon.life : 5
        self.shooter = shooter
        var place = place
        // Both are scattered along the way that the car has come since the last one.
        place.position -= SIMD3<Double>(carried * age)
        let spread = weapon.spread * .pi / 180
        place.turn(pitch: 0, yaw: chance.even() * 2 * spread - spread, roll: 0)
        position = place.position
        axes = place.axes
        velocity = place.forward * 5
        isResting = false
        if isFlat {
            position -= SIMD3<Double>(place.right * (chance.even() - 0.5))
            lie(on: ground)
        }
    }

    /// A Chemical Mortar's shell where it has come down. It goes on to the end of the life that it had in the air.
    init(landing shot: Shot, on ground: Ground) {
        look = shot.look
        projectile = shot.projectile
        damage = shot.damage
        life = shot.life
        shooter = shot.shooter
        position = shot.position
        var level = SIMD3(shot.forward.x, 0, shot.forward.z)
        level = simd_length(level) > 0.01 ? simd_normalize(level) : SIMD3(0, 0, 1)
        axes = Transform(SIMD4(simd_cross(SIMD3(0, 1, 0), level), 0), SIMD4(0, 1, 0, 0), SIMD4(level, 0), SIMD4(0, 0, 0, 1))
        age = shot.age
        velocity = .zero
        isResting = false
        lie(on: ground)
    }

    private mutating func lie(on ground: Ground) {
        let contact = ground.contact(position), forward = axes.direction(SIMD3(0, 0, 1))
        let right = simd_normalize(simd_cross(contact.normal, abs(simd_dot(contact.normal, forward)) < 0.99 ? forward : SIMD3(1, 0, 0)))
        axes = Transform(SIMD4(right, 0), SIMD4(contact.normal, 0), SIMD4(simd_cross(right, contact.normal), 0), SIMD4(0, 0, 0, 1))
        position.y = contact.height + (isFlat ? 0.04 : 0)
        velocity = .zero
        isResting = true
    }

    /// - Returns: false once it has disappeared.
    mutating func step(_ dt: Float, on ground: Ground) -> Bool {
        age += dt
        guard age < life else { return false }
        guard !isResting else { return true }
        velocity.y -= projectile.gravity * Shot.gravity * dt
        position += SIMD3<Double>(velocity * dt)
        let contact = ground.contact(position)
        if position.y <= contact.height {
            position.y = contact.height
            velocity = (velocity - contact.normal * (2 * simd_dot(velocity, contact.normal))) * 0.25
            if simd_length(velocity) < 0.5 { lie(on: ground) }
        }
        return true
    }
}
