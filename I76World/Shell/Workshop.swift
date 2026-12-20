import I76Formats

/// The original's screens between two missions of the trip, drawn and worked as `i76shell.dll` does them: the
/// Car / Van Inventory with the Field Salvage (DATABASE.MW2 picture 2, or 29 when the mission left none) and the Build
/// and Repair Form (picture 0), with the lists that open over them, Tad's card for questions and the messages. Every
/// place and size is the shell's; Claude/Docs/SHELL.md says where each was read.
public struct Workshop: Sendable {
    /// `unmanaged` is the notice that comes instead of both with No Salv. Manag. (0x10023fc0).
    public enum Page: Sendable { case salvage, build, unmanaged }
    /// What the screens ask of the game.
    public enum Outcome: Sendable, Equatable { case driveOn, saveBookmark }

    public enum Popup: Sendable {
        /// The parts of the van that can go to a place on the car.
        case picker(TripCar.Slot)
        /// The inventory for choosing repairs, with the trip as it was when it opened, for Cancel.
        case repairs(Trip)
        /// A drawing of the dialog set with an OK button.
        case message(Int)
        case question(Question)
    }

    public enum Question: Sendable { case leaveSalvage, leaveBehind }

    /// Where a part of a list is.
    enum Place: Sendable, Equatable {
        case car(TripCar.Slot)
        case van(Int)
        case repair(Int)
        case salvage(Int)
    }

    struct Entry: Sendable {
        let part: CarPart
        let place: Place
    }

    public private(set) var trip: Trip
    public private(set) var page: Page = .salvage
    public private(set) var popup: Popup?
    private let book: PartsBook
    private let art: ShellArt
    private let mounts: [CarBody.Mount]
    private let vehicle: String
    /// The plating as the car is built, until the DEFENSE panel shares it out otherwise.
    private let built: Defense
    /// Kilograms of the body without its parts.
    private let bodyMass: Float
    /// The .45 in the hand row, which the total weight counts too.
    private let handWeight: Float
    /// The mission left something in the field salvage.
    private let hadSalvage: Bool
    /// Something was taken from the field salvage.
    private var took = false
    /// The first row shown of the lists that scroll, by their box.
    private var scrolled: [Box: Int] = [:]
    /// Which of the five strokes of each colour marks damaged parts; the shell picks them at random when the screen
    /// opens (0x10018d18).
    private let strokes: [Int]

    /// - Parameters:
    ///   - strokes: the strokes for red, yellow and green, 0 to 4.
    ///   - managed: false with No Salv. Manag.: only the notice, with NEXT MISSION and SAVE BOOKMARK.
    public init(trip: Trip, book: PartsBook, art: ShellArt, strokes: [Int]? = nil, managed: Bool = true) throws {
        var trip = trip
        try trip.prepare(book)
        self.trip = trip
        self.book = book
        self.art = art
        mounts = try book.mounts(of: trip.car)
        let configuration = try CarConfiguration(try book.files.read(trip.car + ".vcf"))
        vehicle = configuration.name
        built = Defense(configuration)
        bodyMass = try CarBody(try book.files.read(configuration.body)).mass
        handWeight = book.weapon("gh45.gdf")?.weight ?? WeaponDefinition.handgun.weight
        hadSalvage = !trip.salvage.isEmpty
        if !managed { page = .unmanaged }
        self.strokes = strokes ?? (0..<3).map { _ in Int.random(in: 0..<5) }
    }

    // MARK: Places

    /// A rectangle as the shell keeps them: left, right, top and bottom, all inside.
    struct Box: Hashable, Sendable {
        let left: Int, right: Int, top: Int, bottom: Int

        init(_ left: Int, _ right: Int, _ top: Int, _ bottom: Int) { (self.left, self.right, self.top, self.bottom) = (left, right, top, bottom) }

        func contains(_ x: Int, _ y: Int) -> Bool { x >= left && x <= right && y >= top && y <= bottom }
        func moved(_ x: Int, _ y: Int) -> Box { Box(left + x, right + x, top + y, bottom + y) }
    }

    /// A list: its box, how many rows show, and whether it has a heading inside the box with arrows to scroll.
    struct ListBox: Sendable {
        let box: Box
        let rows: Int
        var scrolls = false

