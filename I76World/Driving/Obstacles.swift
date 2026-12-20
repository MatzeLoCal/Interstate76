import I76Formats
import simd

/// The objects of a mission that stand still and that cars can hit. Cars break them or bounce off.
public struct Obstacles: Sendable {
    /// One object as the mission places it.
    public struct Object: Sendable {
        /// 2 and 3 are buildings and other scenery, 4 is a sign, 11 and 12 can be driven on.
        public var kind: Int
        /// Index into `MissionScene.instances`.
        public var instance: Int
        public var place: Transform
        public var intact: [Solid]
        /// What is left of the parts once they are broken.
        public var broken: [Solid]
        /// For parts without their own, see `Solid.health`. `Int.max` for none.
        public var health: Int
        /// What goes off when it is destroyed as a whole: indices into `Fireworks.explosions`, and where in the object.
        public var explosions: [(kind: Int, place: SIMD3<Float>)] = []
        /// The parts of its .SDF file, by their place there. Each breaks by itself. Empty for objects that break as a whole.
        public var pieces: [Piece] = []
        /// What is heard when it breaks. Nil for the original's standard explosion.
        public var sound: String?
        /// The parts that slide open, by their place in `intact`, and how far.
        public var gate: [(solid: Int, way: SIMD3<Float>)] = []

        /// A part of an .SDF object (0x46ac50 and 0x46b220).
        public struct Piece: Sendable {
            public var name: String
            /// The part it hangs on, by its place in the file. Nil for a part that stands on the world.
            public var parent: Int?
            /// Where splinters fly off when it breaks. Nil for parts of other kinds than 2, 3, 4, 11, 12 and 92, which the
            /// original leaves without.
            public var middle: SIMD3<Float>?
            /// What goes off when it breaks: an index into `Fireworks.explosions`, and where in the object.
            public var explosion: (kind: Int, place: SIMD3<Float>)?

            public init(name: String, parent: Int?, middle: SIMD3<Float>? = nil, explosion: (kind: Int, place: SIMD3<Float>)? = nil) {
                self.name = name
                self.parent = parent
                self.middle = middle
                self.explosion = explosion
            }
        }

        public init(kind: Int, instance: Int, place: Transform, intact: [Solid], broken: [Solid] = [], health: Int = .max) {
            self.kind = kind
            self.instance = instance
            self.place = place
            self.intact = intact
            self.broken = broken
            self.health = health
        }

        /// The shape of parts that do not name one (0x434710).
        static func standardShape(kind: Int) -> Part.Solidity {
            switch kind {
            case 2, 7, 8, 10: .box
            case 3, 11, 12: .mesh
            case 4: .smallBall
            default: .none
            }
        }

        /// Whether a part stands on the world, so that the object is destroyed when it breaks (0x458f00).
        public func isRoot(_ solid: Solid) -> Bool {
            guard let part = solid.part, pieces.indices.contains(part) else { return true }
            return pieces[part].parent == nil
        }

        /// Whether one part hangs on another, or is that part.
        public func hangs(_ part: Int, on other: Int) -> Bool {
            var next: Int? = part
            for _ in 0...pieces.count {
                guard let at = next else { return false }
                if at == other { return true }
                next = pieces[at].parent
            }
            return false
        }

        /// Cars drive on its faces, so only the steep ones stop them.
        var isDrivable: Bool { (11...13).contains(kind) }
        var isSign: Bool { kind == 4 }
    }

    /// A part in its final place.
    private struct PlacedPart: Sendable {
        let box: MovingBox
        let shape: Solid.Shape
        let middle: SIMD3<Double>
        let radius: Float
        /// Of the object's file, as in `Solid.part`.
        let part: Int?
        /// Its place in `Object.intact`. Nil for what is left of a broken part, which takes no more damage.
        let solid: Int?

        init(_ solid: Solid, in object: Transform, number: Int?) {
            box = MovingBox(pose: Pose(solid.place, in: object), low: solid.low, high: solid.high)
            shape = solid.shape
            middle = box.middle
            radius = box.radius
            part = solid.part
            self.solid = number
        }
    }

