/// The pad that Escape opens during a mission (i76.exe 0x495070). The game stands still under it. Its pages are pictures of
/// 296 x 425 in 6escape.pak; the lines are written over them, the selected one on a grey box (0x496870).
///
/// Each line acts as the original's item records (0x3c bytes) do: a click or Return sends it message 4, a value that
/// changes message 7, Done message 8 to all lines of the page and Cancel message 9 (0x4972d0, 0x496e10, 0x4979a0,
/// 0x497a30). When a page opens its lines take their values from the game (message 6, 0x4956e0).
public struct EscapePad: Sendable {
    public enum Page: Sendable, Hashable {
        /// Abort Mission, Play Options, Graphic Detail, Audio Control, Exit (0x4fc0a0).
        case main
        /// Replay, Reconfigure, Abort Mission, Exit Game, Cancel (0x4fc440).
        case abort
        /// "Are you gonna leave me, Sweetheart?" (0x4fcec0).
        case leave(Leaving)
        /// The Play Options as the shell has them (0x4fc6f8).
        case playOptions
        /// What Done on the Play Options says when a cheat is on (0x4fd018). Escape does not close it.
        case cheater
        /// Screen resolution to rear mirror, and Reset (0x4fc7b0).
        case graphics
        /// The levels of music, effects and voices, and the number of channels (0x4fcbd0).
        case audio

        /// The picture of 640 x 480 and up, in 6escape.pak; 3escape.pak has those for 320 x 200.
        public var picture: String {
            switch self {
            case .main: "6mainmn1"
            case .abort: "6abrtms1"
            case .leave: "6extgme1"
            case .playOptions, .cheater: "6plyopt1"
            case .graphics: "6grxdet1"
            case .audio: "6audcon1"
            }
        }

        var parent: Page? {
            switch self {
            case .main, .cheater: nil
            case .abort, .playOptions, .graphics, .audio: .main
            case .leave: .abort
            }
        }
    }

    /// Which way Yes leaves.
    public enum Leaving: Sendable, Hashable {
        /// The mission is given up; the main loop takes 2 (0x496830).
        case mission
        /// The game ends; the main loop takes 0x0a (0x496810).
        case game
    }

    /// The low ten bits of an item's flags; they choose its font and how it is drawn (0x496ab0).
    public enum Kind: Sendable {
        /// 0x200: a line that does something when clicked, Lee 18.
        case action
        /// 2 and 4: Done, Cancel, Exit and Reset at the foot of the page, Arial Bold 14.
        case button
        /// 0x40: a line with a box in front that an x marks.
        case tick
        /// 8: a line whose value is written in the column at its right. 0x80 and 0x100, the levels, are drawn the same way and
        /// with the same font; their marks are `Line.marks`.
        case choice
        /// 0x10: words only.
        case text
    }

    public struct Line: Sendable, Equatable {
        public let kind: Kind
        public let text: String
        /// Its place in the table at 0x4fb130.
        public let slot: Int
        /// How many values it goes through; 0 for lines without values.
        public let count: Int
        public internal(set) var value = 0
        /// What is written in the column at the right of the line: the value's name, or the price of a line of the first page.
        public let values: [String]
        let action: Action
        /// The lowest value (flag 0x1000).
        var minimum = 0
        /// Goes no further than its first and last value instead of round (the levels without flag 0x2000).
        var stops = false
        /// One x for each step of the value, under the line; a click on one of them sets the value (flag 0x80, 0x496d2d).
        public internal(set) var marks = false

        /// Lines without a reaction are passed over by the keys (0x496f25).
        var isActive: Bool { action != .none }
    }

    enum Action: Sendable, Equatable {
        case none, open(Page), cancel, done, replay, reconfigure, leave(Leaving), yes(Leaving), no
        case tick(PlayOptions.Switches), difficulty, cheater, swinger
        case setting(Settings.Item), resolution, reset
    }