        /// The rows are as high as the lettering and two more (0x10018e05).
        static let row = 17
        var first: Int { box.top + 1 + (scrolls ? ListBox.row : 0) }

        func row(at y: Int) -> Int? {
            let row = (y - first) / ListBox.row
            return y >= first && row < rows ? row : nil
        }
    }

    // The Car / Van Inventory and Field Salvage (0x10048ee8).
    static let inventory: [CarPart.Kind: ListBox] = [
        .engine: ListBox(box: Box(25, 172, 34, 85), rows: 3), .special: ListBox(box: Box(25, 172, 103, 255), rows: 9),
        .weapon: ListBox(box: Box(173, 318, 51, 238), rows: 11), .wheel: ListBox(box: Box(320, 465, 50, 238), rows: 11),
        .brakes: ListBox(box: Box(464, 613, 34, 118), rows: 5), .suspension: ListBox(box: Box(469, 613, 136, 203), rows: 4),
    ]
    static let salvage: [CarPart.Kind: ListBox] = [
        .engine: ListBox(box: Box(10, 154, 275, 338), rows: 2, scrolls: true), .weapon: ListBox(box: Box(167, 312, 275, 463), rows: 9, scrolls: true),
        .special: ListBox(box: Box(10, 154, 344, 457), rows: 5, scrolls: true), .wheel: ListBox(box: Box(325, 470, 275, 446), rows: 8, scrolls: true),
        .brakes: ListBox(box: Box(484, 629, 275, 377), rows: 4, scrolls: true), .suspension: ListBox(box: Box(484, 629, 378, 443), rows: 2, scrolls: true),
    ]
    static let acceptSalvage = Box(331, 471, 452, 467)
    static let salvageBookmark = Box(490, 631, 450, 469)

    // The Build and Repair Form (0x100433d8).
    static let parts = ListBox(box: Box(106, 263, 39, 156), rows: 7)
    static let weapons = ListBox(box: Box(106, 266, 165, 248), rows: 5)
    static let hand = Box(106, 266, 250, 266)
    static let specials = ListBox(box: Box(106, 263, 274, 323), rows: 3)
    static let repairOrder = ListBox(box: Box(450, 616, 48, 263), rows: 10, scrolls: true)
    static let defense = Box(106, 265, 353, 436)
    /// The DEFENSE buttons, from the table at 0x1004b1c8: in each row armour minus and plus, chassis minus and plus,
    /// and the rows' tops and bottoms. The shell's test of a button leaves its edges out (0x10027bf0).
    static let defenseButtons: [(plate: Defense.Plate, adds: Bool, left: Int, right: Int)] = [
        (.armour, false, 108, 117), (.armour, true, 152, 161), (.chassis, false, 208, 217), (.chassis, true, 254, 263),
    ]
    static let defenseRows: [(top: Int, bottom: Int)] = [(355, 366), (373, 382), (390, 400), (406, 416)]
    /// BALANCE (0x100255d2), edges left out as well.
    static let balance = Box(185, 246, 422, 435)
    static let fieldSalvage = Box(170, 309, 451, 468)
    // These three are where the picture shows them.
    static let done = Box(330, 470, 451, 468)
    static let buildBookmark = Box(490, 630, 451, 468)
    static let selectRepairs = Box(480, 606, 241, 259)

    // The notice without salvage management (0x1004b090, 0x1004b0a4).
    static let nextMission = Box(182, 296, 273, 291)
    static let unmanagedBookmark = Box(308, 447, 273, 291)

    // The lists that open (0x100094c0): 172 wide at x 234, in the middle of the screen's height (0x100440b0).
    static let pickerFrame: [CarPart.Kind: Int] = [.engine: 0, .suspension: 1, .brakes: 2, .wheel: 3, .weapon: 4, .special: 5]
    static let pickerHeight = [136, 136, 152, 252, 252, 220]
    static let pickerList = [Box(13, 158, 29, 96), Box(13, 158, 29, 97), Box(9, 158, 29, 112), Box(13, 158, 29, 214), Box(13, 158, 29, 214), Box(13, 158, 29, 182)]
    static let pickerCancel = [Box(88, 158, 110, 125), Box(89, 158, 111, 124), Box(90, 158, 125, 138), Box(90, 158, 227, 240), Box(90, 158, 227, 240), Box(89, 158, 194, 208)]