    private struct Entry: Sendable {
        var object: Object
        var intact: [PlacedPart]
        let broken: [PlacedPart]
        /// Destroyed as a whole.
        var isBroken = false
        /// The parts of its file that are broken.
        var brokenParts: Set<Int> = []
        /// What each intact part can still take before it breaks; nil for parts that take no harm or are broken.
        var left: [Int?]
        /// The same in the beginning.
        let new: [Int?]
        /// The middle of everything, and how far its parts reach seen from above.
        let middle: SIMD3<Double>
        let reach: Double
        /// A box around all parts of something small, such as a water tower, so that no driver goes in between its legs.
        let frame: MovingBox?
        /// What stands there now.
        private(set) var parts: [PlacedPart] = []

        init(_ object: Object) {
            self.object = object
            new = object.intact.map { $0.isHarmless ? nil : $0.health ?? (object.health == .max ? nil : object.health) }
            left = new
            intact = object.intact.enumerated().map { PlacedPart($1, in: object.place, number: $0) }
            broken = object.broken.map { PlacedPart($0, in: object.place, number: nil) }
            let middle = intact.reduce(SIMD3<Double>.zero) { $0 + $1.middle } / Double(max(intact.count, 1))
            self.middle = middle
            reach = intact.reduce(0) { max($0, simd_distance($1.middle, middle) + Double($1.radius)) }
            let corners = object.intact.flatMap { $0.corners }
            let low = corners.reduce(SIMD3(repeating: .infinity), simd_min), high = corners.reduce(SIMD3(repeating: -.infinity), simd_max)
            // Water towers count as drivable like bridges and ramps, but they are tall.
            let isSmall = max(high.x - low.x, high.z - low.z) < 14 && object.gate.isEmpty && (!object.isDrivable || high.y - low.y > 5)
            frame = isSmall ? MovingBox(pose: Pose(object.place), low: low, high: high) : nil
            refresh()
        }

        /// Puts what stands there now together after a part broke or moved.
        mutating func refresh() {
            if object.pieces.isEmpty {
                parts = isBroken ? broken : intact
            } else {
                parts = intact.filter { !brokenParts.contains($0.part ?? -1) } + broken.filter { brokenParts.contains($0.part ?? -1) }
            }
        }
    }

    /// What happened to an object that was hit. The numbers are indices into `MissionScene.instances`.
    public enum Event: Sendable, Equatable {
        /// Destroyed as a whole.
        case broke(Int)
        case flewOff(Int)
        /// Parts that broke, by their place in the object's file.
        case cracked(Int, parts: [Int])
    }

    private var entries: [Entry] = []
    private var byInstance: [Int: Int] = [:]
    private var grid: [SIMD2<Int>: [Int]] = [:]
    private static let gridSize = 32.0
    /// How far from its middle a car can reach in one step.
    private static let reach = 12.0

    public init(_ objects: [Object] = []) {
        for object in objects {
            let entry = Entry(object)
            var cells: Set<SIMD2<Int>> = []
            for part in entry.intact + entry.broken + entry.object.gate.map({ PlacedPart(entry.object.intact[$0.solid].moved(by: $0.way), in: entry.object.place, number: nil) }) {
                let around = Double(part.radius) + Obstacles.reach
                for z in Obstacles.cell(part.middle.z - around)...Obstacles.cell(part.middle.z + around) {
                    for x in Obstacles.cell(part.middle.x - around)...Obstacles.cell(part.middle.x + around) { cells.insert(SIMD2(x, z)) }
                }
            }
            for cell in cells { grid[cell, default: []].append(entries.count) }
            byInstance[object.instance] = entries.count
            entries.append(entry)
        }
    }

    private static func cell(_ v: Double) -> Int { Int((v / gridSize).rounded(.down)) }

