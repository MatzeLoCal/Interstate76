/// The keys of the game's actions as the original's `input.map` gives them, read and written as `i76shell.dll` reads
/// (0x1000f390) and writes it (0x1000fd30). Control Configuration on the Options pad changes them (`ControlPage`), the
/// game acts on them. The rules are in Claude/Docs/CONTROLS.md.
public struct KeyMap: Sendable, Equatable {
    /// The shell's 40 actions in its order (0x100450a8, 0x58 bytes each: device, its name, the key's name, the box on
    /// the page). 0 and 3 are the joystick's throttle and steering axes, which the page does not show.
    public static let actions = [
        "throttle", "throttle_up", "throttle_down", "steer", "steer_left", "steer_right", "shift_down", "shift_up",
        "frontal_target", "NEXT_TARGET", "TARGET_NEAREST_ENEMY", "RESET_TARGET", "RADAR_RANGE_TOGGLE", "RADAR_CAMERA_TOGGLE",
        "start_engine", "SHOW_MAP", "SHOW_NOTEPAD", "TOGGLE_BINOCULARS", "HONK_HORN", "e_brake", "toggle_lights",
        "pilot_glance_down", "pilot_glance_left", "pilot_glance_right", "pilot_glance_up", "pilot_glance_target",
        "weapon_fire", "weapon_cycle", "weapon_link", "hardpoint1_fire", "hardpoint2_fire", "hardpoint3_fire", "hardpoint4_fire",
        "hardpoint5_fire", "special1", "special2", "special3", "POETRY", "toggle_cmbt_view", "reverse_direction",
    ]
    /// What the page's picture prints beside each action (file entry 15).
    public static let titles = [
        "", "Accelerate", "Brake", "", "Steer Left", "Steer Right", "Trans. Shift Left", "Trans. Shift Right",
        "Target Front Enemy", "Target Next Enemy", "Target Nearest Enemy", "Cancel Target", "Radar Zoom", "Toggle Weapon Cam",
        "Ignition", "Map", "Notepad", "Binoculars", "Horn", "Emergency Brake", "Headlights",
        "Look at Dash", "Look Left", "Look Right", "Look Rear", "Look at Target",
        "Fire", "Cycle Weapon", "Link Like Weapon", "Fire Hardpoint 1", "Fire Hardpoint 2", "Fire Hardpoint 3", "Fire Hardpoint 4",
        "Fire Hardpoint 5", "Use Special 1", "Use Special 2", "Use Special 3", "Poem", "Quick View Toggle", "Toggle Reverse",
    ]
    /// The page's two columns: 1, 2 and 4 to 20 on the left, 21 to 39 on the right (0x1000ef57).
    public static let columns = [[1, 2] + Array(4...20), Array(21...39)]
    /// Each glance is written three times, also for the cameras outside the car (0x1000fd30). The glances are the only
    /// actions written without "- Keyboard Shift" and "- Keyboard Control": they also act while those are held.
    static let glances = [
        "pilot_glance_down": ["track_pitch_minus", "overview_z_minus"], "pilot_glance_left": ["track_yaw_minus", "overview_x_minus"],
        "pilot_glance_right": ["track_yaw_plus", "overview_x_plus"], "pilot_glance_up": ["track_pitch_plus", "overview_z_plus"],
    ]
    /// What the page shows for an action without a key (0x10046268).
    public static let none = "-----"

    /// The key of each action, by the action's name in lower case.
    public private(set) var keys: [String: String] = [:]

    public init() {}