    // The inventory for choosing repairs, drawing 6 at 16, 96 (0x1000a5f0, 0x100440f0).
    static let repairsAt = (x: 16, y: 96)
    static let repairLists: [CarPart.Kind: ListBox] = [
        .engine: ListBox(box: Box(10, 156, 31, 81).moved(16, 96), rows: 3), .special: ListBox(box: Box(10, 156, 99, 251).moved(16, 96), rows: 9),
        .weapon: ListBox(box: Box(157, 303, 49, 234).moved(16, 96), rows: 11), .wheel: ListBox(box: Box(305, 451, 49, 234).moved(16, 96), rows: 11),
        .brakes: ListBox(box: Box(448, 597, 31, 115).moved(16, 96), rows: 5), .suspension: ListBox(box: Box(451, 597, 134, 200).moved(16, 96), rows: 4),
    ]
    static let repairsDone = Box(298, 438, 262, 278).moved(16, 96)
    static let repairsCancel = Box(459, 598, 262, 278).moved(16, 96)

    // Messages (0x1000b800) and Tad's card (0x1000bc40).
    static let messageAt = (x: 179, y: 194)
    static let messageOK = Box(118, 162, 59, 77).moved(179, 194)
    static let cardAt = (x: 115, y: 130)
    static let yes = Box(258, 305, 114, 140).moved(115, 130)
    static let no = Box(313, 358, 114, 140).moved(115, 130)

    // Messages of the dialog set.
    static let oneTurret = 26, sameWheels = 27, turretsOnTop = 28

    // MARK: What the lists hold

    /// The car's parts, then the van's, then those left for repair, of one kind.
    func inventory(_ kind: CarPart.Kind) -> [Entry] {
        var entries: [Entry] = []
        if let build = trip.build {
            for slot in build.slots(mounts: mounts) {
                if let part = build[slot], part.kind == kind { entries.append(Entry(part: part, place: .car(slot))) }
            }
        }
        for (i, part) in trip.van.enumerated() where part.kind == kind { entries.append(Entry(part: part, place: .van(i))) }
        for (i, part) in trip.repairs.enumerated() where part.kind == kind { entries.append(Entry(part: part, place: .repair(i))) }
        return entries
    }

    func salvage(_ kind: CarPart.Kind) -> [Entry] {
        trip.salvage.enumerated().compactMap { $1.kind == kind ? Entry(part: $1, place: .salvage($0)) : nil }
    }

    /// The parts of the van that can go to a place, after "EMPTY" for a weapon or special that can come off.
    func choices(for slot: TripCar.Slot) -> [Entry?] {
        let empty: [Entry?] = switch slot {
        case .weapon, .special: trip.build?[slot] == nil ? [] : [nil]
        default: []
        }
        let parts: [Entry] = trip.van.enumerated().compactMap { book.fits($1, slot, on: mounts) ? Entry(part: $1, place: .van($0)) : nil }
        return empty + parts.map(Optional.some)
    }

    /// The places of the PARTS list: engine, suspension, brakes and four tyres.
    var partSlots: [TripCar.Slot] {
        [.engine, .suspension, .brakes] + (trip.build?.tyres.indices.filter { trip.build?.tyres[$0] != nil } ?? []).prefix(4).map(TripCar.Slot.tyre)
    }

    /// The weapons as the shell lists them: forward, top, rear, then droppers (0x10006280).
    var weaponMounts: [CarBody.Mount] { mounts.sorted { (Equipment.rank($0), $0.number) < (Equipment.rank($1), $1.number) } }

    /// "#1 Fwd", "#2 Top": each kind of mount counted by itself (0x10006302 to 0x10006443).
    var weaponLabels: [String] {
        var counts: [String: Int] = [:]
        return weaponMounts.map { mount in
            let kind = Workshop.group(of: mount)
            counts[kind, default: 0] += 1
            return "#\(counts[kind]!) \(kind)"
        }
    }

    static func group(of mount: CarBody.Mount) -> String {
        switch (mount.kind, mount.direction) {
        case (.top, _), (.turret, _): "Top"
        case (.dropper, _): "Dropper"
        case (_, .back): "Rear"
        default: "Fwd"
        }
    }

    // MARK: Damage

