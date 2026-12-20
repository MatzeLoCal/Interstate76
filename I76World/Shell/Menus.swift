import I76Formats

/// What the original's menus are drawn from, read from DATABASE.MW2 once. The numbers are the file's, from 0.
public struct MenuArt: Sendable {
    /// The logo on black under the main menu (25).
    public let logo: ShellPicture
    /// The pages of Joe's Fish Shack pad: Options Menu (5), Audio Control (6), Exit Game (7), Graphic Detail (8), Play
    /// Options (9), Save Bookmark (10), Load Bookmark (11), Control Configuration (15); the black under the credits (12).
    public let options: ShellPicture
    public let audioControl: ShellPicture
    public let graphicDetail: ShellPicture
    public let playOptions: ShellPicture
    public let exitGame: ShellPicture
    public let saveBookmark: ShellPicture
    public let loadBookmark: ShellPicture
    public let controls: ShellPicture
    public let credits: ShellPicture
    /// The credits' lines (82).
    public let creditText: [UInt8]
    /// The words of the main menu, each grey and lit, and the lines that tell what they do (61).
    public let words: [ShellDrawing]
    /// Tad's card for the question, the list of inputs and "Press any key" (35).
    public let dialogs: [ShellDrawing]
    /// The handwriting on the pad (69).
    public let pen: ShellFont
    /// The printed Done of the pad (70).
    public let print: ShellFont
    /// The lettering of the card (68).
    public let hand: ShellFont
    /// The screen resolution on Graphic Detail (67, [0x100cc524]).
    public let sizes: ShellFont
    /// The credits (65, [0x100cc528]).
    public let lettering: ShellFont
    /// The click of the main menu's words (80), a WAVE file. The database has "PIFF" where the file says "RIFF".
    public let click: [UInt8]
    /// Whose database it is. The Nitro Pack's `database.tvf` has the same pages under other numbers.
    public let edition: Edition
    /// Frames of `dialogs`: Tad's card, the list "SELECT INPUT" and "Press any key or button...". The Nitro Pack's set
    /// lacks the original's frame 6 (the repairs inventory), so these come one earlier there.
    public let card: Int, inputs: Int, pressAnyKey: Int

    /// The numbers above are those of DATABASE.MW2. Those of the Nitro Pack's `database.tvf`, as `nitshell.dll` loads
    /// them: the logo 21 (picture 0x16 at 0x10008704), the pad's pages 2 to 8 (the same pictures, Play Options redrawn),
    /// the black under the credits 9, Control Configuration 11, the dialogs 29 (0x1e, 0x10025a4c), the words 55 (0x38,
    /// 0x10025a7c), the fonts 57 to 63, the click 73 (0x4a, 0x100086c7) and the credits' text 75. The fonts, sounds and the
    /// unchanged pictures are byte for byte those of the original.
    public init(_ database: ShellDatabase, edition: Edition = .original) throws(FormatError) {
        let nitro = edition == .nitro
        self.edition = edition
        logo = try database.picture(nitro ? 21 : 25)
        options = try database.picture(nitro ? 2 : 5)
        audioControl = try database.picture(nitro ? 3 : 6)
        graphicDetail = try database.picture(nitro ? 5 : 8)
        playOptions = try database.picture(nitro ? 6 : 9)
        exitGame = try database.picture(nitro ? 4 : 7)
        saveBookmark = try database.picture(nitro ? 7 : 10)
        loadBookmark = try database.picture(nitro ? 8 : 11)
        controls = try database.picture(nitro ? 11 : 15)
        credits = try database.picture(nitro ? 9 : 12)
        creditText = try database.entry(nitro ? 75 : 82)
        words = try database.drawings(nitro ? 55 : 61)
        dialogs = try database.drawings(nitro ? 29 : 35)
        let fonts = nitro ? 57 : 64
        pen = try database.font(fonts + 5)
        print = try database.font(fonts + 6)
        hand = try database.font(fonts + 4)
        sizes = try database.font(fonts + 3)
        lettering = try database.font(fonts + 1)
        var click = try database.entry(nitro ? 73 : 80)
        if click.starts(with: Array("PIFF".utf8)) { click[0] = UInt8(ascii: "R") }
        self.click = click
        (card, inputs, pressAnyKey) = nitro ? (10, 15, 16) : (11, 16, 17)
        guard words.count > (nitro ? 49 : 46), dialogs.count > pressAnyKey else { throw .corrupt("\(edition.shellDatabase) has too few drawings for the menus") }
    }
}

/// The original's menus outside the missions, as `i76shell.dll` has them: the main menu on the logo (0x10025980), the
/// Options pad of Joe's Fish Shack (0x1000e2e0) with its pages Play Options (0x10014270), Graphic Detail (0x10011fd0),
/// Audio Control (0x1000dae0), Control Configuration (0x1000eb80, `ControlPage`), Credits (0x10007930, `CreditRoll`),
/// Exit Game (0x10011cb0), Load Bookmark (0x10012fe0) and Save Bookmark (0x100145f0). Worked with the mouse, the keyboard
/// for the name of a bookmark and for a key of Control Configuration. Claude/Docs/MENUS.md
/// tells their rules and what this version does not have yet.
public struct Menus: Sendable {
    public enum Page: Sendable, Equatable {
        case main, options, playOptions, graphicDetail, audioControl, controls, credits, exitGame, loadBookmark, saveBookmark
        /// The Nitro Pack's Scenario Driver Entry Form (`ScenarioForm`).
        case scenarioForm
    }

    /// Where the menus are open; the pad has other lines there.
    public enum Place: Sendable {
        /// At start, before a game (the pad's table 0x10044b48).
        case start
        /// Between two missions of the trip, over the Field Salvage and Build and Repair screens (0x10044780).
        case trip(Trip)
    }

    public enum Outcome: Sendable {
        /// NEW TRIP (message 0xc022).
        case newTrip
        /// TRAINING (0x10016a20, message 0xc010): the training mission with its car. The Nitro Pack's is B01 (0x1000dbe0).
        case training
        /// A driver of the Nitro Pack's SCENARIOS, counted from 0 (0x100191b0, message 0xc024), when the menus have no
        /// `scenarios` to open the form with.
        case scenario(Int)
        /// ENTER AREA on the Scenario Driver Entry Form: the mission in the car, by the file names without extension.
        case playScenario(mission: String, car: String, title: String, driver: Int)
        /// The trip of a bookmark (message 0xc01d).
        case load(Trip)
        /// Done on the pad, or a bookmark saved: back to the screens of the trip underneath.
        case back
        /// Exit on the pad between missions: the trip is left, the main menu shows.
        case leaveTrip
        /// EXIT on the main menu, or Yes to "Are you gonna leave me, Sweetheart ?".
        case quit
        /// A word or a line that leads to something this version does not have yet, by its name.
        case notHere(String)
        /// An x of SFX Level or Voice Level was clicked: the game plays this sound at the new level (0x423540, 0x4235a0).
        case hear(String, Settings.Item)
        /// Graphic Detail was left with another Screen Resolution: the window takes it, as the game's screen would.
        case resize(Int)
        /// DONE on Control Configuration: the game takes the keys, as it reads `input.map` again.
        case controls(KeyMap)
    }

