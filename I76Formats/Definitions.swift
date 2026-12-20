/// Orientation and position as the game stores them: three axis vectors (right, up, forward), then the origin.
public struct Placement: Sendable, Equatable {
    public var right: SIMD3<Float>
    public var up: SIMD3<Float>
    public var forward: SIMD3<Float>
    public var origin: SIMD3<Float>

    public init(right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>, origin: SIMD3<Float>) {
        self.right = right
        self.up = up
        self.forward = forward
        self.origin = origin
    }

    init(_ reader: inout ByteReader) throws(FormatError) {
        self.init(right: try reader.vector(), up: try reader.vector(), forward: try reader.vector(), origin: try reader.vector())
    }
}

/// One mesh of an object, placed relative to its parent part.
public struct Part: Sendable {
    public var geometry: String
    public var placement: Placement
    /// Name of the parent part, "WORLD" for none.
    public var parent: String
    /// What the part is. 13 marks surfaces made for driving, such as the deck of a bridge, 65 to 68 the front, middle,
    /// back and top of a car.
    public var kind: Int
    /// What cars hit, in .SDF files only.
    public var solidity: Solidity
    /// The damage that the part takes before its object breaks, in .SDF files only. Each part of a building has its own
    /// (0x46b200); the health in the head of the file is not used for that.
    public var health = 0
    /// What happens here when the object breaks, in .SDF files only.
    public var explosion: Explosion?
    /// It stands upright and always turns to the viewer, like the flames on a ruin. In .SDF files only.
    public var facesViewer = false
    /// How far it slides when the script of a mission opens it, along its own axes, and in how many seconds. For parts of
    /// kind 7 in .SDF files: gates and garage doors.
    public var slide: (way: SIMD3<Float>, time: Float)?

    public enum Explosion: Sendable {
        /// The one that the object's definition names.
        case named
        case large, small

        init?(flags: UInt32) {
            if flags & 0x100_0000 != 0 { self = .named } else if flags & 0x40_0000 != 0 { self = .large } else if flags & 0x80_0000 != 0 { self = .small } else { return nil }
        }
    }

    /// How the game tests whether something hits a part.
    public enum Solidity: Sendable {
        /// Depends on the kind of object.
        case standard
        /// Nothing hits it: smoke, lights, far away details.
        case none
        /// A box around the part.
        case box
        /// The faces themselves.
        case mesh
        /// A ball around the part, and one of three quarters of its size.
        case ball, smallBall

        /// - Parameter flags: bit 0 and the kind 55 turn collisions off, bits 12 to 15 choose the shape.
        init(flags: UInt32, kind: Int) {
            self = switch flags >> 12 & 0xF {
            case _ where flags & 1 != 0 || kind == 55: .none
            case 0: .standard
            case 2: .box
            case 3: .mesh
            case 4: .ball
            case 5: .smallBall
            default: .none
            }
        }
    }
}

/// The part lists of an object: one list per combination of damage and distance.
public struct PartSets: Sendable {
    public let sets: [[Part?]]

    /// - Parameter recordSize: 120 bytes in .SDF files, 100 in all others.
    init(_ source: ByteReader, recordSize: Int) throws(FormatError) {
        var reader = source
        let perSet = Int(try reader.u32())
        guard perSet > 0 else { sets = []; return }
        guard reader.remaining % (perSet * recordSize) == 0 else { throw .corrupt("part list is not whole") }
        var sets: [[Part?]] = []
        for _ in 0..<reader.remaining / (perSet * recordSize) {
            var parts: [Part?] = []
            for _ in 0..<perSet {
                let next = reader.offset + recordSize
                let name = try reader.text(8)
                let placement = try Placement(&reader), parent = try reader.text(8)
                reader.offset = next - recordSize + 92
                let kind = Int(try reader.u32()), flags = try reader.u32(), isScenery = recordSize == 120
                var part = Part(geometry: name, placement: placement, parent: parent, kind: kind,
                                solidity: isScenery ? Part.Solidity(flags: flags, kind: kind) : .standard, explosion: isScenery ? Part.Explosion(flags: flags) : nil,
                                facesViewer: isScenery && flags & 0x40 != 0)
                if isScenery {
                    part.health = Int(try reader.u32())
                    if kind == 7 { part.slide = (try reader.vector(), try reader.f32()) }
                }
                parts.append(name.uppercased() == "NULL" || name.isEmpty ? nil : part)
                reader.offset = next
            }
            sets.append(parts)
        }
        self.sets = sets
    }