    /// 0 for a whole part, 1 with two thirds of its points or more, 2 with a third, 3 below (0x10032920).
    func damage(_ part: CarPart) -> Int {
        guard let left = part.condition else { return 0 }
        guard let full = book.whole(part.name), full > 0 else { return 1 }
        let third = Double(full) * (1.0 / 3.0)
        return Double(left) < third ? 3 : Double(left) < third + third ? 2 : 1
    }

    // MARK: Drawing

    public func draw() -> ShellCanvas {
        var canvas: ShellCanvas
        switch page {
        case .salvage:
            canvas = ShellCanvas(hadSalvage ? art.inventory : art.noSalvage)
            for kind in CarPart.Kind.allCases {
                if let list = Workshop.inventory[kind] { write(inventory(kind), in: list, on: &canvas) }
                if hadSalvage, let list = Workshop.salvage[kind] { write(salvage(kind), in: list, on: &canvas) }
            }
        case .build:
            canvas = ShellCanvas(art.buildForm)
            drawBuildForm(on: &canvas)
        case .unmanaged:
            // Everything else is in the picture.
            canvas = ShellCanvas(art.unmanaged)
        }
        switch popup {
        case .picker(let slot): drawPicker(slot, on: &canvas)
        case .repairs:
            canvas.draw(art.dialogs[6], x: Workshop.repairsAt.x, y: Workshop.repairsAt.y)
            for kind in CarPart.Kind.allCases {
                if let list = Workshop.repairLists[kind] { write(inventory(kind), in: list, on: &canvas) }
            }
        case .message(let frame):
            if art.dialogs.indices.contains(frame) { canvas.draw(art.dialogs[frame], x: Workshop.messageAt.x, y: Workshop.messageAt.y) }
        case .question(let question):
            let (x, y) = Workshop.cardAt
            canvas.draw(art.dialogs[11], x: x, y: y)
            switch question {
            case .leaveSalvage:
                // 0x10019400
                canvas.write("Leave without taking salvage?", font: art.hand, x: x + 0x6d, y: y + 0x24)
            case .leaveBehind:
                // 0x10005280
                canvas.write("Groove, anything still in 'Field", font: art.hand, x: x + 0x6e, y: y + 0x32)
                canvas.write("Salvage' gotta be left behind. You", font: art.hand, x: x + 0x64, y: y + 0x46)
                canvas.write("okay with that?", font: art.hand, x: x + 0x96, y: y + 0x5a)
            }
        case nil: break
        }
        return canvas
    }

    /// The rows of a list (0x1001a010): a stroke of colour under a damaged part, then its name after the sign of where it
    /// is: "{" in the car, "|" in the van, "}" in repair. The font draws these as (C), (V) and (R).
    private func write(_ entries: [Entry], in list: ListBox, on canvas: inout ShellCanvas) {
        let first = list.scrolls ? min(scrolled[list.box] ?? 0, max(entries.count - list.rows, 0)) : 0
        for (row, entry) in entries.dropFirst(first).prefix(list.rows).enumerated() {
            let x = list.box.left + 2, y = list.first + row * ListBox.row
            stroke(entry.part, x: x, y: y, on: &canvas)
            let sign = switch entry.place {
            case .car: "{ "
            case .van: "| "
            case .repair: "} "
            case .salvage: ""
            }
            canvas.write(sign + book.label(entry.part.name), font: art.hand, x: x, y: y)
        }
    }

    /// Red below a third, yellow below two thirds, green above, nothing for a whole part (0x10019f40).
    private func stroke(_ part: CarPart, x: Int, y: Int, on canvas: inout ShellCanvas) {
        let damage = damage(part)
        guard damage > 0 else { return }
        let colour = 3 - damage
        let set = art.marks[colour]
        if set.indices.contains(strokes[colour]) { canvas.draw(set[strokes[colour]], x: x, y: y) }
    }