    public var objects: [Object] { entries.map(\.object) }
    /// The object drawn by an instance of the scene.
    func object(_ instance: Int) -> Object? { byInstance[instance].map { entries[$0].object } }
    /// The instance of an entry that a shot has hit.
    func instance(_ entry: Int) -> Int { entries[entry].object.instance }
    func middle(of instance: Int) -> SIMD3<Double>? { byInstance[instance].map { entries[$0].middle } }

    /// 0 to 1: of the weakest part that breaks the object.
    public func health(of instance: Int) -> Float {
        guard let entry = byInstance[instance].map({ entries[$0] }) else { return 1 }
        guard !entry.isBroken else { return 0 }
        return entry.object.intact.indices.compactMap { k in
            guard entry.object.isRoot(entry.object.intact[k]), let left = entry.left[k], let new = entry.new[k] else { return nil }
            return Float(left) / Float(max(new, 1))
        }.min() ?? 1
    }

    /// The instance of the nearest building that still stands.
    func nearestBuilding(to place: SIMD3<Double>) -> Int? {
        entries.filter { $0.object.kind == 2 && !$0.isBroken }.min { simd_distance_squared($0.middle, place) < simd_distance_squared($1.middle, place) }?.object.instance
    }

    /// For the script: breaks every part that stands on the world and can be broken, or the object as a whole.
    public mutating func destroy(_ instance: Int, events: inout [Event]) {
        guard let i = byInstance[instance], !entries[i].isBroken else { return }
        let object = entries[i].object
        guard !object.isSign else {
            entries[i].isBroken = true
            events.append(.flewOff(instance))
            return
        }
        let roots = Set(object.intact.indices.filter { entries[i].left[$0] != nil && object.isRoot(object.intact[$0]) }.compactMap { object.intact[$0].part })
        guard !object.pieces.isEmpty, !roots.isEmpty else { return breakWhole(i, events: &events) }
        for root in roots.sorted() { breakPieces(from: root, of: i, events: &events) }
    }

    /// For tests: breaks the first part of that name in the mission, as if it was shot.
    /// - Returns: whether there is such a part.
    public mutating func breakPart(named name: String, events: inout [Event]) -> Bool {
        for i in entries.indices {
            guard let part = entries[i].object.pieces.firstIndex(where: { $0.name == name.uppercased() }) else { continue }
            breakPieces(from: part, of: i, events: &events)
            return true
        }
        return false
    }

    /// Moves the gate of a building. 0 is closed, 1 open.
    mutating func open(_ instance: Int, by part: Float) {
        guard let i = byInstance[instance] else { return }
        for (solid, way) in entries[i].object.gate {
            entries[i].intact[solid] = PlacedPart(entries[i].object.intact[solid].moved(by: way * part), in: entries[i].object.place, number: solid)
        }
        entries[i].refresh()
    }

    /// Lets a car hit what is in its way within `dt`. Signs fly off and do not stop it.
    /// - Returns: what the car bounces off, if anything, the way out of what it has turned into, and the kind of what
    ///   it hits and how fast.
    mutating func hit(by car: MovingBox, mass: Float, within dt: Float, events: inout [Event]) -> (impact: Impact?, overlap: SIMD3<Float>, kind: Int?, speed: Float) {
        let place = car.middle, radius = car.radius
        guard let near = grid[SIMD2(Obstacles.cell(place.x), Obstacles.cell(place.z))] else { return (nil, .zero, nil, 0) }
        var overlap = SIMD3<Float>.zero
        var first: (impact: Impact, entry: Int, part: Int?)?
        for i in near {
            let object = entries[i].object
            // Cars go through the remains of small things.
            if entries[i].isBroken, object.kind == 3 || object.isSign { continue }
            for part in entries[i].parts {
                let around = Double(radius + part.radius + (simd_length(car.velocity) + 10) * dt)
                guard simd_distance_squared(place, part.middle) < around * around else { continue }
                if case .box = part.shape, !object.isDrivable {
                    let way = car.overlap(with: part.box)
                    if simd_length_squared(way) > simd_length_squared(overlap) { overlap = way }
                }
                guard let impact = Obstacles.impact(of: car, on: part, of: object, within: dt) else { continue }
                if object.isSign {
                    entries[i].isBroken = true
                    events.append(.flewOff(object.instance))
                    break
                }
                if impact.time < first?.impact.time ?? .infinity { first = (impact, i, part.solid) }
            }
        }
        guard var first else { return (nil, overlap, nil, 0) }
        let speed = simd_dot(car.velocity, first.impact.normal)
        // Poles and plants never harm a car.
        if entries[first.entry].object.kind != 3 { first.impact.damage = Car.damage(mass: mass, speed: speed) }
        if let part = first.part { damage(first.entry, part: part, by: Obstacles.damage(mass: mass, speed: speed), kinds: .impact, events: &events) }
        return (first.impact, overlap, entries[first.entry].object.kind, abs(speed))
    }

