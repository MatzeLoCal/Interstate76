import I76Formats
import simd

/// A sound that something in the drive makes once, for the app to play. The rules are in Claude/Docs/SOUND.md.
public struct Noise: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// It moves along with the car while it plays.
        case car(Int)
        case place(SIMD3<Double>)
        /// In the player's ears rather than somewhere, as the starter of the player's car.
        case inside
    }

    /// The file, such as vtcoll.wav.
    public let name: String
    public let source: Source
    /// Metres within which it is at full loudness: 10, and 100 for cars that crash into each other (0x421900).
    public let near: Float
    public let repeats: Repeat

    /// What happens when the same thing makes the same sound again while it still plays.
    public enum Repeat: Sendable, Equatable {
        /// A sound of its own each time.
        case never
        /// It plays to its end and then once more, instead of starting a second time. For crashes.
        case onceMore
        /// It loops as long as it is made again, and stops `keptFor` seconds after the last time (mode 2 of 0x421b40):
        /// the guns that have the mark for it, and the horn. The original stops it once a frame went by without.
        case whileMade
    }

    /// How long a sound that is made `whileMade` goes on after the last time. The original checks once a frame
    /// (0x421518) and stops it at the second frame without; at its 20 frames a second that is 0.1 s, which would start
    /// the sound of a gun firing ten times a second anew at every other shot.
    public static let keptFor = 0.15

    public init(name: String, source: Source, near: Float = 10, repeats: Repeat = .never) {
        (self.name, self.source, self.near, self.repeats) = (name, source, near, repeats)
    }

    /// Whether a sound that is made `whileMade` still plays at `now`.
    public static func isKept(madeAt last: Double, now: Double) -> Bool { now - last <= keptFor }
}

extension Drive {
    /// The original leaves out what is farther than 600 m from the listener (0x421b40); the app does that.
    static let earshot = 600.0

    mutating func make(_ name: String?, _ source: Noise.Source, near: Float = 10, repeats: Noise.Repeat = .never) {
        guard let name else { return }
        // Nobody takes them in tests and logs.
        if noises.count > 256 { noises.removeFirst(noises.count - 256) }
        noises.append(Noise(name: name, source: source, near: near, repeats: repeats))
    }

    /// What was made since the last call.
    public mutating func takeNoises() -> [Noise] {
        defer { noises = [] }
        return noises
    }

    /// A car meets another car (0x434bb0): by the speed of the one against the other.
    mutating func crash(_ i: Int, speed: Float) {
        let squared = speed * speed
        make(squared > 2025 ? "vvch2.wav" : squared > 500 ? "vvcre2.wav" : "vvcbb3.wav", .car(i), near: 100, repeats: .onceMore)
    }

    /// A car hits a thing of the scenery (0x434bb0): signs and poles have their own sounds, the others go by speed.
    mutating func crash(_ i: Int, into kind: Int, speed: Float) {
        let name = switch kind {
        case 4: "vnvco3.wav"
        case 3: "vnvcs5.wav"
        default: speed * speed > 500 ? "vnvcs3.wav" : "vnvcs1.wav"
        }
        make(name, .car(i), repeats: .onceMore)
    }
}

/// A running engine, which the app hears all the time (0x424d20 starts it, 0x424df0 stops it).
public struct EngineNoise: Sendable {
    public let car: Int
    public let place: SIMD3<Double>
    public let rpm: Float
    public let sound: PartsCatalogue.EngineSound

    /// Its pitch as a share of the recording's own (0x424ca0): 8268.75 Hz at 1050 revolutions per minute, twice that
    /// at 6000, for recordings of 11025 Hz. Engines that do not rev keep their own pitch.
    public func pitch(recordedAt rate: Double) -> Float {
        guard sound.revs else { return 1 }
        return (rpm - 1050) / 4950 * 8268.75 / Float(rate) + 8268.75 / Float(rate)
    }
}

extension Drive {
    /// The engines that run: every car that is there and has not exploded or lost its driver.
    public var engineNoises: [EngineNoise] {
        vehicles.indices.compactMap { i in
            let car = vehicles[i].car
            guard !vehicles[i].isGone, car.condition.end == nil, let sound = car.spec.engineSound, sound.loop != nil else { return nil }
            return EngineNoise(car: i, place: car.pose.position, rpm: car.engine.rpm, sound: sound)
        }
    }

    /// What the player hears when the engine starts (0x425070, 0x469de0): one of three sounds, by how much of the
    /// engine is left.
    public var starter: String? {
        guard let sound = car.spec.engineSound, sound.starts.count == 3 else { return nil }
        let engine = car.condition.engine, left = Float(engine.left) / Float(max(engine.new, 1))
        return sound.starts[left > 0.66 ? 0 : left > 0.33 ? 1 : 2].sound
    }

    /// Where a car is, for sounds that follow it.
    public func place(of car: Int) -> SIMD3<Double>? { vehicles.indices.contains(car) ? vehicles[car].car.pose.position : nil }
}

/// The loudness of a volume of the original, 0 to 100, as a share of the full: the table at 0x5fcc20 gives 4 dB less
/// for each halving of the volume, and nothing at 0.
public func loudness(ofVolume volume: Float) -> Float {
    guard volume >= 1 else { return 0 }
    let decibels = 4 * log2(min(volume, 100) / 100)
    return pow(10, decibels / 20)
}