    public let art: MenuArt
    private let store: TripStore
    public private(set) var page: Page
    public private(set) var place: Place
    /// Counts the clicks on the words of the main menu, which make a sound.
    public private(set) var clicks = 0
    /// Why the last bookmark could not be saved.
    public private(set) var problem: String?

    // The main menu.
    /// The words chosen, whose words show under them; only those of the last one can be clicked.
    private var chosen: [Int] = []
    private var hovered: Int?
    /// The line under the words: drawn when a word is lit, taken away when it is no longer (0x10033570).
    private var line: Int?
    private var lineSpot = Menus.lineAt
    /// The Nitro Pack's last driver can be chosen: the missions of all the others are won (0x1001c990).
    public var lastDriverIsOpen = false
    /// What the Scenario Driver Entry Form is made of, set for the Nitro Pack.
    public var scenarios: (art: ScenarioForm.Art, scenarios: Scenarios, won: Set<String>, cars: [Int: [ScenarioForm.Car]])?
    /// The form while it is open.
    public private(set) var form: ScenarioForm?

    // The bookmark pages.
    private var bookmarks: [TripStore.Bookmark] = []
    private var first = 0
    private var picked: Int?
    /// The name typed on the Save Bookmark page.
    public private(set) var name = ""
    private var asksOverwrite = false

    // Play Options.
    /// As they are now. Done and the bookmarks write them to the store.
    public private(set) var options: PlayOptions
    /// As they were when the page opened, for Cancel (0x10057dd8).
    private var optionsBefore: PlayOptions
    /// Done was clicked with a cheat on, and Tad's card asks.
    private var asksCheating = false

    // Graphic Detail and Audio Control.
    /// As they are now (the shell's 0x100477a0). Done writes them to the store.
    public private(set) var settings: Settings
    /// As they were when the page opened, for Cancel (0x10057878, 0x1005371c).
    private var settingsBefore: Settings
    /// The window's resolution, which the Screen Resolution line changes when the page is left.
    private var resolutionShown: Int
    /// The resolutions the screen has; the line passes over the others (the table at [0x100f6364], 28 bytes each).
    public let resolutions: Set<Int>
    /// How wide each value was when the page opened: a row takes clicks only over that (0x10016600 sizes a row once).
    private var valueWidths: [Int] = []

    // Control Configuration and Credits.
    /// The keys as they are. DONE writes them to the store.
    public private(set) var controls: KeyMap
    /// What RESTORE brings back.
    private let standardControls: KeyMap
    private var controlPage: ControlPage?
    private var credits: CreditRoll?

    /// - Parameters:
    ///   - options: the Play Options as they are.
    ///   - settings: Graphic Detail and Audio Control as they are.
    ///   - resolutions: those Screen Resolution offers.
    ///   - controls: the keys as they are.
    ///   - standardControls: the game's `keyboard.map`, for RESTORE.
    public init(art: MenuArt, store: TripStore, place: Place = .start, options: PlayOptions = PlayOptions(), settings: Settings = Settings(),
                resolutions: Set<Int> = Settings.offered, controls: KeyMap = .standard, standardControls: KeyMap = .standard) {
        self.art = art
        self.store = store
        self.place = place
        self.options = options
        optionsBefore = options
        self.settings = settings
        settingsBefore = settings
        resolutionShown = settings[.resolution]
        self.resolutions = resolutions
        self.controls = controls
        self.standardControls = standardControls
        page = place.isTrip ? .options : .main
    }

    // MARK: The main menu

    /// A word of the main menu (0x10026f20 makes them with 0x10033510): its frame is grey, the one before it lit. The
    /// Nitro Pack's maker (0x1000e410) lights a word with the frame after it instead (0x1000e45e).
    struct Word: Sendable {
        let name: String
        let x: Int, y: Int, width: Int, height: Int
        let frame: Int
        /// The line that tells what the word does, drawn at 130, 460.
        let line: Int?
        /// Where the Nitro Pack draws the line: each line is a widget of its own there (0x10009610).
        var lineAt: (x: Int, y: Int)? = nil

        func contains(_ px: Int, _ py: Int) -> Bool { px >= x && px < x + width && py >= y && py < y + height }
    }

    static let optionsWord = 0, autoMelee = 1, melee = 2, host = 3, instantMelee = 4, join = 5, modem = 6, ipx = 7
    static let nullModem = 8, scenario = 9, loadBookmarkWord = 10, newTrip = 11, training = 12, trip = 13, internet = 14
    static let multiMelee = 15, other = 16, exitWord = 17

    static let words: [Int: Word] = [
        optionsWord: Word(name: "OPTIONS", x: 1, y: 17, width: 140, height: 45, frame: 1, line: 42),
        exitWord: Word(name: "EXIT", x: 566, y: 17, width: 54, height: 45, frame: 31, line: 43),
        trip: Word(name: "TRIP", x: 167, y: 286, width: 100, height: 50, frame: 25, line: 34),
        melee: Word(name: "MELEE", x: 387, y: 286, width: 120, height: 50, frame: 5, line: 37),
        training: Word(name: "TRAINING", x: 74, y: 340, width: 83, height: 22, frame: 33, line: 44),
        newTrip: Word(name: "NEW TRIP", x: 150, y: 340, width: 70, height: 22, frame: 23, line: 35),
        loadBookmarkWord: Word(name: "LOAD BOOKMARK", x: 216, y: 340, width: 120, height: 22, frame: 21, line: 36),
        multiMelee: Word(name: "MULTI MELEE", x: 345, y: 340, width: 100, height: 22, frame: 29, line: 41),
        autoMelee: Word(name: "AUTO MELEE", x: 445, y: 340, width: 90, height: 22, frame: 3, line: 38),
        scenario: Word(name: "SCENARIO", x: 399, y: 368, width: 76, height: 22, frame: 19, line: 40),
        instantMelee: Word(name: "INSTANT MELEE", x: 478, y: 368, width: 106, height: 22, frame: 9, line: 39),
        host: Word(name: "HOST", x: 343, y: 368, width: 48, height: 22, frame: 7, line: nil),
        join: Word(name: "JOIN", x: 393, y: 368, width: 48, height: 22, frame: 11, line: nil),
        modem: Word(name: "MODEM", x: 248, y: 395, width: 64, height: 22, frame: 13, line: nil),
        ipx: Word(name: "IPX", x: 324, y: 395, width: 39, height: 22, frame: 15, line: nil),
        internet: Word(name: "INTERNET", x: 373, y: 395, width: 68, height: 22, frame: 27, line: nil),
        nullModem: Word(name: "NULLMODEM", x: 452, y: 395, width: 90, height: 22, frame: 17, line: nil),
        other: Word(name: "OTHER", x: 548, y: 395, width: 64, height: 22, frame: 46, line: nil),
    ]
    static let top = [optionsWord, exitWord, trip, melee]
    static let network = [modem, ipx, internet, nullModem, other]
    /// The words that a chosen word shows (0x10025b65 for TRIP and the others of the table at 0x1002655c).
    static let opens: [Int: [Int]] = [trip: [training, newTrip, loadBookmarkWord], melee: [multiMelee, autoMelee],
                                      autoMelee: [scenario, instantMelee], multiMelee: [host, join], host: network, join: network]
    static let lineAt = (x: 130, y: 460)