    /// Damages every part that an explosion reaches, at any distance the same (0x435120).
    mutating func blast(at place: SIMD3<Double>, radius: Float, damage amount: Int, events: inout [Event]) {
        for i in entries.indices where !entries[i].isBroken || !entries[i].object.pieces.isEmpty {
            for (k, part) in entries[i].intact.enumerated() where entries[i].left[k] != nil || entries[i].object.isSign {
                let reach = Double(radius + part.radius), way = part.middle - place
                guard way.x * way.x + way.z * way.z < reach * reach else { continue }
                strike(i, part: k, by: amount, kinds: .explosive, events: &events)
            }
        }
    }

    /// Damages one part of an object by something else than a car.
    /// - Parameter part: its place in `Object.intact`; nil for what is left of a broken part.
    public mutating func strike(_ i: Int, part: Int?, by amount: Int, kinds: DamageKinds, events: inout [Event]) {
        guard entries[i].object.isSign else {
            if let part { damage(i, part: part, by: amount, kinds: kinds, events: &events) }
            return
        }
        // Whatever explodes or pushes it, it flies off; bullets and fire leave it (0x46f9a0).
        guard !entries[i].isBroken, !kinds.isDisjoint(with: [.explosive, .impact]) else { return }
        entries[i].isBroken = true
        events.append(.flewOff(entries[i].object.instance))
    }

    /// The first object that a point runs into on its way.
    /// - Parameter onlyFirm: for drivers. Leaves out signs, which fly off, and what cars drive on, and takes frames such as
    ///   the legs of a water tower as one block.
    /// - Returns: its place in the list, its kind, the part that is hit (nil for the remains of a broken object and for
    ///   frames), and the part of the way until then.
    func hit(from place: SIMD3<Double>, way: SIMD3<Float>, onlyFirm: Bool = false) -> (entry: Int, kind: Int, part: Int?, time: Float)? {
        let middle = place + SIMD3<Double>(way / 2), half = simd_length(way) / 2
        var first: (entry: Int, kind: Int, part: Int?, time: Float)?
        for i in grid[SIMD2(Obstacles.cell(middle.x), Obstacles.cell(middle.z))] ?? [] {
            let object = entries[i].object
            if entries[i].isBroken, object.kind == 3 || object.isSign { continue }
            if onlyFirm, object.isSign { continue }
            if onlyFirm, !entries[i].isBroken, let frame = entries[i].frame {
                if let time = frame.entry(of: frame.pose.inside(place), moving: frame.pose.components(of: way))?.time, time <= 1, time < first?.time ?? .infinity {
                    first = (i, object.kind, nil, time)
                }
                continue
            }
            if onlyFirm, object.isDrivable { continue }
            for part in entries[i].parts {
                let around = Double(part.radius + half)
                guard simd_distance_squared(middle, part.middle) < around * around else { continue }
                let start = part.box.pose.inside(place), step = part.box.pose.components(of: way)
                let time: Float? = switch part.shape {
                case .box: part.box.entry(of: start, moving: step)?.time
                case .mesh(let faces, _): faces.compactMap { $0.entry(of: start, moving: step) }.min()
                case .ball(let size): Obstacles.entry(of: SIMD3<Float>(place - part.middle), moving: way, radius: part.radius * size)
                }
                if let time, time <= 1, time < first?.time ?? .infinity { first = (i, object.kind, part.solid, time) }
            }
        }
        return first
    }

