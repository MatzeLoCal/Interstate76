import I76Formats
import simd

/// Everything there is to draw at the start of a mission.
public struct MissionScene: Sendable {
    public let name: String
    public let mission: Mission
    public let terrain: Terrain
    public let palette: Palette
    public let daylight: Daylight
    public let lightRamp: LightRamp
    /// What cars drive on.
    public let ground: Ground
    public let groundMeshes: [Mesh]
    public let roads: Model
    public let models: [Model]
    /// Everything that stands still, so without the cars.
    public let instances: [Instance]
    /// Nil if the mission has no car that can be driven.
    public let player: SceneCar?
    /// The inside of the player's car. Nil if it has none.
    public let cockpit: Cockpit?
    /// All other cars. They stand where the mission places them.
    public let others: [SceneCar]
    /// What cars can hit.
    public let obstacles: Obstacles
    /// The signs, which fly off when they are hit, by their index into `instances`.
    public let loose: [Int: Drive.Loose]
    public let fireworks: Fireworks
    public let flyers: [SceneFlyer]
    public let gates: [SceneGate]
    /// What happens in the mission. Nil for multiplayer maps.
    public let script: SceneScript?
    /// Pictures that play by themselves, by the name that the models use for them.
    public let films: [String: Film]
    /// Pictures of the horizon, going around the viewer.
    public let horizon: [String]
    public let playerStart: Transform
    /// What the mission asks for and the installation does not have, or what could not be read.
    public let problems: [String]

    /// - Parameter car: the name of a .VCF file, for another car than the one the mission gives the player.
    public init(_ name: String, files: GameFiles, car: String? = nil) throws {
        self.name = name
        mission = try Mission(try files.read(name + ".msn"))
        // Mission M08 asks for "t013_16.act"; the file is called t13_16.act.
        let colors = mission.world.palette.lowercased(), palette = try Palette(try files.read(colors == "t013_16.act" ? "t13_16.act" : colors))
        self.palette = palette
        terrain = try Terrain(zones: mission.zones, blocks: try TerrainBlocks(try files.read(mission.terrain)))
        daylight = Daylight(hour: mission.world.hour)
        lightRamp = try LightRamp(table: try files.read(mission.world.lightTable), palette: palette)
        let terrain = terrain
        groundMeshes = terrain.usedZones.map { terrain.mesh(zone: $0) }
        roads = Roads.build(mission.roads, on: terrain)

        var assembly = Assembly(files: files)
        assembly.loadFireworks()
        // Multiplayer maps have starting places instead of a player's car.
        let start = mission.objects.firstIndex(where: \.isPlayer) ?? mission.objects.firstIndex { $0.kind == 1 }
        var player: SceneCar?
        // Who or what each object has become, for the script.
        var actors: [UInt64: Actor] = [:]
        for (i, object) in mission.objects.enumerated() {
            if i == start {
                // The player brings a car of their own to a starting place.
                let car = car ?? (files.contains(object.label + ".vcf") ? object.label : "vppirna1")
                do {
                    player = try assembly.car(car, at: Transform(object.placement))
                    player?.side = object.side
                    actors[object.mark] = .car(0)
                    continue
                } catch { assembly.problems.append("\(car) cannot be driven: \(error)") }
            }
            if object.label == "spawn" || object.label == "regen" { continue }  // multiplayer starting places
            actors[object.mark] = assembly.add(object)
        }
        self.player = player
        if let script = mission.script {
            var assignment = Assignment()
            if files.contains(mission.world.assignment) {
                assignment = Assignment(try files.read(mission.world.assignment))
            } else { assembly.problems.append("the goals \(mission.world.assignment) are missing") }
            let things = script.things.map { thing in
                if let actor = actors[thing.mark] { return actor }
                assembly.problems.append("the script's \(thing.name) is not in the mission")
                return .nothing
            }
            func duration(_ clip: String) -> Double? { (try? files.sound(clip)).flatMap { try? SoundClip($0).duration } }
            self.script = SceneScript(script, assignment: assignment, actors: things, clips: script.clips.map(duration),
                                      poetry: Dictionary(uniqueKeysWithValues: Poetry.clips.compactMap { clip in duration(clip).map { (clip, $0) } }))
        } else { self.script = nil }
        flyers = assembly.flyers
        gates = assembly.gates
        cockpit = player.flatMap { assembly.cockpit($0.name, palette: palette) }
        models = assembly.models
        instances = assembly.instances
        others = assembly.cars
        obstacles = Obstacles(assembly.obstacles)
        loose = assembly.loose
        fireworks = assembly.fireworks
        films = assembly.builder.films
        ground = Ground(terrain: terrain, surfaces: mission.world.surfaces, decks: assembly.decks)
        problems = assembly.problems + assembly.builder.missing.sorted().map { "\($0) is missing" }

        horizon = files.contains(mission.world.horizon)
            ? String(gameText: try files.read(mission.world.horizon)).split(whereSeparator: \.isWhitespace).map { $0.lowercased() } : []
        if let start { playerStart = Transform(mission.objects[start].placement) } else { playerStart = matrix_identity_float4x4 }
    }
}