    /// The words of a main menu, which are on top and which a chosen word shows.
    struct Layout: Sendable {
        let words: [Int: Word]
        let top: [Int]
        let opens: [Int: [Int]]
    }

    static let original = Layout(words: words, top: top, opens: opens)

    // The Nitro Pack's main menu, made by 0x10009610 with 0x1000e410 (id, widget, x, y, set, width, height, lit frame,
    // line widget) and clicked through the table at 0x1000933c. Its numbers are the shell's ids plus 100.
    static let nOptions = 100, nMelee = 101, nScenarios = 102, nDriver = 103, nLocked = 106, nLastDriver = 107, nTraining = 108
    static let nMultiMelee = 109, nHost = 110, nJoin = 111, nInstantMelee = 112, nModem = 113, nIpx = 114, nInternet = 115
    static let nNullModem = 116, nOther = 117, nExit = 118
    static func nitro(lastDriverIsOpen: Bool) -> Layout {
        let wide = (x: 123, y: 452), narrow = (x: 185, y: 452)
        let words: [Int: Word] = [
            nOptions: Word(name: "OPTIONS", x: 1, y: 18, width: 140, height: 45, frame: 0, line: 42, lineAt: wide),
            nExit: Word(name: "EXIT", x: 566, y: 16, width: 54, height: 45, frame: 20, line: 43, lineAt: wide),
            nScenarios: Word(name: "SCENARIOS", x: 97, y: 286, width: 204, height: 50, frame: 28, line: 22, lineAt: narrow),
            nMelee: Word(name: "MELEE", x: 409, y: 286, width: 120, height: 50, frame: 2, line: 47, lineAt: narrow),
            nDriver: Word(name: "DRIVER 1", x: 58, y: 340, width: 60, height: 22, frame: 30, line: 23, lineAt: narrow),
            nDriver + 1: Word(name: "DRIVER 2", x: 126, y: 340, width: 44, height: 22, frame: 32, line: 24, lineAt: narrow),
            nDriver + 2: Word(name: "DRIVER 3", x: 176, y: 340, width: 61, height: 22, frame: 34, line: 25, lineAt: narrow),
            nLocked: Word(name: "?", x: 245, y: 340, width: 91, height: 22, frame: 36, line: 26, lineAt: narrow),
            nLastDriver: Word(name: "DRIVER 4", x: 245, y: 340, width: 91, height: 22, frame: 38, line: 27, lineAt: narrow),
            nTraining: Word(name: "TRAINING", x: 161, y: 368, width: 70, height: 22, frame: 40, line: 44, lineAt: wide),
            nMultiMelee: Word(name: "MULTI MELEE", x: 367, y: 340, width: 100, height: 22, frame: 18, line: 49, lineAt: narrow),
            nInstantMelee: Word(name: "INSTANT MELEE", x: 471, y: 340, width: 106, height: 22, frame: 6, line: 48, lineAt: narrow),
            nHost: Word(name: "HOST", x: 365, y: 368, width: 48, height: 22, frame: 4, line: nil),
            nJoin: Word(name: "JOIN", x: 415, y: 368, width: 48, height: 22, frame: 8, line: nil),
            nModem: Word(name: "MODEM", x: 270, y: 395, width: 64, height: 22, frame: 10, line: nil),
            nIpx: Word(name: "IPX", x: 345, y: 395, width: 39, height: 22, frame: 12, line: nil),
            nInternet: Word(name: "INTERNET", x: 396, y: 395, width: 68, height: 22, frame: 16, line: nil),
            nNullModem: Word(name: "NULLMODEM", x: 474, y: 395, width: 90, height: 22, frame: 14, line: nil),
            nOther: Word(name: "OTHER", x: 570, y: 395, width: 64, height: 22, frame: 45, line: nil),
        ]
        let network = [nModem, nIpx, nInternet, nNullModem, nOther]
        // A driver hides the other drivers (0x10008a65 to 0x10008b9f); "?" stands where the last driver does until the
        // missions of all the others are won.
        return Layout(words: words, top: [nOptions, nExit, nScenarios, nMelee],
                      opens: [nScenarios: [nDriver, nDriver + 1, nDriver + 2, lastDriverIsOpen ? nLastDriver : nLocked, nTraining],
                              nMelee: [nMultiMelee, nInstantMelee], nMultiMelee: [nHost, nJoin], nHost: network, nJoin: network])
    }

    var layout: Layout { art.edition == .nitro ? Menus.nitro(lastDriverIsOpen: lastDriverIsOpen) : Menus.original }

    /// The words on the screen.
    var shownWords: [Int] { layout.top + chosen.flatMap { layout.opens[$0] ?? [] } }
    /// Those that a click takes.
    var clickable: [Int] { chosen.last.flatMap { layout.opens[$0] } ?? layout.top }

    func isLit(_ id: Int) -> Bool { chosen.contains(id) || hovered == id }

    /// Where the pointer is on the 640 x 480 screen. True if the picture changed.
    public mutating func point(x: Int, y: Int) -> Bool {
        guard page == .main else { return false }
        let words = layout.words
        let now = clickable.first { words[$0]?.contains(x, y) == true }
        guard now != hovered else { return false }
        if let before = hovered, words[before]?.line != nil { line = nil }
        hovered = now
        if let now, let word = words[now], let shown = word.line { (line, lineSpot) = (shown, word.lineAt ?? Menus.lineAt) }
        return true
    }