    /// How far a driver can go straight on over the ground before something firm stands there.
    func free(from start: SIMD2<Double>, along direction: SIMD2<Float>, _ length: Float, on terrain: Terrain) -> Float {
        func point(_ t: Float) -> SIMD3<Double> {
            let p = start + SIMD2<Double>(direction * t)
            return SIMD3(p.x, Double(terrain.height(x: p.x, z: p.y) ?? 0) + 0.8, p.y)
        }
        var done: Float = 0
        while done < length {
            let piece = min(length - done, 12), a = point(done), b = point(done + piece)
            if let hit = hit(from: a, way: SIMD3<Float>(b - a), onlyFirm: true) { return done + piece * hit.time }
            done += piece
        }
        return length
    }

    /// When a moving point enters a ball around zero.
    private static func entry(of p: SIMD3<Float>, moving v: SIMD3<Float>, radius: Float) -> Float? {
        let a = simd_length_squared(v), b = simd_dot(p, v), c = simd_length_squared(p) - radius * radius
        guard a > 0, c > 0, b < 0, b * b >= a * c else { return nil }
        return (-b - (b * b - a * c).squareRoot()) / a
    }

    /// By a car or to another car (0x4a7c80).
    static func damage(mass: Float, speed: Float) -> Int { Int(mass * speed * speed * 6.67304e-5) }

    /// A part breaks (0x46ac50). Objects without parts break as a whole.
    /// - Parameter k: its place in `Object.intact`.
    private mutating func breakPart(_ k: Int, of i: Int, events: inout [Event]) {
        let object = entries[i].object
        guard let part = object.intact[k].part, object.pieces.indices.contains(part) else { return breakWhole(i, events: &events) }
        breakPieces(from: part, of: i, events: &events)
    }

    /// A part breaks and with it all that hang on it (0x46b220); they show their broken versions and take no more damage.
    /// The object is destroyed when the part stands on the world, once (0x458f00). Other parts on the world stay as they
    /// are and can still be broken.
    private mutating func breakPieces(from part: Int, of i: Int, events: inout [Event]) {
        let object = entries[i].object
        let parts = object.pieces.indices.filter { !entries[i].brokenParts.contains($0) && object.hangs($0, on: part) }
        guard !parts.isEmpty else { return }
        entries[i].brokenParts.formUnion(parts)
        for (k, solid) in object.intact.enumerated() where solid.part.map(parts.contains) ?? false { entries[i].left[k] = nil }
        entries[i].refresh()
        events.append(.cracked(object.instance, parts: parts))
        if object.pieces[part].parent == nil, !entries[i].isBroken {
            entries[i].isBroken = true
            events.append(.broke(object.instance))
        }
    }

    private mutating func breakWhole(_ i: Int, events: inout [Event]) {
        guard !entries[i].isBroken else { return }
        entries[i].isBroken = true
        entries[i].left = entries[i].left.map { _ in nil }
        entries[i].refresh()
        events.append(.broke(entries[i].object.instance))
    }

