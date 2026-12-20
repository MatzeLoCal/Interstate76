import AppKit
import I76World

/// Keys by their place on an American keyboard: those the game keeps, and the names for launch arguments. The keys of
/// the actions come from the key map (`Keyboard`).
enum Key {
    static let w: UInt16 = 13, a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2, q: UInt16 = 12, e: UInt16 = 14
    static let up: UInt16 = 126, down: UInt16 = 125, left: UInt16 = 123, right: UInt16 = 124, z: UInt16 = 6, y: UInt16 = 16
    static let tab: UInt16 = 48, comma: UInt16 = 43, period: UInt16 = 47, r: UInt16 = 15, c: UInt16 = 8
    static let f1: UInt16 = 122, f2: UInt16 = 120, v: UInt16 = 9, n: UInt16 = 45, i: UInt16 = 34, j: UInt16 = 38, k: UInt16 = 40, l: UInt16 = 37, o: UInt16 = 31
    static let g: UInt16 = 5, m: UInt16 = 46
    static let escape: UInt16 = 53, space: UInt16 = 49, enter: UInt16 = 36, t: UInt16 = 17, delete: UInt16 = 51, u: UInt16 = 32
    /// The digits fire single weapons and switch the special equipment.
    static let one: UInt16 = 18, two: UInt16 = 19, three: UInt16 = 20, four: UInt16 = 21, five: UInt16 = 23
    static let six: UInt16 = 22, seven: UInt16 = 26, eight: UInt16 = 28
    static let pad2: UInt16 = 84, pad4: UInt16 = 86, pad6: UInt16 = 88, pad8: UInt16 = 91
    /// The key below Escape. It has one number on keyboards with a key between the left Shift and Y or Z and another on those without.
    static let corner: UInt16 = 50, cornerISO: UInt16 = 10

    /// Keys that end a scene or close the notepad as long as one of them is shown. Escape opens the pad otherwise.
    static let goOn: Set<UInt16> = [space, enter, escape]

    /// The keys of the Escape pad (0x496e10): Tab and the arrows down and up go from line to line, Space and the arrows
    /// right and left change a value, Return clicks, Escape goes back a page. Which of the game's codes 0xc6 to 0xc9 is
    /// which arrow was not followed; this order is the likely one.
    static let pad: [UInt16: EscapePad.Key] = [
        tab: .next, down: .next, up: .previous, space: .more, right: .more, left: .less, enter: .enter, 76: .enter, escape: .escape,
    ]

    /// For launch arguments.
    static let names: [String: UInt16] = [
        "w": w, "a": a, "s": s, "d": d, "q": q, "e": e, "up": up, "down": down, "left": left, "right": right, "z": z, "y": y,
        "tab": tab, "comma": comma, "period": period, "r": r, "c": c, "f1": f1, "f2": f2, "v": v, "n": n, "escape": escape, "i": i, "j": j, "k": k, "l": l, "mirror": corner,
        "o": o, "g": g, "m": m, "space": space, "enter": enter, "t": t, "delete": delete, "u": u,
        "1": one, "2": two, "3": three, "4": four, "5": five, "6": six, "7": seven, "8": eight,
        "pad2": pad2, "pad4": pad4, "pad6": pad6, "pad8": pad8,
    ]

    /// The place of a key. Y and Z follow the letter, because German keyboards have them the other way round.
    static func place(_ event: NSEvent) -> UInt16 {
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z": z
        case "y": y
        default: event.keyCode
        }
    }
}

/// The game's keys: the actions' keys as the key map gives them (`KeyMap`, Claude/Docs/CONTROLS.md), and the keys the
/// original keeps in `gamekey.map`, which no page changes: F1 and F2 the views inside and outside, the key below Escape
/// the mirror. Delete back to the start is this version's own, and so are W A S D to drive and U I O K to look around
/// (`extras`).
struct Keyboard {
    /// The Mac's keys of each action, by the action's name in lower case.
    private let keys: [String: Set<UInt16>]
    /// Keys that act once, when they go down.
    let commands: [UInt16: Player.Command]
    /// Keys that act for as long as they are down.
    let held: Set<UInt16>
    let map: KeyMap

    init(_ map: KeyMap) {
        self.map = map
        var keys: [String: Set<UInt16>] = [:]
        for action in KeyMap.actions {
            if let name = map[action], let codes = KeyMap.macKeys[name] { keys[action.lowercased()] = Set(codes) }
        }
        // An extra key works as long as the key map gives it no action that this version carries out: by keyboard.map W
        // is the weapons camera and S the ignition, which do nothing yet, so they drive; given Fire on the page, W fires.
        let acting = Set((Keyboard.once.map(\.0) + Keyboard.whileDown).flatMap { keys[$0] ?? [] })
        for (code, action) in Keyboard.extras where !acting.contains(code) { keys[action, default: []].insert(code) }
        self.keys = keys
        var commands: [UInt16: Player.Command] = [
            Key.delete: .backToStart, Key.f1: .inside, Key.f2: .outside, Key.corner: .mirror, Key.cornerISO: .mirror,
        ]
        for (action, command) in Keyboard.once {
            for code in keys[action] ?? [] { commands[code] = command }
        }
        self.commands = commands
        held = Set(Keyboard.whileDown.flatMap { keys[$0] ?? [] })
    }