    private mutating func clickMain(_ x: Int, _ y: Int) -> Outcome? {
        let layout = layout
        guard let id = clickable.first(where: { layout.words[$0]?.contains(x, y) == true }), let word = layout.words[id] else {
            // A click beside the words folds them all back (0x10026153).
            if !chosen.isEmpty { fold() }
            return nil
        }
        clicks += 1
        if layout.opens[id] != nil {
            chosen.append(id)
            hovered = nil
            return nil
        }
        switch id {
        case Menus.optionsWord where art.edition == .original, Menus.nOptions:
            fold()
            page = .options
        case Menus.exitWord where art.edition == .original, Menus.nExit: return .quit
        case Menus.newTrip where art.edition == .original: return .newTrip
        case Menus.training where art.edition == .original, Menus.nTraining: return .training
        case Menus.nDriver..<Menus.nLocked: return openForm(driver: id - Menus.nDriver)
        case Menus.nLastDriver: return openForm(driver: 3)
        // "?" does nothing (0x100092e6).
        case Menus.nLocked: return nil
        case Menus.loadBookmarkWord where art.edition == .original:
            fold()
            openBookmarks(.loadBookmark)
        default: return .notHere(word.name)
        }
        return nil
    }

    private mutating func fold() {
        chosen = []
        hovered = nil
        line = nil
    }

    // MARK: The pad

    /// A line of the pad: where it is written, and what it opens (0x1000e1d0 by its code).
    struct Line: Sendable {
        let text: String
        let x: Int, y: Int
        let code: Int
        /// Done is printed, 100 wide.
        var isDone = false
    }

    /// The lines of the pad at start (0x10044b48) and between missions of the trip (0x10044780).
    static func lines(_ place: Place) -> [Line] {
        let inTrip = place.isTrip
        var lines: [Line] = []
        if inTrip { lines.append(Line(text: "Play Options", x: 202, y: 119, code: 1)) }
        lines += [Line(text: "Graphic Detail", x: 202, y: 142, code: 2), Line(text: "Audio Control", x: 202, y: 165, code: 3),
                  Line(text: "Control Configuration", x: 202, y: 211, code: 4), Line(text: "Modem Setup", x: 202, y: 234, code: 11),
                  Line(text: "Load Bookmark", x: 202, y: 280, code: 5)]
        if inTrip { lines.append(Line(text: "Save Bookmark", x: 202, y: 303, code: 6)) }
        lines += [Line(text: "Credits", x: 202, y: 349, code: 10), Line(text: "Exit Interstate '76", x: 202, y: 395, code: 7)]
        if inTrip { lines.append(Line(text: "Exit", x: 202, y: 418, code: 9)) }
        lines.append(Line(text: "Done", x: 402, y: 438, code: 8, isDone: true))
        return lines
    }

    /// The pad's own blue (palette place 200), for value 1 of its handwriting (0x1000e62a).
    static let ballpoint: UInt8 = 200

    /// Where a line takes a click (0x100167a0): as wide as its words, as high as the letters.
    func box(_ line: Line) -> Workshop.Box {
        let font = line.isDone ? art.print : art.pen
        let width = line.isDone ? 100 : font.width(line.text)
        return Workshop.Box(line.x, line.x + width - 1, line.y, line.y + font.height - 1)
    }

    private mutating func clickPad(_ x: Int, _ y: Int) -> Outcome? {
        guard let line = Menus.lines(place).first(where: { box($0).contains(x, y) }) else { return nil }
        switch line.code {
        case 1: openPlayOptions()
        case 2: openGraphicDetail()
        case 3: openAudioControl()
        case 4: openControls()
        case 10: openCredits()
        case 5: openBookmarks(.loadBookmark)
        case 6: openBookmarks(.saveBookmark)
        case 7: page = .exitGame
        case 8: return done()
        case 9:
            place = .start
            page = .main
            return .leaveTrip
        default: return .notHere(line.text)
        }
        return nil
    }

    private mutating func done() -> Outcome? {
        guard place.isTrip else {
            page = .main
            return nil
        }
        return .back
    }

    // MARK: Play Options

    /// A line of the page (the table at 0x10047200): a switch with its name, or the difficulty.
    struct OptionRow: Sendable {
        let text: String
        /// Nil for the difficulty.
        let switches: PlayOptions.Switches?
    }

    static let optionRows = [
        OptionRow(text: "Arcade Phys.", switches: .arcade), OptionRow(text: "No Salv. Manag.", switches: .noSalvage),
        OptionRow(text: "Unlim. Ammo", switches: .ammunition), OptionRow(text: "Unlim. Armor", switches: .armour),
        OptionRow(text: "Unlim. Chas. Rein.", switches: .chassis), OptionRow(text: "Unlim. Wiper Fluid", switches: .wiperFluid),
        OptionRow(text: "Difficulty Level", switches: nil),
    ]
    /// The rows are 46 apart. Each takes clicks in a box at 205, one lower than its name, 12 high and 200 wide, the
    /// difficulty's 300 wide; its name is written at 222, the switch's x at 205 and the difficulty at 398, two lower.
    static let optionTop = 139, optionStep = 46, optionNameAt = 222, optionBoxAt = 205, difficultyAt = 398
    static func optionBox(_ i: Int) -> Workshop.Box {
        let y = optionTop + 1 + i * optionStep, width = optionRows[i].switches == nil ? 300 : 200
        return Workshop.Box(optionBoxAt, optionBoxAt + width - 1, y, y + 11)
    }
    static let optionWords = [Line(text: "Done", x: 350, y: 438, code: 1), Line(text: "Cancel", x: 402, y: 438, code: 2)]
    /// "You have chosen an option which will not allow you to advance in the trip. Do you wish to continue?" (0x1004750c),
    /// on Tad's card from 0x6d, 0x24, 281 wide, 15 to a line (0x10014550).
    static let cheatQuestion = "You have chosen an option which will not allow you to advance in the trip. Do you wish to continue?"

    private mutating func openPlayOptions() {
        page = .playOptions
        optionsBefore = options
        asksCheating = false
        problem = nil
    }

    /// - Returns: nil; the page only leads back to the pad.
    private mutating func clickPlayOptions(_ x: Int, _ y: Int) -> Outcome? {
        if asksCheating {
            if Workshop.no.contains(x, y) {
                asksCheating = false
            } else if Workshop.yes.contains(x, y) {
                asksCheating = false
                keepOptions()
            }
            return nil
        }
        if let i = Menus.optionRows.indices.first(where: { Menus.optionBox($0).contains(x, y) }) {
            // 0x10014240 turns a switch over; 0x10014250 goes round the difficulties.
            if let switches = Menus.optionRows[i].switches { options.switches.formSymmetricDifference(switches) } else { options.difficulty = options.difficulty.next }
        } else if let word = Menus.optionWords.first(where: { printedBox($0).contains(x, y) }) {
            if word.code == 2 {
                options = optionsBefore
                page = .options
            } else if options.isCheating {
                asksCheating = true
            } else {
                keepOptions()
            }
        }
        return nil
    }

