import Foundation
import I76Formats
import I76World
import Testing

/// The pad that Escape opens during a mission (Claude/Docs/ESCAPE.md). Points are those of the pad, 296 x 425.
struct EscapePadTests {
    /// A click in the middle of a slot's line.
    private static func click(_ pad: inout EscapePad, slot: Int) -> EscapePad.Outcome? {
        let box = EscapePad.boxes(slot).line
        let (x, y) = ((box.left + box.right) / 2, (box.top + box.bottom) / 2)
        pad.press(x: x, y: y)
        return pad.release(x: x, y: y)
    }

    @Test func theFirstPageIsTheOriginals() {
        let pad = EscapePad(options: PlayOptions(), isTrip: true)
        #expect(pad.page == .main && pad.selected == 0 && pad.page.picture == "6mainmn1")
        #expect(pad.lines.map(\.text) == ["Abort Mission", "Play Options", "Graphic Detail", "Audio Control", "Exit"])
        #expect(pad.lines.map(\.slot) == [1, 3, 4, 5, 16])
        #expect(pad.lines.map { $0.values.first ?? "" } == ["$6.78", "$5.34", "$8.98", "$9.01", ""])
        // In the middle of the game's picture of 640 x 480, the rows 23 apart.
        #expect(EscapePad.origin.x == 172 && EscapePad.origin.y == 27)
        #expect(EscapePad.boxes(3).line == EscapePad.Box(21, 130, 275, 24) && EscapePad.boxes(3).value == EscapePad.Box(226, 130, 75, 24))
        #expect(EscapePad.boxes(16).line.right == 289 && EscapePad.isCentred(16) && !EscapePad.isCentred(3))
    }

    @Test func linesLeadFromPageToPage() {
        var pad = EscapePad(options: PlayOptions(), isTrip: true)
        #expect(Self.click(&pad, slot: 1) == nil && pad.page == .abort)
        #expect(pad.lines.map(\.text) == ["Replay", "Reconfigure", "Abort Mission", "Exit Game", "Cancel"])
        #expect(Self.click(&pad, slot: 3) == .reconfigure)
        #expect(Self.click(&pad, slot: 1) == .replay)
        #expect(Self.click(&pad, slot: 16) == nil && pad.page == .main)
        // Exit on the first page closes the pad; so does Escape there.
        #expect(Self.click(&pad, slot: 16) == .resume)
        pad.reopen(options: PlayOptions(), settings: Settings())
        #expect(pad.key(.escape) == .resume)
        // Outside a trip, and with No Salv. Manag., there is nothing to reconfigure (0x495987).
        for (options, isTrip) in [(PlayOptions(), false), (PlayOptions(switches: .noSalvage), true)] {
            var other = EscapePad(options: options, isTrip: isTrip)
            _ = Self.click(&other, slot: 1)
            #expect(other.lines.map(\.text) == ["Replay", "Abort Mission", "Exit Game", "Cancel"])
            #expect(other.lines.map(\.slot) == [1, 3, 5, 16])
        }
        // Graphic Detail and Audio Control have pages of their own.
        #expect(Self.click(&pad, slot: 4) == nil && pad.page == .graphics && pad.page.picture == "6grxdet1")
        _ = pad.key(.escape)
        #expect(Self.click(&pad, slot: 5) == nil && pad.page == .audio && pad.page.picture == "6audcon1")
    }

    @Test func leavingIsAskedFirst() {
        var pad = EscapePad(options: PlayOptions(), isTrip: false)
        _ = Self.click(&pad, slot: 1)
        #expect(Self.click(&pad, slot: 3) == nil && pad.page == .leave(.mission) && pad.page.picture == "6extgme1")
        #expect(pad.lines.map(\.text) == ["Yes", "Are you gonna leave me, Sweetheart?", "", "No"])
        #expect(Self.click(&pad, slot: 29) == nil && pad.page == .abort)
        _ = Self.click(&pad, slot: 3)
        #expect(Self.click(&pad, slot: 27) == .abortMission)
        // The pad is closed by the game; here it goes back by hand.
        _ = pad.key(.escape)
        _ = Self.click(&pad, slot: 5)
        #expect(pad.page == .leave(.game))
        // Escape goes back a page.
        #expect(pad.key(.escape) == nil && pad.page == .abort)
        _ = Self.click(&pad, slot: 5)
        #expect(Self.click(&pad, slot: 27) == .exitGame)
    }