    private func drawBuildForm(on canvas: inout ShellCanvas) {
        guard let build = trip.build else { return }
        canvas.write(vehicle, font: art.hand, x: 82, y: 10)

        // PARTS, WEAPONS, SPCL.: the place's name in small letters at the left (0x10005e4a), the part, and the arrow
        // that opens the list (0x100315d0).
        let partNames = ["Engine", "Suspension", "Brakes", "Tire FR", "Tire FL", "Tire RR", "Tire RL"]
        for (row, slot) in partSlots.enumerated() {
            slotRow(partNames[row], build[slot], list: Workshop.parts, row: row, on: &canvas)
        }
        for (row, (mount, label)) in zip(weaponMounts, weaponLabels).enumerated().prefix(Workshop.weapons.rows) {
            slotRow(label, build[.weapon(mount.number)], list: Workshop.weapons, row: row, on: &canvas)
        }
        canvas.write("Hand", font: art.small, x: Workshop.hand.left - 0x4b, y: Workshop.hand.top + 4)
        canvas.write(".45 CAL", font: art.hand, x: Workshop.hand.left + 2, y: Workshop.hand.top + 1)
        for row in 0..<3 {
            slotRow("Special \(row + 1)", build[.special(row)], list: Workshop.specials, row: row, on: &canvas)
        }

        // The car (0x10031b20).
        func set(_ sets: [[ShellDrawing]], _ number: Int?) -> [ShellDrawing]? {
            number.flatMap { sets.indices.contains($0 - 1) ? sets[$0 - 1] : nil }
        }
        func put(_ set: [ShellDrawing]?, _ frame: Int, _ x: Int, _ y: Int, turned: Bool = false) {
            if let set, set.indices.contains(frame) { canvas.draw(set[frame], x: x, y: y, turned: turned) }
        }
        put(set(art.engines, build.engine.number), damage(build.engine), 325, 112)
        put(set(art.suspensions, build.suspension.number), damage(build.suspension), 307, 298)
        put(set(art.brakes, build.brakes.number), damage(build.brakes), 283, 174)
        let corners = [(408, 119), (270, 119), (408, 312), (270, 312)]
        for (corner, slot) in partSlots.dropFirst(3).enumerated() {
            guard let tyre = build[slot], let kind = tyre.wheelKind?.asciiValue, kind >= 97 else { continue }
            let sets = art.wheels, index = Int(kind) - 97
            if sets.indices.contains(index) { put(sets[index], damage(tyre) + 4 * corner, corners[corner].0, corners[corner].1) }
        }
        // Weapons by their place in each group (0x10031f45, the tables at 0x1004cbe8 and 0x1004cc28); those at the
        // back are drawn turned round.
        let places: [String: [(Int, Int)]] = [
            "Fwd": [(305, 52), (395, 52), (336, 52)], "Top": [(316, 229), (372, 229)], "Rear": [(400, 382), (297, 382)], "Dropper": [(331, 382), (331, 405)],
        ]
        var counts: [String: Int] = [:]
        for mount in weaponMounts {
            let group = Workshop.group(of: mount), index = counts[group, default: 0]
            counts[group] = index + 1
            guard let part = build[.weapon(mount.number)], let drawing = book.weapon(part.name)?.drawing, drawing.count == 5,
                  let number = Int(drawing.dropFirst(3)), let place = places[group].flatMap({ $0.indices.contains(index) ? $0[index] : nil }) else { continue }
            put(art.weapons[String(drawing.prefix(3))], damage(part) + 4 * (number - 1), place.0, place.1, turned: group == "Rear")
        }
        // Specials (0x10032860, the table at 0x1004cbd0).
        for (row, place) in [(403, 191), (403, 226), (403, 260)].enumerated() {
            guard let special = build[.special(row)], let number = special.number, number >= 1, number <= 9 else { continue }
            put(art.specials, damage(special) + 4 * (number - 1), place.0, place.1)
        }

        // REPAIR ORDER (0x10005b80) and the time it takes (0x10031540).
        let order = Workshop.repairOrder, first = min(scrolled[order.box] ?? 0, max(trip.repairs.count - order.rows, 0))
        for (row, part) in trip.repairs.dropFirst(first).prefix(order.rows).enumerated() {
            let y = order.box.top + ListBox.row + 2 + row * ListBox.row
            stroke(part, x: order.box.left + 1, y: y, on: &canvas)
            canvas.write(book.label(part.name), font: art.hand, x: order.box.left + 1, y: y)
        }
        let time = min(trip.repairTime(book), PartsBook.repairTime) / 2
        if art.repairTime.indices.contains(time) { canvas.draw(art.repairTime[time], x: 618, y: 48) }

        // DEFENSE: tenths of the plates in small letters, rows FRONT, RIGHT, LEFT, REAR, and the spare weight below
        // (0x10025600).
        let box = Workshop.defense, defense = self.defense
        for (row, side) in Defense.rows.enumerated() {
            let y = box.top + 4 + row * ListBox.row
            if defense.armour.indices.contains(side) { canvas.write(Workshop.tenths(defense.armour[side]), font: art.small, x: box.left + 0x12, y: y) }
            if defense.chassis.indices.contains(side) { canvas.write(Workshop.tenths(defense.chassis[side]), font: art.small, x: box.left + 0x12 + 0x64, y: y) }
        }
        canvas.write(Workshop.tenths(defense.spare), font: art.small, x: box.left + 0x12 + 8, y: box.top + 4 + 4 * ListBox.row - 1)
        // "total weight:" (0x10005cb0).
        canvas.write(String(weight) + " LBS", font: art.hand, x: 0x21a, y: 0x1a4)
    }

