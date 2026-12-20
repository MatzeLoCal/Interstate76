import I76Formats
import simd

/// The instruments of a dashboard. Those that are pictures are put together here from the pieces that the game has for
/// them, after the original's rules; the two dials only need the angles of their needles. See Claude/Docs/COCKPIT.md.
public struct Instruments: Sendable {
    /// The instruments by the picture that stands for them in the model of the cockpit.
    public enum Panel: String, Sendable, CaseIterable {
        case damage = "zsy_", compass = "zcm_", gear = "zgear101", weapons = "zbk_", specials = "zbks_", radar = "zradf000", wheel = "zswls101"
        /// The driver's pistol at the side windows.
        case leftHand = "zhl45101", rightHand = "zhr45101"
    }

    /// What a panel shows now. The version counts up whenever the picture changes.
    public struct Shown: Sendable {
        public var picture: Picture
        public var version = 1
    }

    public private(set) var shown: [Panel: Shown] = [:]
    /// Degrees, clockwise from the rest position.
    public private(set) var speedNeedle: Float = 0
    public private(set) var engineNeedle: Float = 0

    private let layout: PictureLayout
    private let pieces: [String: Picture]
    private let palette: Palette
    private let equipment: Equipment
    /// The steering wheel with the driver's hand from full left to full right, and the radar with its line in 30 places and without.
    private let wheels: [Picture]
    private let sweeps: [Picture]
    private var hands: [Panel: Hand]
    private var wheelPosition = Instruments.wheelStraight

    // What the pictures show, to know when they have to be drawn again.
    private var lamps: [Lamp] = []
    private var compass = -1
    private var selector: GearSelector?
    private var wheel = -1
    private var radar = Radar()
    private var drawnRadar: (look: Radar.Look, isFar: Bool)?
    private var weaponRows: [Row?]
    private var specialRows: [Row?]

    /// What a line of the weapons or the specials shows.
    private struct Row: Equatable {
        var label: String
        var lamp: Lamp
        var number: Int
    }

    private static let wheelStraight: Float = 9

    /// A hand that raises its pistol in six pictures (0x46e5a0).
    private struct Hand {
        var pictures: [Picture]
        /// The recoil of a shot.
        var recoil: [Picture]
        /// Seconds since it began to rise.
        var raised: Float = 0
        var picture = -1

        static let secondsPerPicture: Float = 0.1
    }

    /// - Returns: the instruments, and the names of pictures that the installation does not have.
    public static func load(_ equipment: Equipment, files: GameFiles, palette: Palette) throws -> (Instruments, missing: [String]) {
        var pieces: [String: Picture] = [:], missing: [String] = []
        func picture(_ name: String) throws -> Picture? {
            guard let picture = try files.picture(name, palette: palette) else { missing.append("\(name) is missing"); return nil }
            return picture
        }
        for name in ["zsy_", "zsye", "zcm_", "zcme", "zgear101", "zgear2e", "zgeare", "zbk_", "zbks_", "zwpe", "zdde", "zdue", "zdse", "znbe", "zbar_", "zrge", "ztge"] {
            pieces[name] = try picture(name)
        }
        let wheels = try TextureTable(try files.read("zswls101.tmt")).pictures.compactMap(picture)
        let sweeps = try TextureTable(try files.read("zradf000.tmt")).pictures.prefix(31).compactMap(picture)
        var hands: [Panel: Hand] = [:]
        for panel in [Panel.leftHand, .rightHand] {
            let names = try TextureTable(try files.read(panel.rawValue + ".tmt")).pictures
            hands[panel] = Hand(pictures: try names.prefix(6).compactMap(picture), recoil: try names.dropFirst(6).prefix(3).compactMap(picture))
        }
        let layout = try PictureLayout(try files.read("vpit_1.elt"))
        return (Instruments(layout: layout, pieces: pieces, palette: palette, equipment: equipment, wheels: wheels, sweeps: Array(sweeps), hands: hands), missing)
    }

    private init(layout: PictureLayout, pieces: [String: Picture], palette: Palette, equipment: Equipment, wheels: [Picture], sweeps: [Picture], hands: [Panel: Hand]) {
        self.layout = layout
        self.pieces = pieces
        self.palette = palette
        self.equipment = equipment
        self.wheels = wheels
        self.sweeps = sweeps
        self.hands = hands
        let first = equipment.rows.firstIndex { $0.weapon != nil }
        weaponRows = equipment.rows.enumerated().map { i, row in row.weapon.map { Row(label: i == first ? $0.label.on : $0.label.off, lamp: .off, number: $0.ammunition) } }
        specialRows = equipment.specials.map { Row(label: $0.label + "_off", lamp: .off, number: $0.uses) }
        show(.weapons, weaponsPicture())
        show(.specials, specialsPicture())
    }

    private mutating func show(_ panel: Panel, _ picture: Picture?) {
        guard let picture else { return }
        shown[panel] = Shown(picture: picture, version: (shown[panel]?.version ?? 0) + 1)
    }