    /// Reads a file like `input.map` or `keyboard.map`: blocks `name {` to `}`, in them `+ keyboard Key` (the key) and
    /// `- keyboard Shift` (held back while Shift is down); `#` starts a remark. Blocks of actions the page does not
    /// have, and other devices than the keyboard, are passed over. The shell reads one word for a key; this version reads
    /// the rest of the line, so that "Keypad Enter", which the shell itself writes, comes back whole.
    public init(map text: String) {
        var action: String?
        // The game's files end their lines with CR LF, which Swift counts as one character.
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = words.first else { continue }
            if words.last == "{" || first.hasSuffix("{") {
                let name = first.hasSuffix("{") ? String(first.dropLast()) : first
                action = KeyMap.actions.contains { $0.lowercased() == name.lowercased() } ? name.lowercased() : nil
            } else if first == "}" {
                action = nil
            } else if let action, first == "+", words.count > 2, words[1].lowercased() == "keyboard" {
                keys[action] = words[2...].joined(separator: " ")
            }
        }
    }

    /// The key of an action, nil if it has none.
    public subscript(action: String) -> String? { keys[action.lowercased()] }

    /// Gives an action a key; an action that had the key loses it (0x100107b9).
    public mutating func set(_ key: String, for action: String) {
        for (other, its) in keys where its == key { keys[other] = nil }
        keys[action.lowercased()] = key
    }

    /// As the shell writes `input.map` (0x1000fd30): the actions in their order, each with its key and the keys that
    /// hold it back; actions without a key are left out. The shell adds its file `input.def` after them, the keys of the
    /// cameras outside the car, which this version does not have.
    public var map: String {
        var text = "# Interstate '76 Input mapping file\n"
        for action in KeyMap.actions {
            guard let key = self[action] else { continue }
            let name = action.lowercased()
            text += "\(action) {\n   + \(KeyMap.padded("keyboard")) \(key)\n"
            if let cameras = KeyMap.glances[name] {
                text += "}\n"
                for camera in cameras { text += "\(camera) {\n   + \(KeyMap.padded("keyboard")) \(key)\n}\n" }
                continue
            }
            if key != "Shift" { text += "\t- Keyboard\tShift\n" }
            if key != "Control" { text += "\t- Keyboard\tControl\n" }
            text += "}\n"
        }
        return text
    }

    /// `%-10s`.
    private static func padded(_ word: String) -> String { word + String(repeating: " ", count: max(10 - word.count, 0)) }

    /// Whether Shift and Control hold an action back while they are down.
    public static func isHeldBack(_ action: String) -> Bool { glances[action.lowercased()] == nil }

    /// The original's `keyboard.map`, for when it cannot be read.
    public static let standard: KeyMap = {
        var controls = KeyMap()
        let keys = [
            "throttle_up": "UpArrow", "throttle_down": "DownArrow", "steer_left": "LeftArrow", "steer_right": "RightArrow",
            "shift_down": "Comma", "shift_up": "Period", "frontal_target": "Q", "next_target": "E", "target_nearest_enemy": "T",
            "reset_target": "Y", "radar_range_toggle": "R", "radar_camera_toggle": "W", "start_engine": "S", "show_map": "M",
            "show_notepad": "N", "toggle_binoculars": "B", "honk_horn": "G", "e_brake": "Z", "toggle_lights": "H",
            "pilot_glance_down": "GreyUpArrow", "pilot_glance_left": "GreyLeftArrow", "pilot_glance_right": "GreyRightArrow",
            "pilot_glance_up": "GreyDownArrow", "pilot_glance_target": "Insert", "weapon_fire": "Space", "weapon_cycle": "Enter",
            "weapon_link": "L", "hardpoint1_fire": "One", "hardpoint2_fire": "Two", "hardpoint3_fire": "Three",
            "hardpoint4_fire": "Four", "hardpoint5_fire": "Five", "special1": "Six", "special2": "Seven", "special3": "Eight",
            "poetry": "C", "toggle_cmbt_view": "V", "reverse_direction": "Tab",
        ]
        for (action, key) in keys { controls.keys[action] = key }
        return controls
    }()

    // MARK: Keys

    /// The keyboard's inputs as the shell names them, by scan code - 1 (the table at 0x10049440). The page offers those
    /// without a star; a key with a star that is pressed at "Press any key" is not taken (0x100107ae).
    public static let names = [
        "*Esc", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Zero", "Minus", "Equal", "*Backspace",
        "Tab", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "LeftBracket", "RightBracket", "Enter", "*LeftControl",
        "A", "S", "D", "F", "G", "H", "J", "K", "L", "Semicolon", "*Quote", "*BackQuote", "*LeftShift", "BackSlash",
        "Z", "X", "C", "V", "B", "N", "M", "Comma", "Period", "Slash", "*RightShift", "GreyStar", "", "Space", "CAPSLock",
        "*F1", "*F2", "*F3", "*F4", "*F5", "*F6", "*F7", "*F8", "*F9", "*F10", "NUMLock", "ScrollLock",
        "Home", "UpArrow", "PageUp", "GreyMinus", "LeftArrow", "Keypad5", "RightArrow", "GreyPlus", "End", "DownArrow",
        "PageDown", "Insert", "Delete", "*SYSREQ", "Keypad Enter", "*LeftBackSlash", "*F11", "*F12", "GreySlash", "*PA1",
        "*F13", "*F14", "*F15", "GreyHome", "GreyUpArrow", "*GreyPageUp", "GreyLeftArrow", "GreyRightArrow", "GreyEnd",
        "GreyDownArrow", "*GreyPageDown", "GreyInsert", "GreyDelete", "*F21", "*F22", "*F23", "*F24", "*UNNAMED_1",
        "*EraseEOF", "", "*CopyPlay", "*RightCtrl", "", "*CRSel", "", "*EXSel", "*UNAMED_2", "*Clear", "Shift", "Control", "",
    ]
    /// The keys the list of inputs offers, in its order.
    public static let offered = names.filter { !$0.isEmpty && !$0.hasPrefix("*") }

    /// Where each name is on a Mac keyboard, by the Mac's key numbers. On a PC "UpArrow" and the others without "Grey"
    /// are the number pad's arrows (scan codes without E0) and "GreyUpArrow" the arrows beside it (with E0, `i76.exe`
    /// 0x44eac7): the original drives with the number pad and looks around with the arrows. Many Macs have no number pad,
    /// so here the four arrows change places with the number pad's: the original's own `keyboard.map` drives with the
    /// arrow keys every Mac has and looks around with 8, 4, 6 and 2 of the number pad.
    public static let macKeys: [String: [UInt16]] = [
        "*Esc": [53], "One": [18], "Two": [19], "Three": [20], "Four": [21], "Five": [23], "Six": [22], "Seven": [26], "Eight": [28],
        "Nine": [25], "Zero": [29], "Minus": [27], "Equal": [24], "*Backspace": [51], "Tab": [48], "Q": [12], "W": [13], "E": [14],
        "R": [15], "T": [17], "Y": [16], "U": [32], "I": [34], "O": [31], "P": [35], "LeftBracket": [33], "RightBracket": [30],
        "Enter": [36], "*LeftControl": [59], "A": [0], "S": [1], "D": [2], "F": [3], "G": [5], "H": [4], "J": [38], "K": [40],
        "L": [37], "Semicolon": [41], "*Quote": [39], "*BackQuote": [50], "*LeftShift": [56], "BackSlash": [42], "Z": [6], "X": [7],
        "C": [8], "V": [9], "B": [11], "N": [45], "M": [46], "Comma": [43], "Period": [47], "Slash": [44], "*RightShift": [60],
        "GreyStar": [67], "Space": [49], "CAPSLock": [57], "*F1": [122], "*F2": [120], "*F3": [99], "*F4": [118], "*F5": [96],
        "*F6": [97], "*F7": [98], "*F8": [100], "*F9": [101], "*F10": [109], "NUMLock": [71], "ScrollLock": [107],
        "Home": [89], "UpArrow": [126], "PageUp": [92], "GreyMinus": [78], "LeftArrow": [123], "Keypad5": [87], "RightArrow": [124],
        "GreyPlus": [69], "End": [83], "DownArrow": [125], "PageDown": [85], "Insert": [82], "Delete": [65], "Keypad Enter": [76],
        "*F11": [103], "*F12": [111], "GreySlash": [75], "*F13": [105], "*F15": [113], "GreyHome": [115], "GreyUpArrow": [91],
        "*GreyPageUp": [116], "GreyLeftArrow": [86], "GreyRightArrow": [88], "GreyEnd": [119], "GreyDownArrow": [84],
        "*GreyPageDown": [121], "GreyInsert": [114], "GreyDelete": [117], "*RightCtrl": [62], "Shift": [56, 60], "Control": [59, 62],
    ]

    /// The name of the key with this Mac number, as "Press any key" takes it: Shift and Control are their left and right
    /// keys there, which have stars.
    public static func name(ofMacKey code: UInt16) -> String? {
        names.first { !$0.isEmpty && macKeys[$0]?.contains(code) == true }
    }
}