    /// The undamaged object seen from close by.
    public var intact: [Part] { sets.first?.compactMap(\.self) ?? [] }
    /// The same after it was destroyed.
    public var broken: [Part] { sets.count > 1 ? sets[1].compactMap(\.self) : [] }
}

/// An .SDF file: scenery and buildings.
public struct SceneryDefinition: Sendable {
    public let name: String
    /// Not used by the game: each part has its own, see `Part.health`.
    public let health: Int
    /// The .XDF file of the explosion when it breaks. Nil where the file names none.
    public let explosion: String?
    /// The sound when it breaks, such as xbuild.wav.
    public let sound: String?
    public let parts: PartSets

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        guard var head = chunks.first("SDFC"), let geometry = chunks.first("SGEO") else { throw .corrupt("SDF without SDFC or SGEO") }
        let start = head.offset
        name = try head.text(16)
        head.offset = start + 40
        health = Int(try head.u32())
        let explosion = try head.text(13)
        self.explosion = explosion.isEmpty || explosion.lowercased() == "null" ? nil : explosion
        let sound = try head.text(13)
        self.sound = sound.isEmpty || sound.lowercased() == "null" ? nil : sound.lowercased()
        parts = try PartSets(geometry, recordSize: 120)
    }
}

/// A .VCF file: one car as it is equipped, pointing to its body, paint and wheels.
public struct CarConfiguration: Sendable {
    public let name: String
    public let body: String
    public let paint: String
    /// Numbers of the fitted parts; see `PartsCatalogue`.
    public let engine: Int
    public let suspension: Int
    public let brakes: Int
    /// Wheel files for the front, middle and rear axle, nil where the car has no such axle.
    public let wheels: [String?]
    /// Front, left, right, back. What bullets and explosions have to get through.
    public let armour: [Int]
    /// The same sides. What collisions have to get through.
    public let chassis: [Int]
    /// Weight of plating taken off the eight plates and not put back, in the same tenths of a pound: LBS. AVAILABLE on
    /// the shell's DEFENSE panel. 0 in all the game's own cars.
    public let spare: Int
    /// The .GDF files of the fitted weapons by the number of their `CarBody.Mount`.
    public let weapons: [Int: String]
    /// Numbers of the fitted specials, such as nitrous or radar: see `Special`.
    public let specials: [Int]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        guard var reader = chunks.first("VCFC") else { throw .corrupt("VCF without VCFC") }
        name = try reader.text(16)
        body = try reader.text(13)
        paint = try reader.text(13)
        engine = Int(try reader.u32())
        suspension = Int(try reader.u32())
        brakes = Int(try reader.u32())
        var wheels: [String?] = []
        for _ in 0..<3 {
            let wheel = try reader.text(13)
            wheels.append(wheel.lowercased() == "null" || wheel.isEmpty ? nil : wheel)
        }
        self.wheels = wheels
        var plates: [Int] = []
        for _ in 0..<8 { plates.append(Int(try reader.u32())) }
        armour = Array(plates[0..<4])
        chassis = Array(plates[4...])
        spare = reader.remaining >= 4 ? Int(try reader.u32()) : 0
        var weapons: [Int: String] = [:], specials: [Int] = []
        for chunk in chunks {
            var reader = chunk.reader
            if chunk.tag == "WEPN" {
                let mount = Int(try reader.u32()), weapon = try reader.text(13).lowercased()
                if weapon != "null", !weapon.isEmpty { weapons[mount] = weapon }
            }
            if chunk.tag == "SPEC" { specials.append(Int(try reader.u32())) }
        }
        self.weapons = weapons
        self.specials = specials
    }

    /// A .VCF file like `base` with other parts fitted, as Skeeter's shell writes `addon\vehscn.vcf` (0x10035250). The
    /// name, body and paint stay as in `base`; the weapons and specials are written anew.
    /// - Parameter wheels: the .WDF files for the front, middle and rear axle, nil for none.
    /// - Parameter plates: armour and chassis by side as in `armour`, and the spare weight; nil keeps those of `base`.
    public static func refitted(_ base: [UInt8], engine: Int, suspension: Int, brakes: Int, wheels: [String?], weapons: [Int: String],
                                specials: [Int], plates: (armour: [Int], chassis: [Int], spare: Int)? = nil) throws(FormatError) -> [UInt8] {
        guard base.count >= 8, Array(base[0..<4]) == Array("BWD2".utf8) else { throw .badMagic(expected: "BWD2", found: "") }
        func u32(_ value: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(truncatingIfNeeded: value).littleEndian, Array.init) }
        func text(_ value: String?, _ size: Int) -> [UInt8] {
            let bytes = Array((value ?? "null").utf8.prefix(size - 1))
            return bytes + [UInt8](repeating: 0, count: size - bytes.count)
        }
        func chunk(_ tag: String, _ contents: [UInt8]) -> [UInt8] { Array(tag.utf8) + u32(8 + contents.count) + contents }
        var out = Array(base[0..<8]), offset = 8, sawHead = false
        while offset + 8 <= base.count {
            var reader = ByteReader(base, from: offset + 4)
            let tag = String(gameText: base[offset..<offset + 4]), size = Int(try reader.u32())
            guard size >= 8, offset + size <= base.count else { throw .corrupt("chunk \(tag) at \(offset) has size \(size)") }
            if ["SPEC", "WEPN", "EXIT"].contains(tag) { break }
            var bytes = Array(base[offset..<offset + size])
            if tag == "VCFC" {
                // Name 16, body 13, paint 13, then the parts.
                guard size >= 8 + 93 else { throw .corrupt("VCFC of \(size) bytes") }
                bytes.replaceSubrange(8 + 42..<8 + 54, with: u32(engine) + u32(suspension) + u32(brakes))
                for axle in 0..<3 { bytes.replaceSubrange(8 + 54 + 13 * axle..<8 + 67 + 13 * axle, with: text(wheels.indices.contains(axle) ? wheels[axle] : nil, 13)) }
                if let plates {
                    // Armour then chassis at 93, the spare weight at 125 where the chunk has room for it.
                    guard plates.armour.count == 4, plates.chassis.count == 4, size >= 8 + 125 else { throw .corrupt("plates for \(plates.armour.count) sides") }
                    bytes.replaceSubrange(8 + 93..<8 + 125, with: (plates.armour + plates.chassis).flatMap(u32))
                    if size >= 8 + 129 { bytes.replaceSubrange(8 + 125..<8 + 129, with: u32(plates.spare)) }
                }
                sawHead = true
            }
            out += bytes
            offset += size
        }
        guard sawHead else { throw .corrupt("VCF without VCFC") }
        for special in specials { out += chunk("SPEC", u32(special)) }
        out += chunk("EXIT", [])
        for (mount, weapon) in weapons.sorted(by: { $0.key < $1.key }) { out += chunk("WEPN", u32(mount) + text(weapon, 13)) }
        out += chunk("EXIT", [])
        return out
    }
}