    public enum Outcome: Sendable, Equatable {
        /// The pad is closed and the mission goes on.
        case resume
        /// The mission begins again (0x495a50, the main loop's 7).
        case replay
        /// Back to the screens between the missions, before this mission (0x495af0, the main loop's 8, the shell's 0xc01e).
        case reconfigure
        /// The mission is given up for the main menu; the trip waits before it (the main loop's 2, the shell's 0xc00e).
        case abortMission
        /// The game ends (the main loop's 0x0a).
        case exitGame
        /// A level was changed: a sound is played at it (0x423540, 0x4235a0). The pad stays open.
        case hear(String, Settings.Item)
    }

    /// The keys of the pad (0x496e10). Escape goes back a page, Return clicks the line or, on a line with values, Done.
    public enum Key: Sendable {
        case next, previous, more, less, enter, escape
    }

    public static let width = 296, height = 425
    /// The pad's place in the game's picture of 640 x 480: in the middle (0x496870).
    public static let origin = (x: (640 - width) / 2, y: (480 - height) / 2)

    /// A rectangle of the table at 0x4fb130, left and top inside, right and bottom outside.
    public struct Box: Sendable, Equatable {
        public let left, top, right, bottom: Int
        public init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) { (left, top, right, bottom) = (x, y, x + width, y + height) }
        /// A click counts on all four edges (0x4973e0).
        public func takes(_ x: Int, _ y: Int) -> Bool { x >= left && x <= right && y >= top && y <= bottom }
        public var isEmpty: Bool { right <= left || bottom <= top }
    }

    /// The two rectangles of a slot for 640 x 480 and up (0x4fb130, made into corners by 0x4953e0): the line, and where
    /// its value or its box lies.
    public static func boxes(_ slot: Int) -> (line: Box, value: Box) {
        switch slot {
        case 0: (Box(40, 25, 225, 30), Box(0, 0, 0, 0))
        case 1...14: (Box(21, 84 + 23 * (slot - 1), 275, 24), Box(226, 84 + 23 * (slot - 1), 75, 24))
        case 15: (Box(158, 407, 60, 19), Box(0, 0, 0, 0))
        case 16: (Box(229, 407, 60, 19), Box(0, 0, 0, 0))
        case 17: (Box(87, 407, 60, 19), Box(0, 0, 0, 0))
        case 18...23: (Box(21, 84 + 46 * (slot - 18), 275, 24), Box(2, 84 + 46 * (slot - 18), 30, 30))
        case 24: (Box(21, 360, 275, 24), Box(226, 360, 75, 24))
        case 25: (Box(52, 377, 108, 19), Box(34, 377, 30, 30))
        case 26: (Box(178, 377, 108, 19), Box(160, 377, 30, 30))
        case 27: (Box(40, 245, 40, 24), Box(0, 0, 0, 0))
        case 28: (Box(130, 245, 50, 24), Box(0, 0, 0, 0))
        case 29: (Box(222, 245, 40, 24), Box(0, 0, 0, 0))
        case 30...46: (Box(21, 84 + 18 * (slot - 30), 204, 19), Box(0, 0, 0, 0))
        case 47: (Box(21, 107, 275, 240), Box(0, 0, 0, 0))
        case 48: (Box(130, 383, 34, 24), Box(0, 0, 0, 0))
        case 49: (Box(40, 383, 34, 24), Box(0, 0, 0, 0))
        case 50: (Box(222, 383, 34, 24), Box(0, 0, 0, 0))
        default: (Box(0, 0, 0, 0), Box(0, 0, 0, 0))
        }
    }

    /// These are written in the middle of their line (0x496b9a).
    public static func isCentred(_ slot: Int) -> Bool { [15, 16, 17, 27, 29].contains(slot) }

    /// The words of the pages as 0x497b20 fills them in.
    public static let cheaterText = "You have chosen an option that would make you a cheater. Cheaters aren't allowed to advance."
    public static let difficulties = ["Wimp", "Champ", "Badass"]

    /// Where the x of a level's first mark lies, from the top left of the line, and how far apart they are: 13 x 16 each
    /// in a square of 17 (0x496d4a, 0x497435). At 320 x 200 they are closer, which this version does not draw.
    public static let marksFrom = (x: 5, y: 28), markStep = 17

    public private(set) var page: Page = .main
    public private(set) var lines: [Line] = []
    /// The selected line of the page shown. Each page keeps its own while the game runs (the page header's +0x20).
    public var selected: Int { selections[page] ?? 0 }
    /// The Play Options as the pad has set them; the game follows them.
    public private(set) var options: PlayOptions
    /// Graphic Detail and Audio Control as the pad has set them. The resolution changes when the pad closes.
    public private(set) var settings: Settings
    /// The resolution that Done chose (0x5a60c0); the pad's closing switches to it (0x495183).
    public private(set) var resolution: Int
    /// The resolutions the screen offers; the line passes over the others (0x495f5e).
    public private(set) var resolutions: Set<Int>
    /// A mission of a trip, whose screens Reconfigure can go back to.
    public let isTrip: Bool
    /// As when the pad was opened (0x654ba0); Cancel on the Play Options brings them back. Done keeps the difficulty
    /// (0x495e7f), I'm a cheater all of them (0x497640).
    private var backup: PlayOptions
    /// The settings as when the pad was opened, the other part of the same copy; each line's Done keeps its own byte.
    private var settingsBackup: Settings
    private var selections: [Page: Int] = [:]
    /// The line under the mouse button.
    private var pressed: Int?

    /// Opens the first page (0x495070).
    /// - Parameter resolutions: those the screen can show, 1 to 7 of `Settings.resolutions`.
    public init(options: PlayOptions, settings: Settings = Settings(), isTrip: Bool, resolutions: Set<Int> = Set(1...7)) {
        self.options = options
        backup = options
        self.settings = settings
        settingsBackup = settings
        resolution = settings[.resolution]
        self.resolutions = resolutions
        self.isTrip = isTrip
        _ = go(to: .main)
    }

    /// The pad is opened again: the first page, the options as the game has them now. Each page keeps its selected line.
    public mutating func reopen(options: PlayOptions, settings: Settings, resolutions: Set<Int>? = nil) {
        if let resolutions { self.resolutions = resolutions }
        self.options = options
        backup = options
        self.settings = settings
        settingsBackup = settings
        resolution = settings[.resolution]
        pressed = nil
        _ = go(to: .main)
    }

    // MARK: Mouse

    /// The left button goes down at a point of the pad: the line there is selected (0x4972d0, WM_LBUTTONDOWN). On a
    /// level's mark the value is set to it at once (0x49761f).
    public mutating func press(x: Int, y: Int) {
        guard let (i, mark) = line(at: x, y) else { return pressed = nil }
        pressed = i
        selections[page] = i
        if let mark { lines[i].value = mark + 1 }
    }

    /// The button comes up: if it is still over the line it went down on, the line acts (WM_LBUTTONUP).
    public mutating func release(x: Int, y: Int) -> Outcome? {
        defer { pressed = nil }
        guard let pressed, let (i, mark) = line(at: x, y), i == pressed else { return nil }
        let line = lines[i]
        if line.kind == .action || line.kind == .button { return send(4, to: i) }
        // The resolution goes on to the next the screen offers (flag 0x800, message 2).
        if line.action == .resolution {
            step(i, by: 1)
            return send(7, to: i)
        }
        if let mark {
            // Up on another mark than the one it went down on does nothing (0x497552).
            return mark + 1 == line.value ? send(7, to: i) : nil
        }
        change(i, by: 1)
        return send(7, to: i)
    }

    /// The first line with a reaction that has the point in either of its rectangles; words alone take no clicks
    /// (0x4973d5). Below a level, the mark under the point (0x49740e).
    private func line(at x: Int, _ y: Int) -> (Int, mark: Int?)? {
        for i in lines.indices where lines[i].isActive {
            let (line, value) = EscapePad.boxes(lines[i].slot)
            if line.takes(x, y) || !value.isEmpty && value.takes(x, y) { return (i, nil) }
            guard lines[i].marks else { continue }
            for mark in 0..<max(lines[i].count - 1, 0) {
                let left = line.left + EscapePad.marksFrom.x + mark * EscapePad.markStep, top = line.top + EscapePad.marksFrom.y
                if x >= left, x <= left + EscapePad.markStep, y >= top, y <= top + EscapePad.markStep { return (i, mark) }
            }
        }
        return nil
    }

    // MARK: Keys

    public mutating func key(_ key: Key) -> Outcome? {
        let i = selected
        switch key {
        case .next, .previous:
            guard lines.contains(where: \.isActive) else { return nil }
            var j = i
            repeat {
                j = key == .next ? (j + 1) % lines.count : (j - 1 + lines.count) % lines.count
            } while !lines[j].isActive
            selections[page] = j
            return nil
        case .more, .less:
            guard lines.indices.contains(i) else { return nil }
            if lines[i].action == .resolution { step(i, by: key == .more ? 1 : -1) } else { change(i, by: key == .more ? 1 : -1) }
            return send(7, to: i)
        case .enter:
            guard lines.indices.contains(i) else { return nil }
            return lines[i].kind == .action || lines[i].kind == .button ? send(4, to: i) : done()
        case .escape:
            return page == .cheater ? nil : cancel()
        }
    }

    /// The next or the last value (0x496f83): round again at the ends, or no further for the levels that stop there.
    private mutating func change(_ i: Int, by step: Int) {
        let line = lines[i]
        guard line.count > 1 else { return lines[i].value = 0 }
        var value = line.value + step
        if value >= line.count { value = line.stops ? line.count - 1 : line.minimum }
        if value < line.minimum { value = line.stops ? line.minimum : line.count - 1 }
        lines[i].value = value
    }

    /// The same for the resolution, passing over those the screen does not offer (0x495ef4).
    private mutating func step(_ i: Int, by step: Int) {
        guard resolutions.contains(where: { (1..<lines[i].count).contains($0) }) else { return }
        repeat { change(i, by: step) } while !resolutions.contains(lines[i].value)
    }

    // MARK: Messages

    /// Nil closes the pad (0x4956e0).
    private mutating func go(to next: Page?) -> Outcome? {
        guard let next else { return .resume }
        page = next
        lines = EscapePad.lines(of: next, options: options, isTrip: isTrip)
        for i in lines.indices { _ = send(6, to: i) }
        return nil
    }

    /// Cancel and Exit, also Escape: the lines forget what was changed, then the page before (0x497a30).
    private mutating func cancel() -> Outcome? {
        for i in lines.indices where lines[i].kind != .button { _ = send(9, to: i) }
        return go(to: page.parent)
    }

    /// Done, also Return on a line with values: the lines take effect, then the page before (0x4979a0). On the Play
    /// Options a cheat brings up its own page first.
    private mutating func done() -> Outcome? {
        for i in lines.indices { _ = send(8, to: i) }
        if page == .playOptions, options.isCheating { return go(to: .cheater) }
        return go(to: page.parent)
    }

    private mutating func send(_ message: Int, to i: Int) -> Outcome? {
        let line = lines[i]
        switch (line.action, message) {
        case (.open(let next), 4): return go(to: next)
        case (.cancel, 4): return cancel()
        case (.done, 4): return done()
        case (.replay, 4): return .replay
        case (.reconfigure, 4): return .reconfigure
        case (.leave(let leaving), 4): return go(to: .leave(leaving))
        case (.yes(let leaving), 4): return leaving == .mission ? .abortMission : .exitGame
        case (.no, 4): return go(to: page.parent)

        // The boxes: their value is the game's switch; Done sets it, Cancel takes all switches back (0x495b70).
        case (.tick(let switches), 6): lines[i].value = options.has(switches) ? 1 : 0
        case (.tick(let switches), 8):
            if line.value != 0 { options.switches.insert(switches) } else { options.switches.remove(switches) }
        case (.tick, 9): options.switches = backup.switches

        // The difficulty takes effect at once (0x495e40).
        case (.difficulty, 6): lines[i].value = options.difficulty.rawValue
        case (.difficulty, 7): options.difficulty = PlayOptions.Difficulty(rawValue: line.value) ?? .champion
        case (.difficulty, 8): backup.difficulty = options.difficulty
        case (.difficulty, 9): options.difficulty = backup.difficulty

        // I'm a cheater: the switches stay, also after a Cancel (0x497640).
        case (.cheater, 4):
            backup = options
            return go(to: .main)
        // I'm a swinger is the line selected when the page opens, and goes back to the Play Options (0x497670).
        case (.swinger, 6): selections[page] = i
        case (.swinger, 4): return go(to: .playOptions)

        // The resolution waits for Done, and for the pad to close (0x495ec0).
        case (.resolution, 6): lines[i].value = resolution
        case (.resolution, 8):
            resolution = line.value
            settingsBackup[.resolution] = line.value
        case (.resolution, 9): resolution = settingsBackup[.resolution]

        // Reset: the game's defaults, the resolution of the screen kept but 640 x 480 chosen (0x497ab0). The lines show
        // them; Done keeps them and Cancel takes them back, line by line.
        case (.reset, 4):
            let inEffect = settings[.resolution]
            for (j, byte) in Settings.graphicsDefaults.enumerated() { settings[byte: j] = byte }
            resolution = settings[.resolution]
            settings[.resolution] = inEffect
            for j in lines.indices { _ = send(6, to: j) }

        case (.setting(let item), let message): return setting(item, message, i)
        default: break
        }
        return nil
    }

    /// The callbacks of the settings (0x495fd0 to 0x4967b0). Most take effect when changed and keep their value at Done;
    /// the channels wait for Done.
    private mutating func setting(_ item: Settings.Item, _ message: Int, _ i: Int) -> Outcome? {
        switch (item, message) {
        case (_, 6): lines[i].value = settings[item]
        case (.channels, 7): break
        case (_, 7):
            settings[item] = lines[i].value
            // Effects and voices are heard at their new level (0x423540, 0x4235a0).
            if item == .effects { return .hear("cammo.wav", item) }
            if item == .voices { return .hear("croger.wav", item) }
        // Done on Terrain Detail does not keep it, so a Cancel later in the same pad takes it back (0x496540).
        case (.terrainDetail, 8): break
        // Object Detail's Done and Cancel use the copy of the byte before it, 0x654b85 (0x4963ed, 0x4963db).
        case (.objectDetail, 8): settingsBackup[byte: item.rawValue - 4] = settings[byte: item.rawValue - 4]
        case (.objectDetail, 9): settings[byte: item.rawValue] = settingsBackup[byte: item.rawValue - 4]
        case (.channels, 8):
            settings[item] = lines[i].value
            settingsBackup[item] = lines[i].value
        case (_, 8): settingsBackup[item] = settings[item]
        case (_, 9): settings[item] = settingsBackup[item]
        default: break
        }
        return nil
    }

    // MARK: Pages

    /// "Off" for 0, and for 1 where 1 is the lowest (flag 0x1000 without 0x4000), else the value with two noughts
    /// (0x496cd8).
    private static func levels(_ count: Int, oneIsOff: Bool) -> [String] {
        (0..<count).map { $0 == 0 || $0 == 1 && oneIsOff ? "Off" : "\($0).00" }
    }

    static func lines(of page: Page, options: PlayOptions, isTrip: Bool) -> [Line] {
        func line(_ kind: Kind, _ text: String, _ slot: Int, _ action: Action, count: Int = 0, values: [String] = []) -> Line {
            Line(kind: kind, text: text, slot: slot, count: count, values: values, action: action)
        }
        func choice(_ text: String, _ slot: Int, _ item: Settings.Item, _ values: [String]) -> Line {
            line(.choice, text, slot, .setting(item), count: values.count, values: values)
        }
        /// Flag 0x1080: 1 to count - 1, 1 is off, stops at both ends, with marks.
        func level(_ text: String, _ slot: Int, _ item: Settings.Item, count: Int) -> Line {
            var made = line(.choice, text, slot, .setting(item), count: count, values: levels(count, oneIsOff: true))
            (made.minimum, made.stops, made.marks) = (1, true, true)
            return made
        }
        switch page {
        case .main:
            // The prices are the pad's joke; each line has one value (0x4fbdf0).
            return [line(.action, "Abort Mission", 1, .open(.abort), count: 1, values: ["$6.78"]),
                    line(.action, "Play Options", 3, .open(.playOptions), count: 1, values: ["$5.34"]),
                    line(.action, "Graphic Detail", 4, .open(.graphics), count: 1, values: ["$8.98"]),
                    line(.action, "Audio Control", 5, .open(.audio), count: 1, values: ["$9.01"]),
                    line(.button, "Exit", 16, .cancel)]
        case .abort:
            // Reconfigure only where the screens between the missions are to go back to (0x495987).
            if isTrip, !options.has(.noSalvage) {
                return [line(.action, "Replay", 1, .replay), line(.action, "Reconfigure", 3, .reconfigure), line(.action, "Abort Mission", 5, .leave(.mission)),
                        line(.action, "Exit Game", 7, .leave(.game)), line(.button, "Cancel", 16, .cancel)]
            }
            return [line(.action, "Replay", 1, .replay), line(.action, "Abort Mission", 3, .leave(.mission)), line(.action, "Exit Game", 5, .leave(.game)),
                    line(.button, "Cancel", 16, .cancel)]
        case .leave(let leaving):
            return [line(.action, "Yes", 27, .yes(leaving)), line(.text, "Are you gonna leave me, Sweetheart?", 2, .none), line(.text, "", 28, .none),
                    line(.action, "No", 29, .no)]
        case .playOptions:
            let ticks: [(String, PlayOptions.Switches)] = [("Arcade Phys.", .arcade), ("No Salv. Manag.", .noSalvage), ("Unlim. Ammo", .ammunition),
                                                           ("Unlim. Armor", .armour), ("Unlim. Chas. Rein.", .chassis), ("Unlim. Wiper Fluid", .wiperFluid)]
            return ticks.enumerated().map { line(.tick, $1.0, 18 + $0, .tick($1.1), count: 2) }
                + [line(.choice, "Difficulty Level", 24, .difficulty, count: 3, values: difficulties),
                   line(.button, "Done", 15, .done), line(.button, "Cancel", 16, .cancel)]
        case .cheater:
            return [line(.text, cheaterText, 47, .none), line(.action, "I'm a cheater", 11, .cheater), line(.action, "I'm a swinger", 13, .swinger)]
        case .graphics:
            // Flags 0x1808: 1 to 7, stepped by its own callback. 0x7100: 1 to 10 and round again, no marks, 1 is "1.00".
            var resolution = line(.choice, "Screen Resolution", 1, .resolution, count: 8, values: Settings.resolutions.map(\.name))
            resolution.minimum = 1
            var brightness = line(.choice, "Monitor Brightness", 2, .setting(.brightness), count: 11, values: levels(11, oneIsOff: false))
            brightness.minimum = 1
            let offOn = ["Off", "On"], lowHigh = ["Low", "High"], offLowHigh = ["Off", "Low", "High"]
            return [resolution, brightness,
                    choice("Visibility Range", 4, .visibility, ["Near", "Med.", "Far"]),
                    choice("Clouds", 5, .clouds, offOn),
                    choice("Horizon Textures", 6, .horizon, offOn),
                    choice("Terrain Textures", 7, .terrainTextures, offOn),
                    choice("Terrain Resolution", 8, .terrainResolution, ["Low", "Med.", "High"]),
                    choice("Terrain Detail", 10, .terrainDetail, lowHigh),
                    choice("Object Detail", 11, .objectDetail, lowHigh),
                    choice("Shadow Detail", 12, .shadows, offLowHigh),
                    choice("Ext. Instrum. Disp.", 13, .outsideInstruments, offOn),
                    choice("Rear Mirror", 14, .mirror, offLowHigh),
                    line(.button, "Reset", 17, .reset),
                    line(.button, "Done", 15, .done), line(.button, "Cancel", 16, .cancel)]
        case .audio:
            return [level("Music Level", 2, .music, count: 11), level("SFX Level", 5, .effects, count: 11), level("Voice Level", 8, .voices, count: 11),
                    level("Number Of Channels", 11, .channels, count: 9),
                    line(.button, "Done", 15, .done), line(.button, "Cancel", 16, .cancel)]
        }
    }
}