/// Control Configuration of the Options pad (`i76shell.dll` 0x1000eb80, its clicks 0x1000ee00): the actions' keys in
/// two columns over picture 15. A click on a key opens the list of inputs (0x100115d0), a click with the right button
/// waits for a key (0x10011710); CALIBRATE, RESTORE, DONE and CANCEL are printed in the picture.
public struct ControlPage: Sendable {
    public enum Result: Sendable, Equatable { case stays, done, cancelled, calibrate }

    /// As they are now; Done keeps them.
    public private(set) var controls: KeyMap
    /// What RESTORE brings back: the game's `keyboard.map` (0x1000eec0).
    private let standard: KeyMap
    /// The action whose list of inputs is open.
    public private(set) var choosing: Int?
    /// The first line the list shows. It opens there again (`[0x10056c24]`).
    private var top = 0
    /// The action that waits for a key.
    public private(set) var waiting: Int?
    /// The rows are as far apart as font 67 is high and 5 more (`[0x10056c00]`).
    private let step: Int
    /// The list's lines are as far apart as font 68 is high and 2 more (`[0x10056c04]`).
    private let lineStep: Int

    public init(_ controls: KeyMap, standard: KeyMap, art: MenuArt) {
        self.controls = controls
        self.standard = standard
        step = art.sizes.height + 5
        lineStep = art.hand.height + 2
    }