/// A .VDF file: the body of a car.
public struct CarBody: Sendable {
    public let name: String
    /// Kilograms, without engine, brakes, suspension and wheels.
    public let mass: Float
    /// Air resistance.
    public let drag: Float
    /// Seven times four lists. The first four show the car from close by, from whole to a wreck.
    public let parts: PartSets
    /// Pieces that may fly off when the car explodes.
    public let pieces: [Part]
    /// Six places: front right, front left, middle right, middle left, rear right, rear left.
    public let wheelPlaces: [Placement?]
    /// What the driver sees around them: the inside of the car with its bonnet and the dashboard. Empty for what nobody drives.
    public let interior: [Part]
    /// Where a weapon can be fitted.
    public let mounts: [Mount]
    private let marks: [Int: Placement]

    /// Places that the game needs to know.
    public enum Mark: Int, Sendable {
        case speedNeedle = 35, engineNeedle = 36
        case driversEye = 40
    }

    /// A place for a weapon.
    public struct Mount: Sendable {
        public enum Direction: Int, Sendable { case front = 1, back }
        /// Where it sits: on the body, at its side, where it drops things, or inside. No file has a turret: whatever
        /// stands on top becomes one with a weapon made for it.
        public enum Kind: Int, Sendable { case top = 1, side, turret, dropper, inside }

        public var number: Int
        public var direction: Direction
        public var kind: Kind
        public var placement: Placement
    }