/// Collects the objects of a mission.
private struct Assembly {
    /// What all objects with the same definition share.
    private struct Kind {
        var model = -1
        var broken: Int?
        var intactSolids: [Solid] = []
        var brokenSolids: [Solid] = []
        /// What cars drive on, by the part of the file.
        var decks: [(part: Int, intact: [[SIMD3<Float>]], broken: [[SIMD3<Float>]])] = []
        var health = Int.max
        var middle = SIMD3<Float>.zero
        /// What goes off when the object is destroyed as a whole.
        var explosions: [(kind: Int, place: SIMD3<Float>)] = []
        /// The parts of an .SDF object, which break one by one: what is drawn, and what happens when they break.
        var pieces: [Instance.Piece] = []
        var objectPieces: [Obstacles.Object.Piece] = []
        var sound: String?
        /// What slides open, and where the solid parts of it are in `intactSolids`.
        var gates: [(model: Int, place: Transform, way: SIMD3<Float>, time: Float, part: Int)] = []
        var gateSolids: [(solid: Int, way: SIMD3<Float>)] = []
    }

    let files: GameFiles
    var builder: ModelBuilder
    var problems: [String] = []
    private(set) var models: [Model] = []
    private(set) var instances: [Instance] = []
    private(set) var cars: [SceneCar] = []
    private(set) var flyers: [SceneFlyer] = []
    private(set) var gates: [SceneGate] = []
    private(set) var obstacles: [Obstacles.Object] = []
    private(set) var loose: [Int: Drive.Loose] = [:]
    private(set) var decks: [Ground.Deck] = []
    private(set) var fireworks = Fireworks()
    /// Indices into `Fireworks.explosions` by the name of the file.
    private var explosions: [String: Int] = [:]
    private var kinds: [String: Kind] = [:]
    private var knownCars: [String: SceneCar] = [:]
    /// What shots look like, by the name of the weapon.
    private var shotLooks: [String: ShotLook] = [:]
    /// The foot and the gun of weapons, by name and way of fitting.
    private var weaponModels: [String: (foot: Int?, gun: Int?)] = [:]
    private var parts: PartsCatalogue?

    init(files: GameFiles) {
        self.files = files
        builder = ModelBuilder(files: files)
    }

    private mutating func catalogue() throws -> PartsCatalogue {
        if let parts { return parts }
        let read = try PartsCatalogue(components: try files.read("compnent.cdf"), engineTable: try files.read("engsnd.dat"))
        parts = read
        return read
    }

    private mutating func add(_ model: Model) -> Int {
        models.append(model)
        return models.count - 1
    }

    private mutating func addIfAny(_ model: Model) -> Int? { model.isEmpty ? nil : add(model) }

    /// What every mission needs: the explosions of cars, smoke and splinters.
    mutating func loadFireworks() {
        fireworks.car = explosion("xcarx1.xdf")
        fireworks.small = explosion("xcars1.xdf")
        for colour in ["xwp1", "xsg1", "xbp1", "xcp1"] {
            fireworks.smoke.append([101, 201, 301].flatMap { first in (first...first + 3).map { picture("\(colour)_\($0)") } })
        }
        do {
            fireworks.splinters = [add(try builder.mesh("chunk1")), add(try builder.mesh("chunk2"))]
            fireworks.chip = add(try builder.mesh("chunk4"))
        } catch { problems.append("splinters: \(error)") }
        // White, green, yellow, red. The first two corners are the upper ones.
        fireworks.marks = [2, 1, 4, 3].map { colour in (1...4).map { picture("ztarg\(colour)0\($0)") } }
    }