    /// Written as the original writes I76PLYR.DEF (0x10017050), then back to the pad.
    private mutating func keepOptions() {
        do {
            try store.keep(options)
            problem = nil
        } catch { problem = "\(error)" }
        page = .options
    }

    // MARK: Graphic Detail

    /// A line of Graphic Detail (0x10011fd0 makes them): its name at 200 and its value at 397. Only the value takes
    /// clicks; a click goes round its values (0x10011f70 for two, 0x10011f90 for three).
    struct DetailRow: Sendable {
        let text: String
        let y: Int
        let item: Settings.Item
        /// Nil for the resolution and the brightness, which go their own ways.
        let values: [String]?
    }

    static let detailRows: [DetailRow] = {
        let offOn = ["Off", "On"], lowHigh = ["Low", "High"]
        return [
            DetailRow(text: "Screen Resolution", y: 118, item: .resolution, values: nil),
            DetailRow(text: "Monitor Brightness", y: 141, item: .brightness, values: nil),
            DetailRow(text: "Visibility Range", y: 187, item: .visibility, values: ["Near", "Medium", "Far"]),
            DetailRow(text: "Clouds", y: 210, item: .clouds, values: offOn),
            DetailRow(text: "Horizon Textures", y: 233, item: .horizon, values: offOn),
            DetailRow(text: "Terrain Textures", y: 256, item: .terrainTextures, values: offOn),
            DetailRow(text: "Terrain Resolution", y: 279, item: .terrainResolution, values: ["Low", "Medium", "High"]),
            DetailRow(text: "Terrain Detail", y: 325, item: .terrainDetail, values: lowHigh),
            DetailRow(text: "Object Detail", y: 348, item: .objectDetail, values: lowHigh),
            DetailRow(text: "Shadow Detail", y: 371, item: .shadows, values: ["Off", "Low", "High"]),
            DetailRow(text: "Ext. Instrum. Disp", y: 394, item: .outsideInstruments, values: offOn),
            DetailRow(text: "Rear Mirror", y: 417, item: .mirror, values: ["Off", "Low", "High"]),
        ]
    }()
    static let detailNameAt = 200, detailValueAt = 397
    /// The shell's own names (0x10046c50), with 1600 x 1200 where the game says 1600 x 1268.
    static let resolutionNames = ["Error!!", "1600x1200", "1280x1024", "1024x768", "800x600", "640x480", "480x360", "320x200"]
    /// Printed (0x10012d20), with codes 1 to 3 (0x10012da0).
    static let detailWords = [Line(text: "Reset", x: 288, y: 438, code: 1), Line(text: "Done", x: 350, y: 438, code: 2),
                              Line(text: "Cancel", x: 402, y: 438, code: 3)]

    /// What a line shows, in which font.
    func value(_ row: DetailRow) -> (text: String, font: ShellFont) {
        let v = settings[row.item]
        if let values = row.values { return (values.indices.contains(v) ? values[v] : "", art.pen) }
        if row.item == .brightness { return ("\(v).00", art.pen) }
        return (Menus.resolutionNames.indices.contains(v) ? Menus.resolutionNames[v] : "", art.sizes)
    }

    private mutating func openGraphicDetail() {
        page = .graphicDetail
        settingsBefore = settings
        valueWidths = Menus.detailRows.map { row in let (text, font) = value(row); return font.width(text) }
    }

    private mutating func clickGraphicDetail(_ x: Int, _ y: Int) -> Outcome? {
        for (i, row) in Menus.detailRows.enumerated() {
            let font = value(row).font
            guard Workshop.Box(Menus.detailValueAt, Menus.detailValueAt + valueWidths[i] - 1, row.y, row.y + font.height - 1).contains(x, y) else { continue }
            let v = settings[row.item]
            switch row.item {
            case .resolution:
                // 0x10011f20: on to the next the screen has, 7 round to 1.
                guard !resolutions.isEmpty else { return nil }
                var next = v
                repeat { next = next + 1 >= Menus.resolutionNames.count ? 1 : next + 1 } while !resolutions.contains(next)
                settings[row.item] = next
            case .brightness: settings[row.item] = v + 1 > 10 ? 0 : v + 1
            default: settings[row.item] = v + 1 >= row.values?.count ?? 2 ? 0 : v + 1
            }
            return nil
        }
        guard let word = Menus.detailWords.first(where: { printedBox($0).contains(x, y) }) else { return nil }
        switch word.code {
        case 1:
            // Reset (0x10012e9f): the game's own for this computer (0x499ba0), all 16, the resolution too; the page opens
            // again, so Cancel no longer brings back what was there before.
            for (j, byte) in Settings.graphicsDefaults.enumerated() { settings[byte: j] = byte }
            openGraphicDetail()
            return nil
        case 2:
            // Done (0x10012e6e): the game is asked whether they go beyond what it recommends (0x433de0), which always says
            // no, so the card "Are you sure you want to exceed the recommended defaults?" never shows.
            keepSettings()
            return resized()
        default:
            for j in 0..<16 { settings[byte: j] = settingsBefore[byte: j] }
            page = .options
            // After Reset the resolution may still be another than the window's.
            return resized()
        }
    }

    /// Where a printed word takes clicks.
    func printedBox(_ word: Line) -> Workshop.Box {
        Workshop.Box(word.x, word.x + art.print.width(word.text) - 1, word.y, word.y + art.print.height - 1)
    }

    /// Written as I76PLYR.DEF is written (0x10017050), then back to the pad.
    private mutating func keepSettings() {
        do {
            try store.keep(settings)
            problem = nil
        } catch { problem = "\(error)" }
        page = .options
    }

    private mutating func resized() -> Outcome? {
        guard settings[.resolution] != resolutionShown else { return nil }
        resolutionShown = settings[.resolution]
        return .resize(resolutionShown)
    }

    // MARK: Audio Control

    /// A level of Audio Control (0x1000d430 makes them): its name at 204, its value at 400, and a row of boxes 24
    /// lower, from 202, 17 apart, 12 x 15, which show an x up to the level.
    struct AudioRow: Sendable {
        let text: String
        let y: Int
        let item: Settings.Item
        /// 10, or 8 for the channels.
        let count: Int
    }

