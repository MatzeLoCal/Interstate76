import I76Formats
import simd

/// A car together with the models that draw it.
public struct SceneCar: Sendable {
    /// Indices into the scene's models. Nil stands for nothing to draw.
    public struct Look: Sendable {
        public struct Wheel: Sendable {
            public var model: Int
            /// With a flat tyre: standing, rolling slowly and fast.
            public var flat: [Int]
            public var place: Transform
        }

        public var rest: Int?
        /// By `Condition.Side`, each in four states.
        public var sides: [[Int?]] = []
        public var wreck: Int?
        /// Six places as in `CarBody.wheelPlaces`.
        public var wheels: [Wheel?] = []
        /// What may fly off when it explodes.
        public var pieces: [(model: Int, place: Transform)] = []
        /// As in `CarModel`.
        public var smoke: Float = 0

        public init() {}
    }

    public let name: String
    public let spec: CarSpec
    public let look: Look
    /// In the order of the dashboard, then the driver's pistol.
    public let weapons: [FittedWeapon]
    public let specials: [Special]
    public let start: Transform
    /// 1 is the player's, 2 and 3 are those of opponents. 0 takes no side.
    public var side = 0
    /// What Skeeter finds on it when it is wrecked.
    public var fit = CarFit()

    public init(name: String, spec: CarSpec, look: Look = Look(), weapons: [FittedWeapon] = [], specials: [Special] = [], start: Transform) {
        self.name = name
        self.spec = spec
        self.look = look
        self.weapons = weapons
        self.specials = specials
        self.start = start
    }
}

/// A car in a mission with its last two moments.
struct Vehicle: Sendable {
    let look: SceneCar.Look
    let fit: CarFit
    var car: Car
    private(set) var last: Drive.Moment
    private(set) var now: Drive.Moment
    /// Steps since it came to rest. Cars at rest are left alone until something hits them.
    var rest = 0
    var sleeps: Bool { rest > 60 }
    /// Seconds since it was lost.
    var lost: Float?
    /// The wreck has disappeared.
    var isGone = false
    /// A wheel that flew off.
    var missingWheel: Int?
    /// The car that turrets and missiles go for: a place in the drive's list of cars.
    var target: Int?
    let side: Int
    var driver = Driver()
    /// How many may attack the car at once (+0xa948). More than one only when the script says so.
    var maxAttackers = 0
    var contacts = Contacts()

    init(_ scene: SceneCar, at start: Transform, on ground: Ground, selector: GearSelector, isPlayer: Bool) {
        look = scene.look
        fit = scene.fit
        side = scene.side
        car = Car(scene.spec, weapons: scene.weapons, specials: scene.specials, at: start, on: ground, selector: selector, isPlayer: isPlayer)
        now = Drive.Moment(pose: car.pose)
        last = now
    }

    mutating func step(_ controls: Controls, on ground: Ground) {
        car.step(Drive.step, controls, on: ground)
        last = now
        now.pose = car.pose
        // The front wheels turn up to 45 degrees; moved gently so that they do not jump.
        now.steering = approach(now.steering, car.controls.steering * -.pi / 4, 0.25)
        let locked = car.controls.handbrake || car.selector == .park || car.condition.end != nil
        for i in car.spec.wheels.indices {
            guard let place = car.spec.wheels[i]?.place else { continue }
            // On a flat tyre the car stands lower, so its wheel is higher up in the body.
            now.travel[i] = car.travel(wheel: i) + car.drop(wheel: i)
            let radius = max(abs(place.y), 0.1)
            var speed = car.forwardSpeed
            if i >= 4, locked { speed = 0 }
            // Spinning wheels turn as fast as the engine lets them.
            if i >= 4, !locked, car.skidding, car.controls.throttle > 0.1 {
                speed = (car.selector == .reverse ? -1 : 1) * max(abs(speed), 15 * car.controls.throttle)
            }
            now.rolled[i] += speed / radius * Drive.step
        }
    }

    mutating func sleep() { last = now }

    /// Puts the car elsewhere at once.
    mutating func put(at place: SIMD2<Double>, heading: Float, speed: Float, on ground: Ground) {
        car.place(at: place, heading: heading, speed: speed, on: ground)
        now.pose = car.pose
        last = now
        rest = 0
        driver.lookAgain()
    }

    func shown(_ t: Float) -> Drive.Moment {
        func mix(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 + ($1 - $0) * t } }
        return Drive.Moment(pose: last.pose.mixed(with: now.pose, t), travel: mix(last.travel, now.travel), rolled: mix(last.rolled, now.rolled),
                            steering: last.steering + (now.steering - last.steering) * t)
    }

    /// The body and its wheels.
    func instances(_ t: Float) -> [MovingInstance] {
        guard !isGone else { return [] }
        let moment = shown(t), axes = moment.pose.axes, condition = car.condition
        let body = condition.end == .exploded ? [look.wreck]
            : [look.rest] + zip(Condition.Side.allCases, look.sides).map { side, states in states[condition.look(of: side)] }
        var parts = body.compactMap(\.self).map { MovingInstance(model: $0, position: moment.pose.position, turn: axes) }
        for i in look.wheels.indices where i != missingWheel {
            guard let wheel = look.wheels[i] else { continue }
            var upright = wheel.place
            upright.columns.3 = SIMD4(0, 0, 0, 1)
            var hub = matrix_identity_float4x4
            hub.columns.3 = SIMD4(wheel.place.origin + SIMD3(0, moment.travel[i], 0), 1)
            let steering = Transform(aboutY: i < 2 ? moment.steering : 0)
            var model = wheel.model, rolled = Transform(aboutX: moment.rolled[i])
            if condition.isFlat(i), wheel.flat.count == 3 {
                // The speeds at which the original changes the pictures of its wheels: 10 and 25 miles per hour.
                let speed = condition.end == nil ? abs(car.forwardSpeed) : 0
                model = wheel.flat[speed > 11.176 ? 2 : speed > 4.4704 ? 1 : 0]
                rolled = matrix_identity_float4x4
            }
            parts.append(MovingInstance(model: model, position: moment.pose.position, turn: axes * hub * steering * rolled * upright))
        }
        for weapon in car.armament.weapons where condition.end != .exploded {
            if let foot = weapon.fitted.foot { parts.append(MovingInstance(model: foot, position: moment.pose.position, turn: axes * weapon.footPlace)) }
            if let gun = weapon.fitted.gun { parts.append(MovingInstance(model: gun, position: moment.pose.position, turn: axes * weapon.gunPlace)) }
        }
        return parts + flashes(t, seenFromInside: false)
    }

    /// For a tenth of a second after a shot. From the driver's seat the front is left out, because it would cover the road.
    func flashes(_ t: Float, seenFromInside: Bool) -> [MovingInstance] {
        var parts: [MovingInstance] = []
        for weapon in car.armament.weapons where weapon.sinceShot < 0.1 {
            let moment = shown(t), place = moment.pose.axes * weapon.muzzlePlace, flash = weapon.fitted.shots.flash
            for model in [seenFromInside ? nil : flash.front, flash.side] { if let model { parts.append(MovingInstance(model: model, position: moment.pose.position, turn: place)) } }
        }
        return parts
    }
}