    /// How the car's plating is shared out now.
    public var defense: Defense { trip.build?.defense ?? built }

    /// The total weight the form shows (0x10005cb0): the parts on the car as `PartsBook.weight` counts them, the .45 in
    /// the hand included, the plates without the spare at a tenth of a pound, and the body's kilograms in pounds.
    public var weight: Int {
        guard let build = trip.build else { return 0 }
        var parts: Double = 0
        for slot in partSlots { parts += Double(build[slot].map(book.weight) ?? 0) }
        for part in build.weapons.values { parts += Double(book.weight(part)) }
        for part in build.specials.compactMap(\.self) { parts += Double(book.weight(part)) }
        parts += Double(handWeight)
        let total = parts + Double(defense.plated) * 0.1 - Double(bodyMass) * -2.2046
        return Int(total)
    }

    static func tenths(_ value: Int) -> String { String(value / 10) + "." + String(abs(value) % 10) }

    private func slotRow(_ label: String, _ part: CarPart?, list: ListBox, row: Int, on canvas: inout ShellCanvas) {
        let y = list.first + row * ListBox.row
        canvas.write(label, font: art.small, x: list.box.left - 0x4b, y: y + 3)
        if art.dialogs.indices.contains(14) { canvas.draw(art.dialogs[14], x: 0xfe, y: y) }
        guard let part else {
            canvas.write("EMPTY", font: art.hand, x: list.box.left + 2, y: y)
            return
        }
        stroke(part, x: list.box.left + 2, y: y, on: &canvas)
        canvas.write(book.label(part.name), font: art.hand, x: list.box.left + 2, y: y)
    }

    private func drawPicker(_ slot: TripCar.Slot, on canvas: inout ShellCanvas) {
        guard let (frame, x, y) = picker(slot).map({ ($0.frame, $0.x, $0.y) }), art.dialogs.indices.contains(frame) else { return }
        canvas.draw(art.dialogs[frame], x: x, y: y)
        let list = pickerList(frame, x, y)
        for (row, entry) in choices(for: slot).prefix(list.rows).enumerated() {
            let y = list.first + row * ListBox.row
            guard let entry else {
                canvas.write("EMPTY", font: art.hand, x: list.box.left + 2, y: y)
                continue
            }
            stroke(entry.part, x: list.box.left + 2, y: y, on: &canvas)
            canvas.write(book.label(entry.part.name), font: art.hand, x: list.box.left + 2, y: y)
        }
    }

    /// The drawing of the list for a place, and where it goes.
    private func picker(_ slot: TripCar.Slot) -> (frame: Int, x: Int, y: Int)? {
        let kind: CarPart.Kind = switch slot {
        case .engine: .engine
        case .suspension: .suspension
        case .brakes: .brakes
        case .tyre: .wheel
        case .weapon: .weapon
        case .special: .special
        }
        guard let frame = Workshop.pickerFrame[kind] else { return nil }
        return (frame, 0xea, 0xf0 - Workshop.pickerHeight[frame] / 2)
    }

    private func pickerList(_ frame: Int, _ x: Int, _ y: Int) -> ListBox {
        let box = Workshop.pickerList[frame].moved(x, y)
        return ListBox(box: box, rows: (box.bottom - box.top + 2) / ListBox.row)
    }