    public mutating func update(_ drive: Drive, seconds: Float) {
        let car = drive.car
        // Miles per hour. The dial ends at 150.
        speedNeedle = min(car.speed * 2.23694, 150) * 1.85333
        engineNeedle = min(car.engine.rpm, 8400) * 0.028125

        let lamps = Instruments.lamps(car.condition)
        if lamps != self.lamps {
            self.lamps = lamps
            show(.damage, damagePicture())
        }
        let compass = Instruments.compass(heading: atan2(car.pose.forward.x, car.pose.forward.z))
        if compass != self.compass {
            self.compass = compass
            show(.compass, compassPicture())
        }
        if car.selector != selector {
            selector = car.selector
            show(.gear, gearPicture(car.selector))
        }
        wheelPosition = approach(wheelPosition, Instruments.wheel(steering: car.controls.steering), 2 * seconds)
        let wheel = Int(wheelPosition.rounded())
        if wheel != self.wheel, wheels.indices.contains(wheel) {
            self.wheel = wheel
            show(.wheel, wheels[wheel])
        }
        updateRows(car)
        radar.update(drive)
        let look = radar.look, isFar = drive.radarRange > 300
        if drawnRadar == nil || drawnRadar! != (look, isFar) {
            drawnRadar = (look, isFar)
            show(.radar, radarPicture(look, isFar: isFar))
        }
    }

    private mutating func updateRows(_ car: Car) {
        var weapons = weaponRows, specials = specialRows
        for weapon in car.armament.weapons {
            guard let row = weapon.fitted.row, weapons.indices.contains(row) else { continue }
            weapons[row] = Row(label: weapon.isSelected ? weapon.definition.label.on : weapon.definition.label.off, lamp: Instruments.lamp(weapon.health), number: weapon.ammunition)
        }
        for (i, slot) in car.extras.slots.enumerated() where specials.indices.contains(i) {
            specials[i] = Row(label: slot.special.label + (slot.isOn ? "_on" : "_off"), lamp: .off, number: slot.uses)
        }
        if weapons != weaponRows {
            weaponRows = weapons
            show(.weapons, weaponsPicture())
        }
        if specials != specialRows {
            specialRows = specials
            show(.specials, specialsPicture())
        }
    }

    /// - Parameter sinceShot: seconds since the pistol in the left and the right hand went off.
    mutating func aim(left: Bool, right: Bool, sinceShot: (left: Float, right: Float), seconds: Float) {
        for (panel, aims, sinceShot) in [(Panel.leftHand, left, sinceShot.left), (.rightHand, right, sinceShot.right)] {
            guard var hand = hands[panel], !hand.pictures.isEmpty else { continue }
            hand.raised = min(max(hand.raised + (aims ? seconds : -seconds), 0), Float(hand.pictures.count - 1) * Hand.secondsPerPicture)
            var picture = Int(hand.raised / Hand.secondsPerPicture + 0.001)
            // The recoil follows the pictures of the rising hand.
            if picture == hand.pictures.count - 1, sinceShot < Float(hand.recoil.count) * Hand.secondsPerPicture { picture += 1 + Int(sinceShot / Hand.secondsPerPicture) }
            if picture != hand.picture {
                hand.picture = picture
                let pictures = hand.pictures + hand.recoil
                show(panel, pictures[min(picture, pictures.count - 1)])
            }
            hands[panel] = hand
        }
    }

    /// Lays a named piece onto a named place.
    private func put(_ piece: String, of source: String, at place: String, of target: String, on picture: inout Picture) {
        guard let pieces = pieces[source], let area = layout.area(piece, in: source), let spot = layout.area(place, in: target) else { return }
        picture.draw(pieces, area, x: spot.x, y: spot.y)
    }

    // MARK: Damage

    /// The colours of the lamps, from what is left of a part.
    enum Lamp: String { case off, green = "grn", yellow = "ylw", red, dark = "drk" }

    static func lamp(percent: Int) -> Lamp {
        switch percent {
        case 100...: .off
        case 67...: .green
        case 34...: .yellow
        case 1...: .red
        default: .dark
        }
    }

    private static func lamp(_ health: Condition.Health?) -> Lamp { lamp(percent: Int((health?.share ?? 1) * 100 + 0.5)) }

    /// Each lamp of the damage panel with the name of its pictures. The armour is the outer ring, the chassis the inner one.
    private static let lampNames = [("engine", "engine"), ("suspen", "suspen"), ("brakes", "brakes"), ("farm", "farm"), ("larm", "larm"), ("rarm", "rarm"), ("barm", "barm"),
                                    ("fchas", "fchas"), ("lchas", "lchas"), ("rchas", "rchas"), ("bchas", "bchas"),
                                    ("frtire", "tire"), ("fltire", "tire"), ("rrtire", "tire"), ("rltire", "tire")]

