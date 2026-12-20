import I76Formats
import simd

/// The fixed properties of a car, put together from its files as the original does it.
public struct CarSpec: Sendable {
    public struct Wheel: Sendable {
        /// Centre of the wheel. The car's own origin lies on the ground.
        public var place: SIMD3<Float>
        public var grip: Float
        /// Multiplies the rolling resistance of the ground.
        public var rollingResistance: Float = 1
        /// How much damage it takes until it is flat.
        public var health: Int

        public init(place: SIMD3<Float>, grip: Float, health: Int = 100) {
            self.place = place
            self.grip = grip
            self.health = health
        }
    }

    /// Kilograms, with all fitted parts.
    public let mass: Float
    public let drag: Float
    /// Watts.
    public let power: Float
    /// Deceleration at full pedal in units of 8 m/s².
    public let brakes: Float
    public let stiffness: Float
    /// Front right, front left, middle right, middle left, rear right, rear left. The four at the corners always exist.
    public let wheels: [Wheel?]
    /// Edges of the body; the original lets an overturned car rest on them.
    public let low: SIMD3<Float>
    public let high: SIMD3<Float>
    public let toughness: Toughness

    public let track: Float
    public let wheelbase: Float
    /// What its engine sounds like. Nil for cars made up by tests.
    public var engineSound: PartsCatalogue.EngineSound?

    /// The car turns about this axle.
    public var rearAxle: Float { wheels[5]!.place.z }

    public init(mass: Float, drag: Float, power: Float, stiffness: Float, wheels: [Wheel?], low: SIMD3<Float>, high: SIMD3<Float>,
                toughness: Toughness = Toughness()) throws(FormatError) {
        guard wheels.count == 6, let frontRight = wheels[0], let frontLeft = wheels[1], wheels[4] != nil, let rearLeft = wheels[5] else {
            throw .corrupt("a car needs a wheel at each corner")
        }
        self.mass = mass
        self.drag = drag
        self.power = power
        // The brakes named in the catalogue count in multiplayer games only.
        brakes = 2300 / mass
        self.stiffness = stiffness
        self.wheels = wheels
        self.low = low
        self.high = high
        self.toughness = toughness
        track = simd_distance(frontLeft.place, frontRight.place)
        wheelbase = simd_distance(frontLeft.place, rearLeft.place)
        guard mass > 1, track > 0.1, wheelbase > 0.1 else { throw .corrupt("a car without size or weight") }
    }

    public init(_ name: String, files: GameFiles, body bounds: (low: SIMD3<Float>, high: SIMD3<Float>)) throws {
        let configuration = try CarConfiguration(try files.read(name + ".vcf"))
        let body = try CarBody(try files.read(configuration.body))
        let parts = try PartsCatalogue(components: try files.read("compnent.cdf"), engineTable: try files.read("engsnd.dat"))
        guard let engine = parts.engine(number: configuration.engine) else { throw FormatError.corrupt("engine \(configuration.engine) is not in the catalogue") }
        guard parts.suspensions.indices.contains(configuration.suspension), parts.brakes.indices.contains(configuration.brakes) else {
            throw FormatError.corrupt("\(name) has parts that are not in the catalogue")
        }
        let suspension = parts.suspensions[configuration.suspension], brakes = parts.brakes[configuration.brakes]
        var mass = body.mass + engine.weight + suspension.weight + brakes.weight
        var wheels: [Wheel?] = []
        for (i, place) in body.wheelPlaces.enumerated() {
            guard let place, let file = configuration.wheels[i / 2] else { wheels.append(nil); continue }
            let wheel = try WheelDefinition(try files.read(file))
            mass += wheel.weight
            wheels.append(Wheel(place: place.origin, grip: wheel.grip, health: wheel.health))
        }
        var toughness = Toughness()
        toughness.armour = configuration.armour
        toughness.chassis = configuration.chassis
        toughness.engine = engine.health
        toughness.suspension = suspension.health
        toughness.brakes = brakes.health
        try self.init(mass: mass, drag: body.drag, power: engine.power, stiffness: suspension.stiffness, wheels: wheels, low: bounds.low, high: bounds.high,
                      toughness: toughness)
        engineSound = parts.engineSound(number: configuration.engine)
    }
}