    // MARK: Clicks

    /// A click of the mouse at a place of the 640 x 480 screen.
    public mutating func click(x: Int, y: Int) -> Outcome? {
        if let popup { return click(popup, x, y) }
        switch page {
        case .salvage: return clickSalvage(x, y)
        case .build: return clickBuild(x, y)
        case .unmanaged:
            // 0x100246e0: the next mission in the scene's own car, new.
            if Workshop.nextMission.contains(x, y) {
                trip.beginAfresh()
                return .driveOn
            }
            return Workshop.unmanagedBookmark.contains(x, y) ? .saveBookmark : nil
        }
    }

    private mutating func click(_ popup: Popup, _ x: Int, _ y: Int) -> Outcome? {
        switch popup {
        case .message:
            if Workshop.messageOK.contains(x, y) { self.popup = nil }
        case .question(let question):
            if Workshop.no.contains(x, y) {
                self.popup = nil
            } else if Workshop.yes.contains(x, y) {
                self.popup = nil
                switch question {
                case .leaveSalvage: page = .build
                case .leaveBehind:
                    trip.driveOn()
                    return .driveOn
                }
            }
        case .picker(let slot):
            guard let (frame, px, py) = picker(slot).map({ ($0.frame, $0.x, $0.y) }) else { break }
            if Workshop.pickerCancel[frame].moved(px, py).contains(x, y) {
                self.popup = nil
                break
            }
            let list = pickerList(frame, px, py)
            guard list.box.contains(x, y), let row = list.row(at: y) else { break }
            let choices = choices(for: slot)
            guard choices.indices.contains(row) else { break }
            self.popup = nil
            guard let entry = choices[row] else {
                trip.takeOff(slot)
                break
            }
            guard case .van(let i) = entry.place else { break }
            if let refusal = refusal(entry.part, at: slot) {
                self.popup = .message(refusal)
            } else {
                trip.fit(van: i, to: slot, book)
            }
        case .repairs(let before):
            if Workshop.repairsCancel.contains(x, y) {
                trip = before
                self.popup = nil
            } else if Workshop.repairsDone.contains(x, y) {
                self.popup = nil
            } else if let entry = entry(at: x, y, in: Workshop.repairLists, salvaged: false) {
                switch entry.place {
                case .van(let i): trip.repair(van: i, book)
                case .repair(let i): trip.unrepair(i)
                default: break
                }
            }
        }
        return nil
    }

    /// The message the shell gives for a weapon that cannot go to a mount, nil if it can.
    private func refusal(_ part: CarPart, at slot: TripCar.Slot) -> Int? {
        guard case .weapon(let number) = slot, let weapon = book.weapon(part.name), weapon.isTurret else { return nil }
        guard let mount = mounts.first(where: { $0.number == number }), mount.kind == .top || mount.kind == .turret else { return Workshop.turretsOnTop }
        let others = trip.build?.weapons.contains { $0.key != number && book.weapon($0.value.name)?.isTurret == true } ?? false
        return others ? Workshop.oneTurret : nil
    }

    private mutating func clickSalvage(_ x: Int, _ y: Int) -> Outcome? {
        if Workshop.acceptSalvage.contains(x, y) {
            if !took && !trip.salvage.isEmpty {
                popup = .question(.leaveSalvage)
            } else {
                page = .build
            }
            return nil
        }
        if Workshop.salvageBookmark.contains(x, y) { return .saveBookmark }
        guard hadSalvage else { return nil }
        for (kind, list) in Workshop.salvage where list.box.contains(x, y) {
            if scroll(list, x, y, count: salvage(kind).count) { return nil }
        }
        if let entry = entry(at: x, y, in: Workshop.salvage, salvaged: true), case .salvage(let i) = entry.place {
            trip.take(salvage: i)
            took = true
        } else if let entry = entry(at: x, y, in: Workshop.inventory, salvaged: false), case .van(let i) = entry.place {
            trip.leave(van: i)
        }
        return nil
    }