    /// Damages one part (0x46ac50). A shot's damage is shared among its kinds (0x4a76a0), and they are taken one after the
    /// other. Buildings take a quarter of an impact, once more for each kind.
    /// - Parameter k: its place in `Object.intact`.
    private mutating func damage(_ i: Int, part k: Int, by amount: Int, kinds: DamageKinds, events: inout [Event]) {
        guard entries[i].left.indices.contains(k), var left = entries[i].left[k] else { return }
        let kind = entries[i].object.intact[k].kind ?? entries[i].object.kind
        // The shares are made before the part is looked at (0x4a76a0), so a part that takes no fire still gets a half.
        let order: [DamageKinds] = [.bullets, .explosive, .fire, .impact], count = order.count { kinds.contains($0) }
        let share = count > 1 ? amount / count : amount
        var kinds = kinds
        if kind == 12 { kinds.remove(.fire) }
        var impact = share
        for each in order where kinds.contains(each) {
            if kind == 2, kinds.contains(.impact) { impact >>= 2 }
            let amount = each == .impact ? impact : share
            guard left >= amount else { return breakPart(k, of: i, events: &events) }
            left -= amount
        }
        entries[i].left[k] = left
    }

    private static func impact(of car: MovingBox, on part: PlacedPart, of object: Object, within dt: Float) -> Impact? {
        let found: Impact? = switch part.shape {
        case .box: car.impact(with: part.box, within: dt)
        case .mesh(let faces, let edges):
            corners(of: car, on: faces, of: part, onlySteep: object.isDrivable, within: dt) ?? (object.isDrivable ? nil : pole(edges, of: part, in: car, within: dt))
        case .ball(let size): ball(part, size: size, in: car, within: dt)
        }
        guard let found, !object.isDrivable || found.normal.y <= 0.3 else { return nil }
        return found
    }

    /// The corners of the car at half height against faces (0x43fadb).
    private static func corners(of car: MovingBox, on faces: [Solid.Face], of part: PlacedPart, onlySteep: Bool, within dt: Float) -> Impact? {
        let y = (car.low.y + car.high.y) / 2, pose = part.box.pose
        var first: Impact?
        for corner in [SIMD3(car.high.x, y, car.high.z), SIMD3(car.low.x, y, car.high.z), SIMD3(car.high.x, y, car.low.z), SIMD3(car.low.x, y, car.low.z)] {
            let motion = car.velocity(at: corner), start = pose.inside(car.pose.point(corner)), step = pose.components(of: motion)
            for face in faces {
                guard let time = face.entry(of: start, moving: step), time <= Impact.window(dt, motion), time < first?.time ?? .infinity else { continue }
                let normal = pose.direction(face.normal)
                if onlySteep, normal.y > 0.3 { continue }
                first = Impact(point: corner, normal: normal, direction: -motion, time: time)
            }
        }
        return first
    }

    /// The edges of a mesh against the box of the car. The original has no such test: there a car that meets a pole
    /// between its corners drives through it.
    private static func pole(_ edges: [Solid.Edge], of part: PlacedPart, in car: MovingBox, within dt: Float) -> Impact? {
        let y = (car.low.y + car.high.y) / 2, pose = part.box.pose
        var first: Impact?
        for edge in edges {
            let a = car.pose.inside(pose.point(edge.a)), b = car.pose.inside(pose.point(edge.b))
            guard (a.y > y) != (b.y > y) else { continue }
            let point = a + (b - a) * ((y - a.y) / (b.y - a.y)), motion = -car.velocity(at: point)
            let step = car.pose.components(of: motion)
            guard let hit = car.entry(of: point, moving: step), hit.time <= Impact.window(dt, motion), hit.time < first?.time ?? .infinity else { continue }
            first = Impact(point: point + step * hit.time, normal: -car.pose.direction(hit.normal), direction: motion, time: hit.time)
        }
        return first
    }

    /// A ball against the box of the car, which is widened by the radius of the ball (0x440d90).
    private static func ball(_ part: PlacedPart, size: Float, in car: MovingBox, within dt: Float) -> Impact? {
        var wide = car
        wide.low -= part.radius * size
        wide.high += part.radius * size
        let motion = -car.velocity
        guard let hit = wide.entry(of: car.pose.inside(part.middle), moving: car.pose.components(of: motion)), hit.time <= Impact.window(dt, motion) else { return nil }
        return Impact(point: hit.normal, normal: -car.pose.direction(hit.normal), direction: motion, time: hit.time)
    }
}