    static let audioRows = [
        AudioRow(text: "Music Level", y: 140, item: .music, count: 10), AudioRow(text: "Sfx Level", y: 209, item: .effects, count: 10),
        AudioRow(text: "Voice Level", y: 278, item: .voices, count: 10), AudioRow(text: "Number Of Channels", y: 347, item: .channels, count: 8),
    ]
    static let audioNameAt = 204, audioValueAt = 400
    static let marksAt = (x: 202, below: 24), markStep = 17, markSize = (width: 12, height: 15)
    static let audioWords = [Line(text: "Done", x: 350, y: 438, code: 1), Line(text: "Cancel", x: 402, y: 438, code: 2)]

    /// "Off" up to 1, else the level and ".00" (0x1000d290).
    static func levelText(_ v: Int) -> String { v <= 1 ? "Off" : "\(v).00" }

    static func markBox(_ row: AudioRow, _ k: Int) -> Workshop.Box {
        let x = marksAt.x + k * markStep, y = row.y + marksAt.below
        return Workshop.Box(x, x + markSize.width - 1, y, y + markSize.height - 1)
    }

    private mutating func openAudioControl() {
        page = .audioControl
        settingsBefore = settings
        valueWidths = Menus.audioRows.map { art.pen.width(Menus.levelText(settings[$0.item])) }
    }

    private mutating func clickAudioControl(_ x: Int, _ y: Int) -> Outcome? {
        for (i, row) in Menus.audioRows.enumerated() {
            if Workshop.Box(Menus.audioValueAt, Menus.audioValueAt + valueWidths[i] - 1, row.y, row.y + art.pen.height - 1).contains(x, y) {
                // 0x1000d310, 0x1000d330: on, round to 0 after the last; nothing is heard.
                let v = settings[row.item]
                settings[row.item] = v + 1 > row.count ? 0 : v + 1
                return nil
            }
            if let k = (0..<row.count).first(where: { Menus.markBox(row, $0).contains(x, y) }) {
                // 0x1000d3a0, 0x1000d3d0, 0x1000d400: the level of that box, given to the game at once; the channels'
                // (0x1000d390) wait.
                settings[row.item] = k + 1
                switch row.item {
                case .effects: return .hear("cammo.wav", .effects)
                case .voices: return .hear("croger.wav", .voices)
                default: return nil
                }
            }
        }
        guard let word = Menus.audioWords.first(where: { printedBox($0).contains(x, y) }) else { return nil }
        if word.code == 1 {
            keepSettings()
        } else {
            // Cancel (0x1000dbff): the six bytes as they were, and the music's level given to the game again.
            for j in 16..<22 { settings[byte: j] = settingsBefore[byte: j] }
            page = .options
        }
        return nil
    }

    // MARK: Exit Game

    /// The page's lines (0x10046b40): Yes leaves the game, No goes back to the pad.
    static let exitLines = [Line(text: "Are you gonna", x: 213, y: 142, code: 0), Line(text: "leave me, Sweetheart ?", x: 208, y: 164, code: 0),
                            Line(text: "Yes", x: 218, y: 254, code: 1), Line(text: "No", x: 318, y: 254, code: 2)]

    private mutating func clickExit(_ x: Int, _ y: Int) -> Outcome? {
        guard let line = Menus.exitLines.first(where: { $0.code != 0 && box($0).contains(x, y) }) else { return nil }
        if line.code == 1 { return .quit }
        page = .options
        return nil
    }

    // MARK: Bookmarks

    /// The places of the bookmark pages (0x10046e80 and 0x10047600): the arrows, the list, and the two words under it.
    static let upArrow = Workshop.Box(201, 221, 158, 176)
    static let downArrow = Workshop.Box(201, 221, 413, 430)
    static let list = Workshop.Box(185, 452, 179, 408)
    static let nameField = Workshop.Box(183, 454, 127, 150)
    /// Ten rows from 184, as far apart as the card's lettering is high and 8 more (0x10012fef).
    static let rows = 10, firstRow = 184
    var rowHeight: Int { art.hand.height + 8 }
    /// The scene and the name of a bookmark are written there, in a row or in the line at the top.
    static let sceneAt = 186, nameAt = 275, topLine = 132
    /// The name is typed into 190 places, 32 letters at most (0x10014890).
    static let nameWidth = 190, nameLetters = 32
    static let wordsAt = (x: 328, y: 420)

    private mutating func openBookmarks(_ page: Page) {
        self.page = page
        bookmarks = store.bookmarks
        first = 0
        picked = nil
        name = ""
        asksOverwrite = false
        problem = nil
    }

    /// Load or Save, then Cancel 25 places after it (0x100137d0).
    func words() -> [(text: String, box: Workshop.Box)] {
        let first = page == .saveBookmark ? "Save" : "Load"
        let x = Menus.wordsAt.x, after = x + art.pen.width(first) + 25
        return [(first, Workshop.Box(x, x + art.pen.width(first), 417, 434)), ("Cancel", Workshop.Box(after, after + art.pen.width("Cancel"), 417, 434))]
    }

    /// The arrows go on while the mouse button is held (0x100130b8).
    public func repeats(x: Int, y: Int) -> Bool {
        if page == .controls { return controlPage?.repeats(x: x, y: y) == true }
        return (page == .loadBookmark || page == .saveBookmark) && !asksOverwrite && (Menus.upArrow.contains(x, y) || Menus.downArrow.contains(x, y))
    }

    // MARK: Control Configuration

    private mutating func openControls() {
        page = .controls
        // The page reads input.map again each time it opens (0x1000f390): what CANCEL left is gone.
        controlPage = ControlPage(controls, standard: standardControls, art: art)
    }

    private mutating func settle(_ result: ControlPage.Result) -> Outcome? {
        switch result {
        case .stays: return nil
        case .cancelled:
            page = .options
            controlPage = nil
            return nil
        case .calibrate:
            // Windows' joystick control panel (0x1000ee5e); a Mac's controllers need no calibrating.
            return .notHere("Calibrate")
        case .done:
            // 0x1000fd30 writes input.map, then the pad (0x1000efed).
            page = .options
            if let page = controlPage { controls = page.controls }
            controlPage = nil
            try? store.keep(controls)
            return .controls(controls)
        }
    }

    private mutating func clickControls(_ x: Int, _ y: Int) -> Outcome? {
        guard var controlPage else { return nil }
        let result = controlPage.click(x: x, y: y)
        self.controlPage = controlPage
        return settle(result)
    }

    /// A click with the right button.
    public mutating func rightClick(x: Int, y: Int) {
        guard page == .controls else { return }
        controlPage?.rightClick(x: x, y: y)
    }