    private static func lamps(_ condition: Condition) -> [Lamp] {
        let parts: [Condition.Health?] = [condition.engine, condition.suspension, condition.brakes] + condition.armour[0..<4] + condition.chassis[0..<4]
            + [0, 1, 4, 5].map { condition.tyres[$0] }
        return parts.map { lamp($0) }
    }

    private func damagePicture() -> Picture? {
        guard var picture = pieces["zsy_"] else { return nil }
        for ((place, piece), lamp) in zip(Instruments.lampNames, lamps) { put("\(piece)_\(lamp.rawValue)", of: "zsye", at: place, of: "zsy_", on: &picture) }
        return picture
    }

    // MARK: Compass, gear and steering wheel

    /// Where the window of the compass begins on its strip. Heading 0 is north, the angle grows to the east.
    static func compass(heading: Float) -> Int {
        let share = heading / (2 * .pi), x = Int((share - share.rounded(.down)) * 263 + 0.5) + 2
        return x == 2 ? 265 : x
    }

    private func compassPicture() -> Picture? {
        guard var picture = pieces["zcm_"], let strip = pieces["zcme"], let window = layout.area("compass_window", in: "zcm_") else { return nil }
        picture.draw(strip, PictureLayout.Area(x: compass, y: 1, width: 29, height: 15), x: window.x, y: window.y)
        return picture
    }

    private func gearPicture(_ selector: GearSelector) -> Picture? {
        guard var picture = pieces["zgear101"] else { return nil }
        let place = switch selector {
        case .park: "park"
        case .reverse: "reverse"
        case .neutral: "neutral"
        case .drive: "drive"
        case .third: "second"
        case .second: "first"
        }
        put("prndback", of: "zgear2e", at: "prnd", of: "zgear101", on: &picture)
        put("arrow", of: "zgeare", at: place, of: "zgear101", on: &picture)
        return picture
    }

    /// Which picture of the wheel belongs to how far it is turned: 0 is full left, 9 straight ahead and 36 would be full right.
    static func wheel(steering: Float) -> Float { min(wheelStraight + (steering < 0 ? -27 * steering : -9 * steering), 35) }

    // MARK: Weapons and specials

    private func draw(_ row: Row?, line n: Int, prefix: String, of target: String, labels: String, on picture: inout Picture) {
        guard let row else { return }
        let colour = switch row.lamp {
        case .off: "off"
        case .green: "green"
        case .yellow: "yellow"
        case .red: "red"
        case .dark: "drk"
        }
        put(colour, of: "zdde", at: "\(prefix)diode_\(n)", of: target, on: &picture)
        put(row.label, of: labels, at: "\(prefix)dymo_\(n)", of: target, on: &picture)
        guard let digits = pieces["znbe"], let place = layout.area("\(prefix)bracket_\(n)", in: target) else { return }
        var rest = row.number
        for x in [154, 145, 136, 127] {
            picture.draw(digits, PictureLayout.Area(x: 0, y: rest % 10 * 10, width: 8, height: 10), x: place.x + x, y: place.y + 7)
            rest /= 10
        }
    }

    private func weaponsPicture() -> Picture? {
        guard var picture = pieces["zbk_"] else { return nil }
        for (i, row) in weaponRows.enumerated() {
            // The original takes a housing at random.
            put("housing\(i + 1)", of: "zwpe", at: "bracket_\(i + 1)", of: "zbk_", on: &picture)
            draw(row, line: i + 1, prefix: "", of: "zbk_", labels: "zdue", on: &picture)
        }
        let forward = (equipment.rows.lastIndex { $0.weapon != nil && $0.pointsForward } ?? -1) + 1
        put("sepbar", of: "zbar_", at: "separator_\(forward + 1)", of: "zbk_", on: &picture)
        return picture
    }

    private func specialsPicture() -> Picture? {
        guard var picture = pieces["zbks_"] else { return nil }
        for i in 0..<3 {
            put("housing\(i + 1)", of: "zwpe", at: "sp_bracket_\(i + 1)", of: "zbks_", on: &picture)
            if specialRows.indices.contains(i) { draw(specialRows[i], line: i + 1, prefix: "sp_", of: "zbks_", labels: "zdse", on: &picture) }
        }
        return picture
    }

    // MARK: Radar

    private func radarPicture(_ look: Radar.Look, isFar: Bool) -> Picture? {
        guard sweeps.indices.contains(look.line) else { return nil }
        var picture = sweeps[look.line]
        put(isFar ? "range_3" : "range_1", of: "zrge", at: "range_pos", of: "zrad", on: &picture)
        put(look.dots.isEmpty ? "radled_2" : "radled_1", of: "ztge", at: "led_pos", of: "zrad", on: &picture)
        for dot in look.dots {
            for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1)] { picture.dot(dot.x + x, dot.y + y, palette.colors[dot.color]) }
        }
        return picture
    }
}