    /// The weapons of a car, and the pistol of its driver.
    private mutating func fit(_ equipment: Equipment) -> [FittedWeapon] {
        var weapons: [FittedWeapon] = []
        for (row, place) in equipment.rows.enumerated() {
            guard let definition = place.weapon else { continue }
            do {
                var weapon = try fit(definition, row: row, on: place.mount)
                (weapon.file, weapon.mountNumber) = (place.file, place.mount.number)
                weapons.append(weapon)
            } catch { problems.append("\(definition.name): \(error)") }
        }
        for hand in [FittedWeapon.Aim.leftHand, .rightHand] {
            var pistol = FittedWeapon.handgun(hand)
            pistol.shots = look(of: .handgun)
            weapons.append(pistol)
        }
        return weapons
    }

    private mutating func fit(_ definition: WeaponDefinition, row: Int, on mount: CarBody.Mount) throws -> FittedWeapon {
        let fitting: WeaponDefinition.Fitting = definition.isTurret ? .turret : mount.kind == .side ? .side : mount.kind == .inside ? .inside : .top
        var weapon = FittedWeapon(definition, row: row, aim: definition.isTurret ? .turret : mount.direction == .back ? .back : .front, mount: Transform(mount.placement))
        weapon.muzzle = definition.muzzle(fitting).map { Transform($0) } ?? matrix_identity_float4x4
        let parts = definition.model(fitting), key = "\(definition.name) \(fitting)"
        if definition.isTurret, let foot = parts.first(where: { $0.geometry.uppercased().hasSuffix("TU") }), let gun = parts.first(where: { $0.geometry.uppercased().hasSuffix("GN") }) {
            // The foot turns to the side and the gun on it up and down, each about its own zero.
            let low = Transform(foot.placement), isChild = gun.parent.uppercased() == foot.geometry.uppercased()
            weapon.mount *= low
            weapon.pivot = isChild ? Transform(gun.placement) : low.inverse * Transform(gun.placement)
            weapon.muzzle = (low * weapon.pivot).inverse * weapon.muzzle
            if weaponModels[key] == nil { weaponModels[key] = (addIfAny(try builder.mesh(foot.geometry)), addIfAny(try builder.mesh(gun.geometry))) }
        } else if weaponModels[key] == nil {
            weaponModels[key] = (parts.isEmpty ? nil : addIfAny(try builder.scenery(parts)), nil)
        }
        (weapon.foot, weapon.gun) = weaponModels[key]!
        weapon.shots = look(of: definition)
        return weapon
    }

    private mutating func look(of weapon: WeaponDefinition) -> ShotLook {
        if let known = shotLooks[weapon.name] { return known }
        var look = ShotLook()
        let projectile = weapon.projectile
        look.effects = projectile.effects.map { $0.flatMap { explosion($0) } }
        if let name = weapon.flash {
            do {
                // The disc comes first, then the flame along the barrel.
                let parts = try EffectDefinition(try files.read(name)).parts.intact
                look.flash = (try parts.first.flatMap { addIfAny(try builder.scenery([$0])) }, try parts.dropFirst().first.flatMap { addIfAny(try builder.scenery([$0])) })
            } catch { problems.append("\(name): \(error)") }
        }
        func trail(_ name: String) -> [Int] { [101, 201, 301].map { picture("\(name)_\($0)") } }
        func flame(_ name: String) -> [[Int]] { [101, 201, 301].map { first in (first...first + 3).map { picture("\(name)_\($0)") } } }
        switch projectile.kind {
        case .shell: look.trace = picture("mcannon")
        case .rocket: look.smoke = trail("xdu1")
        case .heatSeeker: look.smoke = trail("xsh1")
        // The trail of a shot is chosen by its kind (0x49f8d2): the 4Get-U-Not has the radar missile's, the Chemical Mortar the
        // phosphorus grenade's.
        case .radarSeeker, .forgetMeNot: look.smoke = trail("xsr1")
        case .grenade: look.smoke = trail("xme1")
        case .phosphorus, .chemical: look.smoke = trail("xmw1")
        case .cluster: look.smoke = trail("xmc1")
        case .fire: look.flames = flame("xfl1")
        case .gas: look.flames = flame("xfm1")
        case .napalm: look.flames = flame("xfh1")
        case .ballOfFlame:
            // The pictures of its model's surface, facing the viewer (0x49fa47 takes the name from the model, 0x4a0156).
            do { look.sprite = try builder.sprite(projectile.parts).map { ($0.low, $0.high, $0.pictures.map { picture($0) }) } } catch { problems.append("\(weapon.name): \(error)") }
        default: break
        }
        // Bullets and shells are drawn as lines, flames as pictures.
        if ![.bullet, .pistolBullet, .shell, .fire, .gas, .napalm, .ballOfFlame, .other].contains(projectile.kind), !projectile.parts.isEmpty {
            do { look.model = addIfAny(try builder.scenery(projectile.parts)) } catch { problems.append("\(weapon.name): \(error)") }
        }
        shotLooks[weapon.name] = look
        return look
    }