    /// Control Configuration waits for a key.
    public var isWaitingForKey: Bool { page == .controls && controlPage?.waiting != nil }

    /// A key, by the Mac's number, while Control Configuration waits for one.
    public mutating func press(macKey code: UInt16) {
        guard page == .controls else { return }
        controlPage?.press(macKey: code)
    }

    // MARK: Credits

    private mutating func openCredits() {
        page = .credits
        credits = CreditRoll(art: art)
    }

    /// The credits move by themselves.
    public var isMoving: Bool { page == .credits }

    /// Time goes on for the credits; when the last line has gone, the pad shows again.
    public mutating func advance(_ seconds: Double) {
        guard page == .credits, var roll = credits else { return }
        roll.advance(seconds)
        credits = roll
        if roll.isOver { endCredits() }
    }

    private mutating func clickCredits() -> Outcome? {
        endCredits()
        return nil
    }

    /// A click or Escape ends them (0x10007b20).
    private mutating func endCredits() {
        page = .options
        credits = nil
    }

    private mutating func clickBookmarks(_ x: Int, _ y: Int) -> Outcome? {
        if asksOverwrite {
            if Workshop.no.contains(x, y) {
                asksOverwrite = false
            } else if Workshop.yes.contains(x, y) {
                asksOverwrite = false
                return write()
            }
            return nil
        }
        let words = words()
        if Menus.upArrow.contains(x, y) {
            first = max(first - 1, 0)
        } else if Menus.downArrow.contains(x, y) {
            first = min(first + 1, max(bookmarks.count - Menus.rows, 0))
        } else if Menus.list.contains(x, y) {
            let row = (y - Menus.firstRow) / rowHeight + first
            guard bookmarks.indices.contains(row) else { return nil }
            if page == .loadBookmark { picked = row } else { name = fitted(bookmarks[row].name) }
        } else if words[0].box.contains(x, y) {
            return page == .loadBookmark ? load() : save()
        } else if words[1].box.contains(x, y) {
            page = .options
        }
        return nil
    }

    /// A bookmark brings No Salv. Manag. along as it was when it was saved (0x100134d8, 0x10013518).
    private mutating func load() -> Outcome? {
        guard let picked else { return nil }
        let bookmark = bookmarks[picked]
        var trip = bookmark.trip
        if bookmark.switches?.contains(.noSalvage) == true {
            options.switches.insert(.noSalvage)
            // And the scene's own car, new (0x1001346a).
            trip.beginAfresh()
        } else {
            options.switches.remove(.noSalvage)
        }
        try? store.keep(options)
        return .load(trip)
    }

    /// Asks first if a bookmark of that name is there (0x10014a8b).
    private mutating func save() -> Outcome? {
        guard place.isTrip, !name.isEmpty else { return nil }
        if store.hasBookmark(named: name) {
            asksOverwrite = true
            return nil
        }
        return write()
    }

    private mutating func write() -> Outcome? {
        guard case .trip(let trip) = place else { return nil }
        do {
            try store.save(trip, as: name, switches: options.switches)
            problem = nil
            return .back
        } catch {
            problem = "\(error)"
            return nil
        }
    }

    /// As much of a name as the field holds.
    private func fitted(_ text: String) -> String {
        var fitted = ""
        for character in text where fitted.count < Menus.nameLetters && art.pen.width(fitted + String(character) + "_") <= Menus.nameWidth {
            fitted.append(character)
        }
        return fitted
    }

    // MARK: Mouse and keys

    /// Opens a page, as the shell's pages are opened by their number (0x1001daaa).
    /// The Scenario Driver Entry Form of a driver, as a driver of SCENARIOS opens it (message 0xc024).
    @discardableResult
    public mutating func openForm(driver: Int) -> Outcome? {
        guard let scenarios else { return .scenario(driver) }
        fold()
        form = ScenarioForm(art: scenarios.art, scenarios: scenarios.scenarios, won: scenarios.won, cars: scenarios.cars, driver: driver)
        page = .scenarioForm
        return nil
    }

    private mutating func clickForm(_ x: Int, _ y: Int) -> Outcome? {
        switch form?.click(x: x, y: y) {
        case .play(let mission, let car, let title): return .playScenario(mission: mission, car: car, title: title, driver: form?.driver ?? 0)
        case .cancel:
            form = nil
            page = .main
            return nil
        case .notHere(let name): return .notHere(name)
        case nil: return nil
        }
    }

    public mutating func open(_ page: Page) {
        fold()
        switch page {
        case .loadBookmark, .saveBookmark: openBookmarks(page)
        case .graphicDetail: openGraphicDetail()
        case .audioControl: openAudioControl()
        case .controls: openControls()
        case .credits: openCredits()
        default: self.page = page
        }
    }

    /// A click at a place of the 640 x 480 screen.
    public mutating func click(x: Int, y: Int) -> Outcome? {
        switch page {
        case .main: clickMain(x, y)
        case .options: clickPad(x, y)
        case .playOptions: clickPlayOptions(x, y)
        case .graphicDetail: clickGraphicDetail(x, y)
        case .audioControl: clickAudioControl(x, y)
        case .controls: clickControls(x, y)
        case .credits: clickCredits()
        case .exitGame: clickExit(x, y)
        case .loadBookmark, .saveBookmark: clickBookmarks(x, y)
        case .scenarioForm: clickForm(x, y)
        }
    }

    /// Letters typed into the name of a bookmark: those from a space to a tilde, as long as they fit (0x1001c8a6).
    public mutating func type(_ text: String) {
        guard page == .saveBookmark, !asksOverwrite else { return }
        for character in text where character.unicodeScalars.allSatisfy({ (0x20...0x7e).contains($0.value) }) {
            if name.count < Menus.nameLetters, art.pen.width(name + String(character) + "_") <= Menus.nameWidth { name.append(character) }
        }
    }

    /// Backspace.
    public mutating func erase() {
        guard page == .saveBookmark, !asksOverwrite, !name.isEmpty else { return }
        name.removeLast()
    }

    public mutating func enter() -> Outcome? {
        guard page == .saveBookmark, !asksOverwrite else { return nil }
        return save()
    }