    public func place(of mark: Mark) -> Placement? { marks[mark.rawValue] }

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        guard var head = chunks.first("VDFC"), let geometry = chunks.first("VGEO") else { throw .corrupt("VDF without VDFC or VGEO") }
        let start = head.offset
        name = try head.text(20)
        head.offset = start + 48
        mass = try head.f32()
        head.offset = start + 56
        drag = try head.f32()
        parts = try PartSets(geometry, recordSize: 100)
        guard parts.sets.count >= 4 else { throw .corrupt("VDF with \(parts.sets.count) part lists") }
        var pieces: [Part] = []
        for chunk in chunks where chunk.tag == "VCHK" {
            // The part it comes off, then a part list. Its places are those in the car.
            var reader = chunk.reader
            try reader.skip(8)
            pieces += try PartSets(reader, recordSize: 100).intact
        }
        self.pieces = pieces
        var places: [Placement?] = []
        if var reader = chunks.first("WLOC") {
            for _ in 0..<6 {
                let used = try reader.u32() != 0
                let place = try Placement(&reader)
                try reader.skip(4)
                places.append(used ? place : nil)
            }
        }
        wheelPlaces = places
        interior = parts.sets.count > 16 ? parts.sets[16].compactMap(\.self) : []
        var marks: [Int: Placement] = [:], mounts: [Mount] = []
        for chunk in chunks {
            var reader = chunk.reader
            if chunk.tag == "VLOC" { marks[Int(try reader.u32())] = try Placement(&reader) }
            if chunk.tag == "HLOC" {
                try reader.skip(16)
                let number = Int(try reader.u32()), direction = Int(try reader.u32()), kind = Int(try reader.u32())
                mounts.append(Mount(number: number, direction: Mount.Direction(rawValue: direction) ?? .front, kind: Mount.Kind(rawValue: kind) ?? .top,
                                    placement: try Placement(&reader)))
            }
        }
        self.marks = marks
        self.mounts = mounts
    }
}

/// A .WDF file: a kind of wheel.
public struct WheelDefinition: Sendable {
    public let name: String
    /// How much damage it takes until it is flat.
    public let health: Int
    public let grip: Float
    /// Kilograms, of one wheel.
    public let weight: Float
    public let parts: PartSets

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        guard var head = chunks.first("WDFC"), let geometry = chunks.first("WGEO") else { throw .corrupt("WDF without WDFC or WGEO") }
        let start = head.offset
        name = try head.text(20)
        head.offset = start + 40
        health = Int(try head.u32())
        weight = try head.f32()
        grip = try head.f32()
        parts = try PartSets(geometry, recordSize: 100)
        guard parts.sets.count == 16 else { throw .corrupt("WDF with \(parts.sets.count) part lists") }
    }

    public var right: [Part] { parts.sets[0].compactMap(\.self) }
    public var left: [Part] { parts.sets[8].compactMap(\.self) }
    public var flatRight: [Part] { parts.sets[1].compactMap(\.self) }
    public var flatLeft: [Part] { parts.sets[9].compactMap(\.self) }
}

/// A .VTF file: which pictures a paint job puts on the surfaces of a car.
public struct CarPaint: Sendable {
    public let body: String
    public let name: String
    private let pictures: [String]

    private static let levels = ["1", "3", "5"]
    private static let sections = ["FT", "MD", "BK", "TP"]
    private static let sides = ["FT", "BK", "RT", "LF", "TP", "UN"]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        guard var reader = try Chunk.file(bytes).first("VTFC") else { throw .corrupt("VTF without VTFC") }
        body = try reader.text(13)
        name = try reader.text(16)
        var pictures: [String] = []
        for _ in 0..<91 { pictures.append(try reader.text(13)) }
        self.pictures = pictures
    }

    /// The picture behind a placeholder name in a car's mesh, such as "V1 FT TP.MAP" (level of detail, section, side).
    /// Nil when the name is no placeholder or this paint job leaves the surface empty.
    public func picture(for placeholder: String) -> String? {
        let stem = placeholder.uppercased().prefix { $0 != "." }
        let words = stem.split(separator: " ").map(String.init)
        guard words.count == 3, words[0].count == 2, words[0].first == "V" else { return nil }
        let index: Int
        if words[0] == "VC" {
            guard words[1].first == "C", let number = Int(words[1].dropFirst()), (1...12).contains(number) else { return nil }
            index = 77 + number
        } else if words[1] == "BO", words[2] == "DY" {
            index = 90
        } else {
            guard let level = CarPaint.levels.firstIndex(of: String(words[0].dropFirst())) else { return nil }
            if words[1] == "BB" {
                index = level * 26 + 24
            } else if words[1] == "FB" {
                index = level * 26 + 25
            } else {
                guard let section = CarPaint.sections.firstIndex(of: words[1]), let side = CarPaint.sides.firstIndex(of: words[2]) else { return nil }
                index = level * 26 + section * 6 + side
            }
        }
        let name = pictures[index]
        return name.uppercased() == "NULL" || name.isEmpty ? nil : name
    }
}