    private mutating func picture(_ name: String) -> Int {
        if let known = fireworks.pictures.firstIndex(of: name) { return known }
        fireworks.pictures.append(name)
        return fireworks.pictures.count - 1
    }

    /// - Parameter file: the name of an .XDF file.
    private mutating func explosion(_ file: String) -> Int? {
        let name = file.lowercased()
        if let known = explosions[name] { return known }
        do {
            let definition = try EffectDefinition(try files.read(name)), (low, high, pictures) = try builder.billboard(definition)
            // The game keeps no kinds of an explosion (0x4b8e00 copies them, 0x4b8d30 leaves them out): every explosion with
            // points hurts, as explosive damage (0x49ed90).
            fireworks.explosions.append(Explosion(duration: definition.duration, damage: definition.damage, radius: definition.radius,
                                                  low: low, high: high, frames: pictures.map { picture($0) }))
            explosions[name] = fireworks.explosions.count - 1
            return explosions[name]
        } catch {
            problems.append("\(name): \(error)")
            return nil
        }
    }

    mutating func car(_ name: String, at start: Transform) throws -> SceneCar {
        if let known = knownCars[name] {
            var car = SceneCar(name: name, spec: known.spec, look: known.look, weapons: known.weapons, specials: known.specials, start: start)
            car.fit = known.fit
            return car
        }
        let car = try builder.carInPieces(name)
        guard let bounds = car.body.bounds else { throw FormatError.corrupt("a car without a body") }
        let spec = try CarSpec(name, files: files, body: bounds)
        var look = SceneCar.Look()
        look.rest = addIfAny(car.rest)
        look.sides = car.sides.map { $0.map { addIfAny($0) } }
        look.wreck = addIfAny(car.wreck)
        look.wheels = car.wheels.map { $0.map { SceneCar.Look.Wheel(model: add($0.model), flat: $0.flat.map { add($0) }, place: $0.place) } }
        look.smoke = car.smoke
        look.pieces = car.pieces.map { (add($0.model), $0.place) }
        let equipment = try Equipment(name, files: files)
        var made = SceneCar(name: name, spec: spec, look: look, weapons: fit(equipment), specials: equipment.specials, start: start)
        made.fit = CarFit(try CarConfiguration(try files.read(name + ".vcf")), catalogue: try catalogue())
        knownCars[name] = made
        return made
    }

    mutating func cockpit(_ name: String, palette: Palette) -> Cockpit? {
        do {
            guard let model = try builder.cockpit(name) else { return nil }
            let (instruments, missing) = try Instruments.load(try Equipment(name, files: files), files: files, palette: palette)
            problems += missing
            return Cockpit(inside: add(model.inside), mirror: addIfAny(model.mirror), needle: addIfAny(model.needle), eye: model.eye,
                           speedNeedle: model.speedNeedle, engineNeedle: model.engineNeedle, instruments: instruments)
        } catch {
            problems.append("\(name) has no cockpit: \(error)")
            return nil
        }
    }

    /// - Returns: what the script calls it.
    mutating func add(_ object: Mission.Object) -> Actor {
        let place = Transform(object.placement)
        if object.kind == 1, files.contains(object.label + ".vcf") {
            do {
                cars.append(try car(object.label, at: place))
                cars[cars.count - 1].side = object.side
                return .car(cars.count)
            } catch { problems.append("\(object.label) is no car that can move: \(error)") }
        }
        // The same definition may serve as different kinds of object.
        let key = "\(object.label) \(object.kind)"
        if kinds[key] == nil {
            do {
                kinds[key] = try load(object.label, as: object.kind)
            } catch {
                problems.append("\(object.label): \(error)")
                kinds[key] = Kind()
            }
        }
        guard let kind = kinds[key], kind.model >= 0 else { return .nothing }
        if object.kind == 9, let bounds = models[kind.model].bounds {
            flyers.append(SceneFlyer(model: kind.model, start: place, low: bounds.low, high: bounds.high, health: kind.health, side: object.side))
            return .flyer(flyers.count - 1)
        }
        let i = instances.count
        instances.append(Instance(model: kind.model, broken: kind.broken, transform: place, pieces: kind.pieces))
        if !kind.intactSolids.isEmpty {
            var obstacle = Obstacles.Object(kind: object.kind, instance: i, place: place, intact: kind.intactSolids, broken: kind.brokenSolids, health: kind.health)
            obstacle.explosions = kind.explosions
            obstacle.pieces = kind.objectPieces
            obstacle.sound = kind.sound
            obstacle.gate = kind.gateSolids
            obstacles.append(obstacle)
        }
        if object.kind == 4 { loose[i] = Drive.Loose(model: kind.model, place: place, middle: kind.middle) }
        for deck in kind.decks {
            decks.append(Ground.Deck(instance: i, part: deck.part, intact: deck.intact.map { $0.map(place.point) }, broken: deck.broken.map { $0.map(place.point) }))
        }
        gates += kind.gates.map { SceneGate(instance: i, part: $0.part, model: $0.model, place: $0.place, way: $0.way, time: $0.time) }
        return .object(i)
    }