    private mutating func clickBuild(_ x: Int, _ y: Int) -> Outcome? {
        if Workshop.fieldSalvage.contains(x, y) {
            page = .salvage
        } else if Workshop.buildBookmark.contains(x, y) {
            return .saveBookmark
        } else if Workshop.done.contains(x, y) {
            if !sameWheelsOnEachAxle {
                popup = .message(Workshop.sameWheels)
            } else if !trip.salvage.isEmpty {
                popup = .question(.leaveBehind)
            } else {
                trip.driveOn()
                return .driveOn
            }
        } else if Workshop.selectRepairs.contains(x, y) {
            popup = .repairs(trip)
        } else if Workshop.defense.contains(x, y) {
            pressDefense(x, y)
        } else if Workshop.repairOrder.box.contains(x, y) {
            _ = scroll(Workshop.repairOrder, x, y, count: trip.repairs.count)
        } else if Workshop.parts.box.contains(x, y), let row = Workshop.parts.row(at: y), partSlots.indices.contains(row) {
            popup = .picker(partSlots[row])
        } else if Workshop.weapons.box.contains(x, y), let row = Workshop.weapons.row(at: y), weaponMounts.indices.contains(row) {
            popup = .picker(.weapon(weaponMounts[row].number))
        } else if Workshop.specials.box.contains(x, y), let row = Workshop.specials.row(at: y) {
            popup = .picker(.special(row))
        }
        return nil
    }

    /// The DEFENSE panel (0x100255a0): the row of the pointer, 17 high from the panel's top, then the button of that row;
    /// below the four rows BALANCE.
    private mutating func pressDefense(_ x: Int, _ y: Int) {
        var defense = self.defense
        if let button = defenseButton(x, y) {
            if button.adds {
                defense.strengthen(button.plate, side: button.side)
            } else {
                defense.lighten(button.plate, side: button.side)
            }
        } else if (y - Workshop.defense.top) / ListBox.row >= 4, Workshop.balance.left < x, x < Workshop.balance.right,
                  Workshop.balance.top < y, y < Workshop.balance.bottom {
            defense.balance()
        }
        if defense != self.defense { trip.arrange(defense) }
    }

    private func defenseButton(_ x: Int, _ y: Int) -> (plate: Defense.Plate, adds: Bool, side: Int)? {
        let row = (y - Workshop.defense.top) / ListBox.row
        guard y >= Workshop.defense.top, Workshop.defenseRows.indices.contains(row) else { return nil }
        let edges = Workshop.defenseRows[row]
        guard edges.top < y, y < edges.bottom, let button = Workshop.defenseButtons.first(where: { $0.left < x && x < $0.right }) else { return nil }
        return (button.plate, button.adds, Defense.rows[row])
    }

    /// Whether holding the mouse button down there goes on pressing, every tenth of a second as the shell's DEFENSE
    /// buttons do until it is let go (0x10024ea1).
    public func repeats(x: Int, y: Int) -> Bool {
        popup == nil && page == .build && defenseButton(x, y) != nil
    }

    /// The arrows at the left of a list's heading and below its rows.
    private mutating func scroll(_ list: ListBox, _ x: Int, _ y: Int, count: Int) -> Bool {
        guard list.scrolls, x < list.box.left + 22 else { return false }
        let first = scrolled[list.box] ?? 0
        if y < list.first {
            scrolled[list.box] = max(first - 1, 0)
        } else if y >= list.first + list.rows * ListBox.row {
            scrolled[list.box] = min(first + 1, max(count - list.rows, 0))
        } else {
            return false
        }
        return true
    }

    private func entry(at x: Int, _ y: Int, in lists: [CarPart.Kind: ListBox], salvaged: Bool) -> Entry? {
        for (kind, list) in lists where list.box.contains(x, y) {
            guard let row = list.row(at: y) else { return nil }
            let shown = salvaged ? salvage(kind) : inventory(kind), first = list.scrolls ? min(scrolled[list.box] ?? 0, max(shown.count - list.rows, 0)) : 0
            return shown.indices.contains(first + row) ? shown[first + row] : nil
        }
        return nil
    }

    /// "Gotta have the same size wheel on an axle": both tyres of each axle of the same kind.
    var sameWheelsOnEachAxle: Bool {
        guard let tyres = trip.build?.tyres else { return true }
        return stride(from: 0, to: tyres.count - 1, by: 2).allSatisfy { i in
            guard let right = tyres[i], let left = tyres[i + 1] else { return true }
            return right.wheelKind == left.wheelKind
        }
    }
}