    // MARK: Places

    static let firstRow = 47
    /// The key's name is written at 190 or 486; a row takes clicks inside 177 to 312 or 475 to 612, 16 high, the edges
    /// not counted (0x10011ba0, 0x10011c20, 0x1000f011).
    static let keyAt = [190, 486], boxes = [(177, 312), (475, 612)]
    /// The printed words of the picture (0x10046318 and on): id 1 CALIBRATE, 2 RESTORE, 3 DONE, 0 CANCEL.
    static let calibrate = Workshop.Box(9, 147, 450, 469), restore = Workshop.Box(168, 308, 450, 469)
    static let done = Workshop.Box(330, 470, 450, 469), cancel = Workshop.Box(490, 630, 450, 469)

    /// Each shown action with where its key is written.
    func rows() -> [(action: Int, x: Int, y: Int)] {
        KeyMap.columns.enumerated().flatMap { column, actions in
            actions.enumerated().map { (action: $1, x: ControlPage.keyAt[column], y: ControlPage.firstRow + $0 * step) }
        }
    }

    func row(at x: Int, _ y: Int) -> Int? {
        for row in rows() {
            let (left, right) = ControlPage.boxes[row.x == ControlPage.keyAt[0] ? 0 : 1]
            if x > left, x < right, y > row.y, y < row.y + 16 { return row.action }
        }
        return nil
    }

    /// The list of inputs (frame 16 of entry 35, "SELECT INPUT"), in the middle of the screen (0x100115d0) with a
    /// shadow; the lines from 22, 48 within it, nine of them; the arrows, the lines and CANCEL (0x100462c8 and on).
    static let list = (x: 234, y: 123, width: 172, height: 235, lines: 9, textX: 22, textY: 48)
    static let listUp = Workshop.Box(18, 36, 12, 25), listDown = Workshop.Box(18, 36, 204, 217)
    static let listLines = Workshop.Box(16, 171, 47, 198), listCancel = Workshop.Box(88, 159, 209, 225)
    /// The device's heading, then its inputs (0x10010530); this version has the keyboard only.
    static let heading = "-- keyboard --"
    static let lines = [heading] + KeyMap.offered
    /// "Press any key or button..." on frame 17 (0x1000b550).
    static let message = (x: 179, y: 194, width: 282, height: 92, textX: 199, textY: 230, text: "Press any key or button...")

    // MARK: Mouse and keys

    public mutating func click(x: Int, y: Int) -> Result {
        if waiting != nil {
            // A mouse button is an input of the mouse, which this version does not give keys.
            waiting = nil
            return .stays
        }
        if let action = choosing { return chooseFromList(action, x - ControlPage.list.x, y - ControlPage.list.y) }
        if ControlPage.cancel.contains(x, y) { return .cancelled }
        if ControlPage.calibrate.contains(x, y) { return .calibrate }
        if ControlPage.restore.contains(x, y) {
            controls = standard
            return .stays
        }
        if ControlPage.done.contains(x, y) { return .done }
        if let action = row(at: x, y) {
            choosing = action
            top = min(top, ControlPage.lines.count - 1)
        }
        return .stays
    }

    /// The right button on a key: the page waits for the next key (0x1000f081).
    public mutating func rightClick(x: Int, y: Int) {
        guard choosing == nil, waiting == nil, let action = row(at: x, y) else { return }
        waiting = action
    }

    /// A key while the page waits, by the Mac's number: the action takes it, unless it has a star (Escape and the
    /// function keys, among others) or no name.
    public mutating func press(macKey code: UInt16) {
        guard let action = waiting else { return }
        waiting = nil
        guard let name = KeyMap.name(ofMacKey: code), !name.hasPrefix("*") else { return }
        controls.set(name, for: KeyMap.actions[action])
    }

