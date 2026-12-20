import Foundation
import I76Formats
import I76World
import Testing

/// The original's main menu and its Options pad with the bookmark pages (Claude/Docs/MENUS.md), clicked as a player
/// would.
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct MenuTests {
    static func art() throws -> MenuArt { try MenuArt(try ShellTests.database()) }

    /// A store in a folder of its own, never the player's.
    static func store() -> TripStore {
        TripStore(folder: FileManager.default.temporaryDirectory.appending(path: "I76MenuTests-\(UUID().uuidString)", directoryHint: .isDirectory))
    }

    @Test func theMenusAreDrawnFromTheDatabase() throws {
        let art = try MenuTests.art()
        #expect(art.logo.width == 640 && art.options.width == 640 && art.loadBookmark.height == 480)
        // 47 words: grey and lit side by side, the lines under them 400 wide.
        #expect(art.words.count == 47 && art.words[24].width == 100 && art.words[24].height == 50 && art.words[34].width == 400)
        #expect(art.pen.height == 15 && art.print.height == 10 && art.hand.height == 15)
        #expect(art.graphicDetail.width == 640 && art.audioControl.height == 480)
        print("measured: font 67 is \(art.sizes.height) high, 640x480 is \(art.sizes.width("640x480")) wide")
        // The click is a WAVE file once its first letter is put right.
        #expect(art.click.starts(with: Array("RIFF".utf8)) && Array(art.click[8..<12]) == Array("WAVE".utf8))
        // The pad's ballpoint blue.
        #expect(Array(art.options.palette[600..<603]) == [0, 73, 218])
    }

    @Test func theMainMenuOpensAsTheShells() throws {
        var menus = Menus(art: try MenuTests.art(), store: MenuTests.store())
        #expect(menus.page == .main)
        let grey = menus.draw().pixels
        // TRIP lights under the pointer, with its line under the words.
        let lit = menus.point(x: 200, y: 300), again = menus.point(x: 201, y: 301)
        #expect(lit && !again && menus.draw().pixels != grey)
        // Chosen, it shows TRAINING, NEW TRIP and LOAD BOOKMARK; only those take clicks now, MELEE does not.
        let trip = menus.click(x: 200, y: 300)
        #expect(trip == nil && menus.clicks == 1)
        let open = menus.draw().pixels
        let melee = menus.click(x: 440, y: 310)
        #expect(melee == nil && menus.clicks == 1)
        // That click beside the words folded them back.
        #expect(menus.draw().pixels != open)
        // MELEE, AUTO MELEE, then INSTANT MELEE, which this version does not have.
        _ = menus.click(x: 440, y: 310)
        _ = menus.click(x: 480, y: 350)
        guard case .notHere("INSTANT MELEE") = menus.click(x: 500, y: 375) else { Issue.record("INSTANT MELEE"); return }
        #expect(menus.clicks == 4)
        _ = menus.click(x: 5, y: 470)

        guard case .newTrip = try chosen(menus, [(200, 300), (180, 350)]) else { Issue.record("NEW TRIP"); return }
        guard case .training = try chosen(menus, [(200, 300), (100, 350)]) else { Issue.record("TRAINING"); return }
        guard case .quit = try chosen(menus, [(590, 40)]) else { Issue.record("EXIT"); return }

        // OPTIONS opens the pad; Done and Escape there go back to the main menu.
        _ = menus.click(x: 60, y: 40)
        #expect(menus.page == .options)
        let done = menus.click(x: 420, y: 442)
        #expect(done == nil && menus.page == .main)
        _ = menus.click(x: 60, y: 40)
        let escaped = menus.escape()
        #expect(escaped == nil && menus.page == .main)
    }

    private func chosen(_ menus: Menus, _ clicks: [(Int, Int)]) throws -> Menus.Outcome? {
        var menus = menus
        var outcome: Menus.Outcome?
        for (x, y) in clicks { outcome = menus.click(x: x, y: y) }
        return outcome
    }

    @Test func thePadHasItsLinesWhereTheShellWritesThem() throws {
        let art = try MenuTests.art()
        var menus = Menus(art: art, store: MenuTests.store())
        _ = menus.click(x: 60, y: 40)
        // Written in the pad's blue.
        #expect(menus.draw().pixels.contains(200) && !ShellCanvas(art.options).pixels.contains(200))
        // A line takes clicks over its words only: Graphic Detail opens its page.
        let graphics = menus.click(x: 205, y: 146)
        #expect(graphics == nil && menus.page == .graphicDetail)
        _ = menus.escape()
        let beside = menus.click(x: 380, y: 146)
        #expect(beside == nil && menus.page == .options)
        // Line 1, Play Options, and Save Bookmark are there between the missions only.
        let play = menus.click(x: 205, y: 122), save = menus.click(x: 205, y: 306)
        #expect(play == nil && save == nil && menus.page == .options)

        // Exit Interstate '76: No goes back to the pad, Yes leaves.
        _ = menus.click(x: 205, y: 399)
        #expect(menus.page == .exitGame)
        let no = menus.click(x: 320, y: 258)
        #expect(no == nil && menus.page == .options)
        _ = menus.click(x: 205, y: 399)
        guard case .quit = menus.click(x: 220, y: 258) else { Issue.record("Yes"); return }

        // Between the missions: Done goes back to the screens, Exit leaves the trip for the main menu.
        var trip = Menus(art: art, store: MenuTests.store(), place: .trip(Trip()))
        #expect(trip.page == .options)
        guard case .back = trip.click(x: 420, y: 442) else { Issue.record("Done"); return }
        guard case .leaveTrip = trip.click(x: 205, y: 421) else { Issue.record("Exit"); return }
        #expect(trip.page == .main)
    }

    /// A click in the middle of an x's box on Audio Control, counted from 0.
    private static func clickBox(_ menus: inout Menus, row: Int, box: Int) -> Menus.Outcome? {
        menus.click(x: 202 + 17 * box + 5, y: [140, 209, 278, 347][row] + 24 + 7)
    }

    @Test func graphicDetailWorksAsTheShells() throws {
        let store = MenuTests.store()
        var menus = Menus(art: try MenuTests.art(), store: store, resolutions: [4, 5, 6])
        menus.open(.options)
        _ = menus.click(x: 205, y: 146)
        #expect(menus.page == .graphicDetail)
        // The names take no clicks; a value goes on, passing over the resolutions the screen does not have.
        _ = menus.click(x: 205, y: 121)
        #expect(menus.settings == Settings())
        _ = menus.click(x: 400, y: 121)
        #expect(menus.settings[.resolution] == 6)
        _ = menus.click(x: 400, y: 121)
        #expect(menus.settings[.resolution] == 4)
        // The brightness goes round from 10 to 0, two values round.
        for _ in 0..<8 { _ = menus.click(x: 400, y: 144) }
        #expect(menus.settings[.brightness] == 0)
        _ = menus.click(x: 400, y: 213)
        #expect(menus.settings[.clouds] == 0)
        _ = menus.click(x: 400, y: 213)
        #expect(menus.settings[.clouds] == 1)
        // Cancel brings them back and writes nothing.
        let cancel = menus.click(x: 405, y: 441)
        #expect(cancel == nil && menus.page == .options && menus.settings == Settings() && store.settings == nil)
        // Done writes them; the window takes another resolution.
        _ = menus.click(x: 205, y: 146)
        _ = menus.click(x: 400, y: 121)
        guard case .resize(6) = menus.click(x: 352, y: 441) else { Issue.record("Done"); return }
        #expect(menus.page == .options && store.settings?[.resolution] == 6)
        // Escape goes back to the pad as they are.
        _ = menus.click(x: 205, y: 146)
        _ = menus.click(x: 400, y: 190)
        let escape = menus.escape()
        #expect(escape == nil && menus.page == .options && store.settings?[.visibility] == 2)
        // Reset: the game's own, all 16; the page opens again, so Cancel keeps them.
        _ = menus.click(x: 205, y: 146)
        _ = menus.click(x: 400, y: 144)
        let reset = menus.click(x: 290, y: 441)
        #expect(reset == nil && menus.settings[.brightness] == 3 && menus.settings[.visibility] == 1 && menus.settings[.resolution] == 5)
        guard case .resize(5) = menus.click(x: 405, y: 441) else { Issue.record("Cancel after Reset"); return }
        #expect(menus.settings.graphics == Settings.graphicsDefaults)
    }

    @Test func audioControlWorksAsTheShells() throws {
        let store = MenuTests.store()
        var menus = Menus(art: try MenuTests.art(), store: store)
        menus.open(.options)
        _ = menus.click(x: 205, y: 169)
        #expect(menus.page == .audioControl)
        // A box sets its level; the music's is given to the game, the effects and voices are heard.
        #expect(Self.clickBox(&menus, row: 0, box: 5) == nil && menus.settings[.music] == 6)
        guard case .hear("cammo.wav", .effects) = Self.clickBox(&menus, row: 1, box: 7) else { Issue.record("SFX"); return }
        guard case .hear("croger.wav", .voices) = Self.clickBox(&menus, row: 2, box: 0) else { Issue.record("Voice"); return }
        #expect(menus.settings[.effects] == 8 && menus.settings[.voices] == 1)
        // Between the boxes nothing; the channels have no ninth box.
        _ = menus.click(x: 202 + 13, y: 140 + 24 + 7)
        #expect(Self.clickBox(&menus, row: 3, box: 8) == nil && menus.settings[.music] == 6 && menus.settings[.channels] == 8)
        // The value goes on and round to 0 after the last.
        _ = menus.click(x: 402, y: 350)
        #expect(menus.settings[.channels] == 0)
        // Cancel brings back all six.
        _ = menus.click(x: 405, y: 441)
        #expect(menus.page == .options && menus.settings == Settings() && store.settings == nil)
        _ = menus.click(x: 205, y: 169)
        _ = Self.clickBox(&menus, row: 0, box: 9)
        _ = menus.click(x: 352, y: 441)
        #expect(menus.page == .options && store.settings?.audio == [10, 4, 10, 8, 1, 0])
    }

    @Test func bookmarksAreSavedAndLoadedOnTheirPages() throws {
        let art = try MenuTests.art(), store = MenuTests.store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let trip = Trip()
        var menus = Menus(art: art, store: store, place: .trip(trip))

        // Save Bookmark on the pad: the name is typed, Return saves it, and the screens come back.
        _ = menus.click(x: 205, y: 306)
        #expect(menus.page == .saveBookmark)
        let empty = menus.enter()
        #expect(empty == nil)
        menus.type("Joe\u{7}s")
        menus.erase()
        #expect(menus.name == "Joe")
        guard case .back = menus.enter() else { Issue.record("Save"); return }
        #expect(store.bookmarks.map(\.name) == ["Joe"])

        // Taken from the list, the name is there already: asked first, No keeps it, Yes saves over it.
        menus.open(.saveBookmark)
        _ = menus.click(x: 300, y: 190)
        let asked = menus.click(x: 340, y: 425)
        #expect(menus.name == "Joe" && asked == nil)
        let kept = menus.click(x: 330, y: 255)
        #expect(kept == nil && menus.page == .saveBookmark)
        _ = menus.enter()
        guard case .back = menus.click(x: 390, y: 255) else { Issue.record("Yes"); return }
        #expect(store.bookmarks.count == 1)
        // Cancel, 25 after Save, goes to the pad.
        menus.open(.saveBookmark)
        _ = menus.click(x: 328 + art.pen.width("Save") + 25 + 3, y: 425)
        #expect(menus.page == .options)

        // At start: TRIP, LOAD BOOKMARK, the first row, Load.
        var start = Menus(art: art, store: store)
        _ = start.click(x: 200, y: 300)
        _ = start.click(x: 270, y: 350)
        #expect(start.page == .loadBookmark)
        let nothingPicked = start.click(x: 340, y: 425)
        _ = start.click(x: 300, y: 214)
        let noSecondRow = start.click(x: 340, y: 425)
        #expect(nothingPicked == nil && noSecondRow == nil)
        _ = start.click(x: 300, y: 190)
        guard case .load(let loaded) = start.click(x: 340, y: 425) else { Issue.record("Load"); return }
        #expect(loaded.scene == trip.scene && loaded.scene == 1)
        // Escape there goes to the pad.
        let back = start.escape()
        #expect(back == nil && start.page == .options)
    }
}