    @Test func aClickActsWhereTheButtonComesUp() {
        var pad = EscapePad(options: PlayOptions(), isTrip: true)
        // Down on Abort Mission selects it; up on Play Options does nothing.
        pad.press(x: 100, y: 90)
        #expect(pad.selected == 0)
        #expect(pad.release(x: 100, y: 140) == nil && pad.page == .main)
        // The price column takes clicks too, the empty rows none, the edges count.
        pad.press(x: 296, y: 154)
        #expect(pad.selected == 1)
        _ = pad.release(x: 0, y: 0)
        pad.press(x: 250, y: 140)
        #expect(pad.selected == 1 && pad.release(x: 250, y: 140) == nil && pad.page == .playOptions)
        pad.press(x: 100, y: 250)
        #expect(pad.release(x: 100, y: 250) == nil && pad.page == .playOptions)
    }

    @Test func playOptionsTakeEffectOnDone() {
        var pad = EscapePad(options: PlayOptions(difficulty: .champion), isTrip: true)
        _ = Self.click(&pad, slot: 3)
        #expect(pad.page == .playOptions && pad.page.picture == "6plyopt1")
        #expect(pad.lines.map(\.text) == ["Arcade Phys.", "No Salv. Manag.", "Unlim. Ammo", "Unlim. Armor", "Unlim. Chas. Rein.", "Unlim. Wiper Fluid", "Difficulty Level", "Done", "Cancel"])
        #expect(pad.lines[6].values == ["Wimp", "Champ", "Badass"] && pad.lines[6].value == 1)
        // A box takes its x, but the switch waits for Done.
        _ = Self.click(&pad, slot: 18)
        #expect(pad.lines[0].value == 1 && pad.options.switches.isEmpty)
        // The difficulty changes at once (0x495e6c).
        _ = Self.click(&pad, slot: 24)
        #expect(pad.lines[6].value == 2 && pad.options.difficulty == .badass)
        #expect(Self.click(&pad, slot: 15) == nil && pad.page == .main && pad.options == PlayOptions(switches: .arcade, difficulty: .badass))
        // Cancel brings back the switches as they were when the pad opened; the difficulty stays as Done left it.
        _ = Self.click(&pad, slot: 3)
        _ = Self.click(&pad, slot: 24)
        #expect(pad.options.difficulty == .wimp)
        #expect(Self.click(&pad, slot: 16) == nil && pad.page == .main && pad.options == PlayOptions(switches: [], difficulty: .badass))
    }

    @Test func aCheatIsAskedAbout() {
        var pad = EscapePad(options: PlayOptions(), isTrip: true)
        _ = Self.click(&pad, slot: 3)
        _ = Self.click(&pad, slot: 20)
        #expect(Self.click(&pad, slot: 15) == nil && pad.page == .cheater && pad.options.switches == .ammunition)
        #expect(pad.lines.map(\.text) == [EscapePad.cheaterText, "I'm a cheater", "I'm a swinger"])
        // I'm a swinger is selected, and Escape does not get away (the page header's +4). The words over the page take no
        // click, so a click on I'm a cheater inside them reaches it.
        #expect(pad.selected == 2 && pad.key(.escape) == nil && pad.page == .cheater)
        // Back to the Play Options, with the cheat still on.
        #expect(Self.click(&pad, slot: 13) == nil && pad.page == .playOptions && pad.lines[2].value == 1)
        _ = Self.click(&pad, slot: 20)
        #expect(Self.click(&pad, slot: 15) == nil && pad.page == .main && pad.options.switches.isEmpty)
        // I'm a cheater keeps it, even from a later Cancel.
        _ = Self.click(&pad, slot: 3)
        _ = Self.click(&pad, slot: 21)
        _ = Self.click(&pad, slot: 15)
        #expect(Self.click(&pad, slot: 11) == nil && pad.page == .main && pad.options.switches == .armour)
        _ = Self.click(&pad, slot: 3)
        #expect(Self.click(&pad, slot: 16) == nil && pad.options.switches == .armour)
        // Without a cheat Done goes straight back.
        var clean = EscapePad(options: PlayOptions(), isTrip: true)
        _ = Self.click(&clean, slot: 3)
        _ = Self.click(&clean, slot: 19)
        #expect(Self.click(&clean, slot: 15) == nil && clean.page == .main && clean.options.switches == .noSalvage)
        // No Salv. Manag. takes Reconfigure away at once.
        _ = Self.click(&clean, slot: 1)
        #expect(!clean.lines.map(\.text).contains("Reconfigure"))
    }

