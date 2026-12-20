import I76Formats
import simd

/// The inside of a car as models.
public struct CockpitModel: Sendable {
    /// Body, bonnet, seat and dashboard. The instruments in it have pictures that change: see `Instruments`.
    public var inside = Model()
    /// It can be folded away.
    public var mirror = Model()
    public var needle = Model()
    public var eye: Transform
    public var speedNeedle: Transform?
    public var engineNeedle: Transform?
}

/// The driver's seat of the player's car.
public struct Cockpit: Sendable {
    /// Indices into the scene's models.
    public let inside: Int
    public let mirror: Int?
    public let needle: Int?
    let eye: Transform
    let speedNeedle: Transform?
    let engineNeedle: Transform?
    public let instruments: Instruments

    /// Vertical field of view in radians: 90 degrees from left to right on a 4:3 screen. Wider windows show more at the sides.
    public static let fieldOfView: Float = 2 * atan(0.75)
    /// The mirror shows 45 degrees from left to right.
    public static let mirrorWidth: Float = 45 * .pi / 180
}

/// The player sitting in their car: where they look and what they have in front of them.
public struct DriversSeat: Sendable {
    public let cockpit: Cockpit
    public private(set) var view: DriversView
    public private(set) var instruments: Instruments
    public var showsMirror = true

    /// Nil if the player's car has no inside.
    public init?(_ scene: MissionScene) {
        guard let cockpit = scene.cockpit, let car = scene.player else { return nil }
        self.cockpit = cockpit
        view = DriversView(track: car.spec.track, wheelbase: car.spec.wheelbase)
        instruments = cockpit.instruments
    }

    public mutating func advance(_ seconds: Float, glance: DriversView.Glance, in drive: Drive) {
        let pose = drive.car.pose, acceleration = drive.car.acceleration
        view.advance(seconds, glance: glance, acceleration: SIMD3(simd_dot(acceleration, pose.right), simd_dot(acceleration, pose.up), simd_dot(acceleration, pose.forward)))
        instruments.update(drive, seconds: seconds)
        func sinceShot(_ aim: FittedWeapon.Aim) -> Float { drive.car.armament.weapons.first { $0.fitted.aim == aim }?.sinceShot ?? .infinity }
        instruments.aim(left: view.aimsLeft, right: view.aimsRight, sinceShot: (sinceShot(.leftHand), sinceShot(.rightHand)), seconds: seconds)
    }

    /// The window that the driver aims out of.
    public var hand: FittedWeapon.Aim? { view.aimsLeft ? .leftHand : view.aimsRight ? .rightHand : nil }

    /// The driver's eye in the world and where it looks.
    public func eye(in drive: Drive) -> (position: SIMD3<Double>, turn: Transform) {
        let pose = drive.shown.pose
        return (pose.point(cockpit.eye.origin), pose.axes * cockpit.eye.turn * view.turn)
    }

    /// What the mirror shows: straight back from the eye, whatever the driver looks at.
    public func mirror(in drive: Drive) -> (position: SIMD3<Double>, turn: Transform) {
        let pose = drive.shown.pose
        return (pose.point(cockpit.eye.origin), pose.axes * cockpit.eye.turn * Transform(aboutY: .pi))
    }

    /// The inside of the car with its needles.
    public func instances(in drive: Drive) -> [MovingInstance] {
        let pose = drive.shown.pose, axes = pose.axes
        var instances = [MovingInstance(model: cockpit.inside, position: pose.position, turn: axes)]
        if showsMirror, let mirror = cockpit.mirror { instances.append(MovingInstance(model: mirror, position: pose.position, turn: axes)) }
        if let needle = cockpit.needle {
            for (place, degrees) in [(cockpit.speedNeedle, instruments.speedNeedle), (cockpit.engineNeedle, instruments.engineNeedle)] {
                guard let place else { continue }
                instances.append(MovingInstance(model: needle, position: pose.position, turn: axes * place * Transform(aboutY: degrees * .pi / 180)))
            }
        }
        return instances
    }
}

extension simd_float4x4 {
    /// The directions without the place.
    var turn: Transform { Transform(columns.0, columns.1, columns.2, SIMD4(0, 0, 0, 1)) }

    /// Positive leans left.
    init(aboutZ angle: Float) {
        let s = sin(angle), c = cos(angle)
        self.init(SIMD4(c, s, 0, 0), SIMD4(-s, c, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
    }
}