    private mutating func load(_ name: String, as number: Int) throws -> Kind {
        var kind = Kind()
        if files.contains(name + ".vcf") {
            // Turrets and helicopters.
            let car = try builder.carInPieces(name), configuration = try CarConfiguration(try files.read(name + ".vcf"))
            var model = car.body
            for wheel in car.wheels.compactMap(\.self) { model.add(wheel.model, at: wheel.place) }
            kind.model = add(model)
            if let bounds = model.bounds { kind.intactSolids = [Solid(low: bounds.low, high: bounds.high)] }
            // Their sides and what is behind them, as if every shot hit the same one.
            kind.health = max((zip(configuration.armour, configuration.chassis).map { $0 + $1 }.max() ?? 0), 1)
            kind.broken = addIfAny(car.wreck)
            if let bounds = car.wreck.bounds { kind.brokenSolids = [Solid(low: bounds.low, high: bounds.high)] }
            if let found = fireworks.car { kind.explosions = [(found, .zero)] }
            // They explode like cars.
            kind.sound = "vexplode.wav"
            return kind
        }
        guard files.contains(name + ".sdf") else { throw FormatError.missingFile("definition of \"\(name)\"") }
        let definition = try SceneryDefinition(try files.read(name + ".sdf")), shape = Obstacles.Object.standardShape(kind: number)
        kind.sound = definition.sound
        let model = try builder.scenery(definition.parts.intact)
        kind.model = add(model)
        if let bounds = model.bounds { kind.middle = (bounds.low + bounds.high) / 2 }
        guard shape != .none else { return kind }
        let parts = try builder.sceneryParts(definition.parts, standard: shape, markedDecks: number == 12)
        // Each part has its own health. Flags take no damage (0x46ac50).
        let isFlag = name.lowercased().contains("flag")
        kind.intactSolids = parts.intactSolids.map { found in
            var solid = found.solid
            if isFlag { solid.isHarmless = true }
            return solid
        }
        kind.gateSolids = parts.intactSolids.enumerated().compactMap { i, part in part.way.map { (i, $0) } }
        kind.gates = parts.pieces.enumerated().compactMap { i, piece in piece.gate.map { (add($0.model), $0.place, $0.way, $0.time, i) } }
        // Signs fly off as a whole. Their second set holds rubbish.
        guard number != 4 else { return kind }
        kind.brokenSolids = parts.brokenSolids
        kind.pieces = parts.pieces.map { Instance.Piece(intact: addIfAny($0.intact), broken: addIfAny($0.broken)) }
        for piece in parts.pieces {
            // Only the parts of the building class (0x458ac0) throw splinters and explode when they break. Poles and plants
            // (kind 3) just fall over (0x46ac50).
            let hasClass = [2, 3, 4, 11, 12, 92].contains(piece.kind)
            var found = Obstacles.Object.Piece(name: piece.name, parent: piece.parent, middle: hasClass ? piece.middle : nil)
            if let (what, place) = piece.explosion {
                switch what {
                case .named: if number != 3, let index = explosion(definition.explosion ?? "xbldx1.xdf") { kind.explosions.append((index, place)) }
                case .large: if hasClass, piece.kind != 3, let index = explosion("xbldx1.xdf") { found.explosion = (index, place) }
                case .small: if hasClass, piece.kind != 3, let index = explosion("xcars1.xdf") { found.explosion = (index, place) }
                }
            }
            kind.objectPieces.append(found)
        }
        if number == 11 || number == 12 {
            kind.decks = parts.pieces.enumerated().compactMap { i, piece in piece.intactDeck.isEmpty && piece.brokenDeck.isEmpty ? nil : (i, piece.intactDeck, piece.brokenDeck) }
        }
        return kind
    }
}
