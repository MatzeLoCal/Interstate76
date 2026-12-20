import simd

/// Pictures that play by themselves, over and over: flames, running lights, rotor blades.
public struct Film: Sendable {
    public var pictures: [String]
    /// Pictures per second.
    public var speed: Float

    /// Which picture to show after `time` seconds.
    public func frame(at time: Double) -> Int { pictures.isEmpty ? 0 : Int(max(time, 0) * Double(speed)) % pictures.count }
}

/// A kind of explosion.
public struct Explosion: Sendable {
    /// Seconds.
    public var duration: Float
    /// What everything within `radius` metres takes, at any distance.
    public var damage: Int
    public var radius: Float
    /// Edges of its picture in metres. It stands upright on the place of the explosion.
    public var low: SIMD2<Float>
    public var high: SIMD2<Float>
    /// Indices into `Fireworks.pictures`, ten per second.
    public var frames: [Int]

    public static let framesPerSecond: Float = 10

    public init(duration: Float, damage: Int, radius: Float, low: SIMD2<Float> = .zero, high: SIMD2<Float> = .zero, frames: [Int] = []) {
        self.duration = duration
        self.damage = damage
        self.radius = radius
        self.low = low
        self.high = high
        self.frames = frames
    }
}

/// What a mission needs to blow things up.
public struct Fireworks: Sendable {
    /// Every picture that a `Sprite` can show.
    public var pictures: [String] = []
    public var explosions: [Explosion] = []
    /// When a car explodes, and the small one that sometimes comes with it. Indices into `explosions`.
    public var car: Int?
    public var small: Int?
    /// For white, grey and black smoke twelve pictures each, as indices into `pictures`.
    public var smoke: [[Int]] = []
    /// Models of splinters: two that fly off buildings and wrecks, and the one of a collision.
    public var splinters: [Int] = []
    public var chip: Int?
    /// Corners of the frame around a target, for a car that is whole, a little damaged, more, and nearly gone: top left,
    /// top right, bottom left, bottom right. Indices into `pictures`.
    public var marks: [[Int]] = []

    public init() {}
}

/// A picture in the world that always faces the viewer.
public struct Sprite: Sendable {
    /// Index into `Fireworks.pictures`.
    public var picture: Int
    public var position: SIMD3<Double>
    /// Edges in metres as seen by the viewer, measured from `position`.
    public var low: SIMD2<Float>
    public var high: SIMD2<Float>
    /// Only turns about the vertical.
    public var isUpright: Bool
    public var opacity: Float
    /// A sign for the player, not a thing: never in the shade and never in the way.
    public var isMark = false
}

/// An explosion that is going on.
struct Blaze: Sendable {
    let explosion: Int
    let position: SIMD3<Double>
    var age: Float = 0

    func sprite(_ fireworks: Fireworks, ahead: Float) -> Sprite? {
        let kind = fireworks.explosions[explosion], frame = Int((age + ahead) * Explosion.framesPerSecond)
        guard kind.frames.indices.contains(frame) else { return nil }
        return Sprite(picture: kind.frames[frame], position: position, low: kind.low, high: kind.high, isUpright: true, opacity: 1)
    }
}