    @Test func theKeysWorkThePad() {
        var pad = EscapePad(options: PlayOptions(), isTrip: true)
        #expect(pad.key(.previous) == nil && pad.selected == 4)
        #expect(pad.key(.next) == nil && pad.selected == 0)
        _ = pad.key(.next)
        #expect(pad.key(.enter) == nil && pad.page == .playOptions && pad.selected == 0)
        // Space or the arrow to the right changes a value; Return on a line with values is Done (0x497003).
        #expect(pad.key(.more) == nil && pad.lines[0].value == 1)
        for _ in 0..<6 { _ = pad.key(.next) }
        #expect(pad.selected == 6)
        _ = pad.key(.less)
        #expect(pad.options.difficulty == .wimp)
        _ = pad.key(.less)
        #expect(pad.options.difficulty == .badass)
        #expect(pad.key(.enter) == nil && pad.page == .main && pad.options == PlayOptions(switches: .arcade, difficulty: .badass))
        // The leave page's words are passed over.
        #expect(pad.selected == 1)
        _ = pad.key(.previous)
        #expect(pad.selected == 0)
        _ = pad.key(.enter)
        _ = pad.key(.next)
        _ = pad.key(.next)
        _ = pad.key(.enter)
        #expect(pad.page == .leave(.mission) && pad.selected == 0)
        _ = pad.key(.next)
        #expect(pad.selected == 3)
        #expect(pad.key(.enter) == nil && pad.page == .abort)
        // Each page keeps its line when the pad opens again.
        pad.reopen(options: pad.options, settings: pad.settings)
        #expect(pad.page == .main && pad.selected == 0)
        _ = pad.key(.enter)
        #expect(pad.page == .abort && pad.selected == 2)
    }

    @Test func aCheatOnceOnCountsForTheMission() throws {
        var start = Transform(aboutY: 0)
        start.columns.3 = SIMD4(2000, 100, 2000, 1)
        var drive = Drive(SceneCar(name: "test", spec: try DrivingTests.spec(), start: start), on: try DrivingTests.ground())
        drive.apply(PlayOptions(switches: .arcade))
        #expect(drive.car.isArcade && !drive.hasCheated)
        drive.apply(PlayOptions(switches: [.ammunition]))
        #expect(!drive.car.isArcade && drive.hasCheated && drive.car.armament.isUnlimited)
        drive.apply(PlayOptions())
        #expect(drive.hasCheated && !drive.car.armament.isUnlimited)
    }

    /// A click on a level's x, counted from 0; the button may come up on another.
    private static func clickMark(_ pad: inout EscapePad, slot: Int, mark: Int, upOn: Int? = nil) -> EscapePad.Outcome? {
        let box = EscapePad.boxes(slot).line
        func point(_ m: Int) -> (x: Int, y: Int) { (box.left + EscapePad.marksFrom.x + m * EscapePad.markStep + 8, box.top + EscapePad.marksFrom.y + 8) }
        let (down, up) = (point(mark), point(upOn ?? mark))
        pad.press(x: down.x, y: down.y)
        return pad.release(x: up.x, y: up.y)
    }