    /// This version's own keys besides the key map: W A S D drive, U I O K look left, to the rear, right and at the dash.
    static let extras: [(UInt16, String)] = [
        (Key.w, "throttle_up"), (Key.s, "throttle_down"), (Key.a, "steer_left"), (Key.d, "steer_right"),
        (Key.u, "pilot_glance_left"), (Key.i, "pilot_glance_up"), (Key.o, "pilot_glance_right"), (Key.k, "pilot_glance_down"),
    ]

    /// What the actions do here. Toggle Weapon Cam, Ignition, Binoculars, Headlights and Look at Target are kept but do
    /// nothing yet.
    static let once: [(String, Player.Command)] = [
        ("reverse_direction", .reverse), ("shift_down", .shiftDown), ("shift_up", .shiftUp), ("toggle_cmbt_view", .changeView),
        ("poetry", .poem), ("show_notepad", .notepad), ("show_map", .map), ("weapon_cycle", .nextWeapon), ("weapon_link", .linkWeapons),
        ("target_nearest_enemy", .targetNearest), ("next_target", .targetNext), ("frontal_target", .targetAhead),
        ("reset_target", .dropTarget), ("radar_range_toggle", .radarRange), ("special1", .special(0)), ("special2", .special(1)),
        ("special3", .special(2)),
    ]
    static let whileDown = [
        "throttle_up", "throttle_down", "steer_left", "steer_right", "e_brake", "honk_horn", "weapon_fire", "hardpoint1_fire",
        "hardpoint2_fire", "hardpoint3_fire", "hardpoint4_fire", "hardpoint5_fire", "pilot_glance_down", "pilot_glance_left",
        "pilot_glance_right", "pilot_glance_up",
    ]

    /// Shift and Control, as they are held.
    struct Holding {
        var shift = false, control = false
    }

    /// Whether an action acts: its key is down and, unless it is a glance, neither Shift nor Control is (the lines
    /// "- Keyboard Shift" and "- Keyboard Control" of input.map), except the one that is its own key.
    func isOn(_ action: String, _ pressed: Set<UInt16>, _ holding: Holding) -> Bool {
        guard let codes = keys[action], !codes.isDisjoint(with: pressed) else { return false }
        return !isHeldBack(action, holding)
    }

    func isHeldBack(_ action: String, _ holding: Holding) -> Bool {
        guard KeyMap.isHeldBack(action) else { return false }
        let key = map[action]
        return (holding.shift && key != "Shift") || (holding.control && key != "Control")
    }

    /// The command of a key that went down, unless Shift or Control hold it back.
    func command(_ code: UInt16, _ holding: Holding) -> Player.Command? {
        guard let command = commands[code] else { return nil }
        if let (action, _) = Keyboard.once.first(where: { $0.1 == command && keys[$0.0]?.contains(code) == true }), isHeldBack(action, holding) { return nil }
        return command
    }

    func driving(_ pressed: Set<UInt16>, _ holding: Holding = Holding()) -> KeyboardDriver.Keys {
        var keys = KeyboardDriver.Keys()
        keys.up = isOn("throttle_up", pressed, holding)
        keys.down = isOn("throttle_down", pressed, holding)
        keys.left = isOn("steer_left", pressed, holding)
        keys.right = isOn("steer_right", pressed, holding)
        keys.handbrake = isOn("e_brake", pressed, holding)
        return keys
    }

    /// The trigger, and one for each line of the dashboard.
    func firing(_ pressed: Set<UInt16>, _ holding: Holding = Holding()) -> Player.Triggers {
        let rows = (1...5).reduce(UInt8(0)) { $0 | (isOn("hardpoint\($1)_fire", pressed, holding) ? 1 << UInt8($1 - 1) : 0) }
        return Player.Triggers(fire: isOn("weapon_fire", pressed, holding), rows: rows, horn: isOn("honk_horn", pressed, holding))
    }

    /// Look at Dash, Left, Right and Rear.
    func looking(_ pressed: Set<UInt16>, _ holding: Holding = Holding()) -> DriversView.Glance {
        DriversView.Glance(left: isOn("pilot_glance_left", pressed, holding), right: isOn("pilot_glance_right", pressed, holding),
                           back: isOn("pilot_glance_up", pressed, holding), down: isOn("pilot_glance_down", pressed, holding))
    }

    /// For the list of controls: the page's title and the key of each action shown.
    var list: [(title: String, key: String)] {
        KeyMap.columns.joined().map { (KeyMap.titles[$0], map[KeyMap.actions[$0]] ?? KeyMap.none) }
    }
}