    /// Escape closes the list or ends the waiting; on the page it is CANCEL (0x1000f054).
    public mutating func escape() -> Result {
        if choosing != nil || waiting != nil {
            choosing = nil
            waiting = nil
            return .stays
        }
        return .cancelled
    }

    /// The arrows go one line, a line that is not a heading is taken, CANCEL closes (0x100099c0).
    private mutating func chooseFromList(_ action: Int, _ x: Int, _ y: Int) -> Result {
        let count = ControlPage.lines.count, shown = ControlPage.list.lines
        if ControlPage.listUp.contains(x, y) {
            top = max(top - 1, 0)
        } else if ControlPage.listDown.contains(x, y) {
            if top + 1 + shown <= count { top += 1 }
        } else if ControlPage.listCancel.contains(x, y) {
            choosing = nil
        } else if ControlPage.listLines.contains(x, y) {
            let line = (y - ControlPage.list.textY) / lineStep + top
            guard line >= 0, line < count, ControlPage.lines[line] != ControlPage.heading else { return .stays }
            controls.set(ControlPage.lines[line], for: KeyMap.actions[action])
            choosing = nil
        }
        return .stays
    }

    /// The arrows of the list go on while the button is held, every tenth of a second (0x10009afc).
    public func repeats(x: Int, y: Int) -> Bool {
        guard choosing != nil else { return false }
        let x = x - ControlPage.list.x, y = y - ControlPage.list.y
        return ControlPage.listUp.contains(x, y) || ControlPage.listDown.contains(x, y)
    }

    // MARK: Drawing

    public func draw(art: MenuArt) -> ShellCanvas {
        var canvas = ShellCanvas(art.controls)
        // In the font's own black (0x10011ba0).
        for row in rows() { canvas.write(controls[KeyMap.actions[row.action]] ?? KeyMap.none, font: art.sizes, x: row.x, y: row.y) }
        if choosing != nil, art.dialogs.indices.contains(16) {
            let list = ControlPage.list
            canvas.shade(x: list.x, y: list.y, width: list.width, height: list.height)
            canvas.draw(art.dialogs[art.inputs], x: list.x, y: list.y)
            let lines = ControlPage.lines
            for k in 0..<list.lines where top + k < lines.count {
                canvas.write(lines[top + k], font: art.hand, x: list.x + list.textX, y: list.y + list.textY + k * lineStep)
            }
        }
        if waiting != nil, art.dialogs.indices.contains(17) {
            let box = ControlPage.message
            canvas.shade(x: box.x, y: box.y, width: box.width, height: box.height)
            canvas.draw(art.dialogs[art.pressAnyKey], x: box.x, y: box.y)
            canvas.write(box.text, font: art.hand, x: box.textX, y: box.textY)
        }
        return canvas
    }
}

/// The credits (`i76shell.dll` 0x10007930): the lines of entry 82 rise from the bottom of the black picture 12, one place
/// every 30 ms (0x10007c70), each in the middle as wide as font 69 measures it, written in font 65, as far apart as
/// that is high and 2 more. A line is let go once it is that far above the top; when none is left the page closes.
/// A click or Escape closes it at once.
public struct CreditRoll: Sendable {
    let lines: [String]
    let step: Int
    /// Places risen so far.
    public private(set) var risen = 0
    private var seconds = 0.0

    public init(art: MenuArt) {
        // Byte for byte, as the fonts have them (ShellFont.codes); the text ends at its first 0.
        let bytes = art.creditText.prefix { $0 != 0 }
        lines = bytes.split(separator: 0x0a, omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0.filter { $0 != 0x0d }.map { Unicode.Scalar($0) })) }
        step = art.lettering.height + 2
    }

    /// Whether every line has gone over the top.
    public var isOver: Bool { 480 + (lines.count - 1) * step - risen < -step }

    /// Time goes on.
    public mutating func advance(_ seconds: Double) {
        self.seconds += seconds
        risen = Int(self.seconds / 0.030)
    }

    public func draw(art: MenuArt) -> ShellCanvas {
        var canvas = ShellCanvas(art.credits)
        for (i, line) in lines.enumerated() where !line.isEmpty {
            let y = 480 + i * step - risen, x = 320 - art.pen.width(line) / 2
            guard y <= 480, y >= -step, x >= 0 else { continue }
            canvas.write(line, font: art.lettering, x: x, y: y)
        }
        return canvas
    }
}