    @Test func graphicDetailAndAudioControlAreTheOriginals() {
        var pad = EscapePad(options: PlayOptions(), isTrip: false)
        _ = Self.click(&pad, slot: 4)
        #expect(pad.lines.map(\.text) == ["Screen Resolution", "Monitor Brightness", "Visibility Range", "Clouds", "Horizon Textures", "Terrain Textures",
                                          "Terrain Resolution", "Terrain Detail", "Object Detail", "Shadow Detail", "Ext. Instrum. Disp.", "Rear Mirror",
                                          "Reset", "Done", "Cancel"])
        #expect(pad.lines.map(\.slot) == [1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 17, 15, 16])
        // The game's own settings for a fast computer.
        #expect(pad.lines.prefix(12).map { $0.values[$0.value] } == ["640x480", "3.00", "Med.", "On", "On", "On", "High", "High", "High", "High", "Off", "Low"])
        _ = pad.key(.escape)
        _ = Self.click(&pad, slot: 5)
        #expect(pad.lines.map(\.text) == ["Music Level", "SFX Level", "Voice Level", "Number Of Channels", "Done", "Cancel"])
        #expect(pad.lines.map(\.slot) == [2, 5, 8, 11, 15, 16])
        #expect(pad.lines.prefix(4).map { $0.values[$0.value] } == ["3.00", "4.00", "10.00", "8.00"])
        #expect(pad.lines.prefix(4).allSatisfy(\.marks) && pad.lines.prefix(4).map(\.count) == [11, 11, 11, 9])
    }

    @Test func levelsGoByTheirMarks() {
        var pad = EscapePad(options: PlayOptions(), isTrip: false)
        _ = Self.click(&pad, slot: 5)
        // The fifth x of the music: level 5 at once.
        #expect(Self.clickMark(&pad, slot: 2, mark: 4) == nil && pad.lines[0].value == 5 && pad.settings[.music] == 5)
        // Up on another x: the line shows where the button went down, but the level stays (0x497552).
        #expect(Self.clickMark(&pad, slot: 2, mark: 6, upOn: 7) == nil && pad.lines[0].value == 7 && pad.settings[.music] == 5)
        // Effects and voices are heard at their new level; a click on the line goes one up and stops at the top.
        #expect(Self.clickMark(&pad, slot: 5, mark: 9) == .hear("cammo.wav", .effects) && pad.settings[.effects] == 10)
        #expect(Self.click(&pad, slot: 8) == .hear("croger.wav", .voices) && pad.lines[2].value == 10)
        // The keys stop at 1, which is Off.
        for _ in 0..<12 { _ = pad.key(.less) }
        #expect(pad.lines[2].value == 1 && pad.lines[2].values[1] == "Off" && pad.settings[.voices] == 1)
        // The channels wait for Done.
        _ = Self.clickMark(&pad, slot: 11, mark: 2)
        #expect(pad.lines[3].value == 3 && pad.settings[.channels] == 8)
        #expect(Self.click(&pad, slot: 15) == nil && pad.page == .main)
        #expect(pad.settings.audio == [5, 10, 1, 3, 1, 0])
        // Cancel takes back what was changed since the pad opened, except what Done kept.
        _ = Self.click(&pad, slot: 5)
        _ = Self.clickMark(&pad, slot: 2, mark: 0)
        _ = Self.click(&pad, slot: 16)
        #expect(pad.settings[.music] == 5)
    }

    @Test func graphicDetailActsAsTheOriginals() {
        var pad = EscapePad(options: PlayOptions(), isTrip: false, resolutions: [3, 4, 5])
        _ = Self.click(&pad, slot: 4)
        // The resolution passes over those the screen does not offer, and waits for Done.
        _ = Self.click(&pad, slot: 1)
        #expect(pad.lines[0].value == 3 && pad.resolution == 5)
        // The brightness goes round from 10 to 1 and takes effect at once.
        for _ in 0..<8 { _ = Self.click(&pad, slot: 2) }
        #expect(pad.lines[1].value == 1 && pad.lines[1].values[1] == "1.00" && pad.settings[.brightness] == 1)
        _ = Self.click(&pad, slot: 7)
        #expect(pad.settings[.terrainTextures] == 0)
        // Cancel takes all of it back.
        #expect(Self.click(&pad, slot: 16) == nil && pad.page == .main && pad.settings == Settings() && pad.resolution == 5)
        // Done keeps them; the resolution then waits for the pad to close.
        _ = Self.click(&pad, slot: 4)
        _ = Self.click(&pad, slot: 1)
        _ = Self.click(&pad, slot: 4)
        _ = Self.click(&pad, slot: 15)
        #expect(pad.resolution == 3 && pad.settings[.resolution] == 5 && pad.settings[.visibility] == 2)
        // Terrain Detail's Done does not keep it, so a later Cancel takes it back (0x496540).
        _ = Self.click(&pad, slot: 4)
        _ = Self.click(&pad, slot: 10)
        _ = Self.click(&pad, slot: 15)
        #expect(pad.settings[.terrainDetail] == 0)
        _ = Self.click(&pad, slot: 4)
        _ = Self.click(&pad, slot: 16)
        #expect(pad.settings[.terrainDetail] == 1 && pad.settings[.visibility] == 2)
        // Reset: the game's own, 640 x 480 chosen; the lines show them at once.
        _ = Self.click(&pad, slot: 4)
        _ = Self.click(&pad, slot: 2)
        #expect(Self.click(&pad, slot: 17) == nil && pad.lines[1].value == 3 && pad.lines[0].value == 5 && pad.resolution == 5)
        #expect(pad.settings[.visibility] == 1 && pad.settings[.brightness] == 3)
        // Rear Mirror goes round Off, Low and High like the mirror key.
        _ = Self.click(&pad, slot: 14)
        _ = Self.click(&pad, slot: 14)
        #expect(pad.settings[.mirror] == 0)
    }

    @Test func settingsActAsTheOriginals() throws {
        var settings = Settings()
        #expect(settings.brightnessPower == 1 && settings.farDistance == nil && settings.channels == 8)
        #expect(abs(settings.musicVolume - 3 * 3276 / 65535) < 1e-6 && settings.effectsVolume == loudness(ofVolume: 40) && settings.voiceVolume == 1)
        settings[.brightness] = 6
        settings[.visibility] = 0
        #expect(abs(settings.brightnessPower - 1 / 1.6) < 1e-6 && settings.farDistance == 150)
        for item in [Settings.Item.music, .effects, .voices, .channels] { settings[item] = 1 }
        #expect(settings.musicVolume == 0 && settings.effectsVolume == 0 && settings.voiceVolume == 0 && settings.channels == 0)
        let kept = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(settings))
        #expect(kept == settings)
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func theInstalledPlayerFileHasTheGamesSettings() throws {
        let settings = try #require(Settings(playerFile: try TestData.files().read("i76plyr.def")))
        #expect(settings == Settings())
    }

    @Test(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
    func thePagesAreTheGamesPictures() throws {
        let files = try TestData.files()
        let palette = try Palette(try files.read("t01_16.act"))
        for name in ["6mainmn1", "6abrtms1", "6extgme1", "6plyopt1", "6audcon1", "6grxdet1", "6savpnt1"] {
            let picture = try #require(try files.picture(name, palette: palette))
            #expect(picture.width == EscapePad.width && picture.height == EscapePad.height, "\(name)")
        }
        let cross = try #require(try files.picture("6x1", palette: palette))
        #expect(cross.width == 13 && cross.height == 16)
        // The pictures for 320 x 200 are there too, smaller.
        let small = try #require(try files.picture("3mainmn1", palette: palette))
        print("measured: 3mainmn1 is \(small.width) x \(small.height)")
    }
}