    /// Escape opens the pad over every page of the shell (0x1001da71); on the pad it is Done, at the card No.
    public mutating func escape() -> Outcome? {
        switch page {
        case .main: return nil
        // Not read from the shell yet: here Escape is CANCEL.
        case .scenarioForm:
            form = nil
            page = .main
            return nil
        case .options: return done()
        case .playOptions:
            // Back to the pad as the options are, without asking (0x1001da71).
            if asksCheating { asksCheating = false } else { keepOptions() }
        case .graphicDetail:
            // Back to the pad as they are (0x10012ee4); the shell writes them when a game begins, this version at once.
            keepSettings()
            return resized()
        case .audioControl:
            keepSettings()
        case .controls:
            guard var controlPage else { return nil }
            let result = controlPage.escape()
            self.controlPage = controlPage
            return settle(result)
        case .credits:
            endCredits()
        case .exitGame:
            page = .options
        case .loadBookmark, .saveBookmark:
            if asksOverwrite { asksOverwrite = false } else { page = .options }
        }
        return nil
    }

    // MARK: Drawing

    public func draw() -> ShellCanvas {
        switch page {
        case .scenarioForm: return form?.draw() ?? ShellCanvas(art.logo)
        case .main:
            var canvas = ShellCanvas(art.logo)
            let words = layout.words
            for id in shownWords {
                guard let word = words[id] else { continue }
                let frame = isLit(id) ? word.frame + (art.edition == .nitro ? 1 : -1) : word.frame
                if art.words.indices.contains(frame) { canvas.draw(art.words[frame], x: word.x, y: word.y) }
            }
            if let line, art.words.indices.contains(line) { canvas.draw(art.words[line], x: lineSpot.x, y: lineSpot.y) }
            return canvas
        case .options:
            var canvas = ShellCanvas(art.options)
            for line in Menus.lines(place) {
                canvas.write(line.text, font: line.isDone ? art.print : art.pen, x: line.x, y: line.y, pen: Menus.ballpoint)
            }
            return canvas
        case .playOptions:
            return drawPlayOptions()
        case .graphicDetail:
            var canvas = ShellCanvas(art.graphicDetail)
            for row in Menus.detailRows {
                canvas.write(row.text, font: art.pen, x: Menus.detailNameAt, y: row.y, pen: Menus.ballpoint)
                let (text, font) = value(row)
                canvas.write(text, font: font, x: Menus.detailValueAt, y: row.y, pen: Menus.ballpoint)
            }
            for word in Menus.detailWords { canvas.write(word.text, font: art.print, x: word.x, y: word.y, pen: Menus.ballpoint) }
            return canvas
        case .audioControl:
            var canvas = ShellCanvas(art.audioControl)
            for row in Menus.audioRows {
                canvas.write(row.text, font: art.pen, x: Menus.audioNameAt, y: row.y, pen: Menus.ballpoint)
                canvas.write(Menus.levelText(settings[row.item]), font: art.pen, x: Menus.audioValueAt, y: row.y, pen: Menus.ballpoint)
                for k in 0..<min(settings[row.item], row.count) {
                    let box = Menus.markBox(row, k)
                    canvas.write("x", font: art.print, x: box.left, y: box.top, pen: Menus.ballpoint)
                }
            }
            for word in Menus.audioWords { canvas.write(word.text, font: art.print, x: word.x, y: word.y, pen: Menus.ballpoint) }
            return canvas
        case .controls:
            return (controlPage ?? ControlPage(controls, standard: standardControls, art: art)).draw(art: art)
        case .credits:
            return (credits ?? CreditRoll(art: art)).draw(art: art)
        case .exitGame:
            var canvas = ShellCanvas(art.exitGame)
            for line in Menus.exitLines { canvas.write(line.text, font: art.pen, x: line.x, y: line.y, pen: Menus.ballpoint) }
            return canvas
        case .loadBookmark, .saveBookmark:
            return drawBookmarks()
        }
    }

    private func drawPlayOptions() -> ShellCanvas {
        var canvas = ShellCanvas(art.playOptions)
        let pen = Menus.ballpoint
        for (i, row) in Menus.optionRows.enumerated() {
            let y = Menus.optionTop + i * Menus.optionStep
            // 0x10014200, 0x10014190, 0x100141d0
            canvas.write(row.text, font: art.pen, x: Menus.optionNameAt, y: y, pen: pen)
            if let switches = row.switches {
                if options.has(switches) { canvas.write("x", font: art.print, x: Menus.optionBoxAt, y: y + 1, pen: pen) }
            } else {
                canvas.write(options.difficulty.name, font: art.print, x: Menus.difficultyAt, y: y + 3, pen: pen)
            }
        }
        // Printed (0x10016860 writes with font 70, as Done on the pad).
        for word in Menus.optionWords { canvas.write(word.text, font: art.print, x: word.x, y: word.y, pen: pen) }
        if asksCheating {
            let (x, y) = Workshop.cardAt
            canvas.draw(art.dialogs[art.card], x: x, y: y)
            canvas.write(Menus.cheatQuestion, font: art.hand, x: x + 0x6d, y: y + 0x24, width: 281, step: 15)
        }
        return canvas
    }

    private func drawBookmarks() -> ShellCanvas {
        let isSave = page == .saveBookmark
        var canvas = ShellCanvas(isSave ? art.saveBookmark : art.loadBookmark)
        for (text, box) in words() { canvas.write(text, font: art.pen, x: box.left, y: Menus.wordsAt.y) }
        if bookmarks.isEmpty, !isSave {
            canvas.write("(No Games available)", font: art.pen, x: 228, y: 252)
        }
        for (row, i) in (first..<min(first + Menus.rows, bookmarks.count)).enumerated() {
            let y = Menus.firstRow + row * rowHeight
            canvas.write("Scene \(bookmarks[i].trip.scene). ", font: art.pen, x: Menus.sceneAt, y: y)
            canvas.write(fitted(bookmarks[i].name), font: art.pen, x: Menus.nameAt, y: y)
        }
        if isSave {
            if case .trip(let trip) = place { canvas.write("Scene \(trip.scene). ", font: art.pen, x: Menus.sceneAt, y: Menus.topLine) }
            // The field shows a line after the letters while it is typed into (0x1001c896).
            canvas.write(name + (asksOverwrite ? "" : "_"), font: art.pen, x: Menus.nameAt, y: Menus.topLine)
        } else if let picked {
            canvas.write("Scene \(bookmarks[picked].trip.scene). ", font: art.pen, x: Menus.sceneAt, y: Menus.topLine)
            canvas.write(fitted(bookmarks[picked].name), font: art.pen, x: Menus.nameAt, y: Menus.topLine)
        }
        if asksOverwrite {
            // 0x10014c90 on Tad's card (0x1000bc40).
            let (x, y) = Workshop.cardAt
            canvas.draw(art.dialogs[art.card], x: x, y: y)
            canvas.write("Overwrite an existing bookmark?", font: art.hand, x: x + 0x6e, y: y + 0x32)
        }
        return canvas
    }
}

extension Menus.Place {
    var isTrip: Bool {
        if case .trip = self { return true }
        return false
    }
}
