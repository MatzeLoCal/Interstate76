import Foundation
import I76Formats
import I76World
import Testing

/// Control Configuration and Credits of the Options pad (Claude/Docs/CONTROLS.md, MENUS.md), clicked as a player would.
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct ControlTests {
    static func map(_ name: String) throws -> KeyMap { KeyMap(map: String(decoding: try TestData.files().read(name), as: UTF8.self)) }

    @Test func theGamesFilesGiveTheStandardKeys() throws {
        #expect(try ControlTests.map("keyboard.map") == .standard)
        #expect(try ControlTests.map("input.map") == .standard)
        // 38 actions have keys; the joystick's axes have none.
        #expect(KeyMap.standard.keys.count == 38 && KeyMap.standard["throttle"] == nil && KeyMap.standard["NEXT_TARGET"] == "E")

        // Written as the shell writes it, and read back the same.
        let written = KeyMap.standard.map
        #expect(KeyMap(map: written) == .standard)
        #expect(written.hasPrefix("# Interstate '76 Input mapping file\nthrottle_up {\n   + keyboard   UpArrow\n\t- Keyboard\tShift\n\t- Keyboard\tControl\n}\n"))
        #expect(written.contains("pilot_glance_down {\n   + keyboard   GreyUpArrow\n}\ntrack_pitch_minus {\n   + keyboard   GreyUpArrow\n}\noverview_z_minus {"))
        // Its blocks are the game's own input.map's, in their order, before the shell's input.def.
        let ours = written.split(separator: "\n").filter { $0.hasSuffix(" {") }
        let game = String(decoding: try TestData.files().read("input.map"), as: UTF8.self).split(whereSeparator: \.isNewline).filter { $0.hasSuffix(" {") }
        // 38 actions, the four glances twice more.
        #expect(ours.count == 46 && Array(game.prefix(ours.count)) == ours)
    }

    @Test func everyOfferedKeyIsOnAMacKeyboard() {
        for name in KeyMap.offered { #expect(KeyMap.macKeys[name] != nil, "\(name)") }
        #expect(KeyMap.offered.first == "One" && KeyMap.offered.last == "Control" && !KeyMap.offered.contains("*Esc"))
        // The arrows drive, the number pad looks around; Shift and Control are taken by name only, from the list.
        #expect(KeyMap.name(ofMacKey: 126) == "UpArrow" && KeyMap.name(ofMacKey: 91) == "GreyUpArrow")
        #expect(KeyMap.name(ofMacKey: 53) == "*Esc" && KeyMap.name(ofMacKey: 56) == "*LeftShift" && KeyMap.name(ofMacKey: 32) == "U")
        print("measured: the list offers \(KeyMap.offered.count) keys")
    }

    @Test func thePageWorksAsTheShells() throws {
        let art = try MenuTests.art()
        var page = ControlPage(.standard, standard: .standard, art: art)
        // Steer Left's key, the third row on the left: the list of inputs opens.
        #expect(page.click(x: 250, y: 88) == .stays && page.choosing == 4)
        // Its heading is not taken, the line after it is; Fire Hardpoint 1 loses its key.
        _ = page.click(x: 300, y: 179)
        #expect(page.choosing == 4)
        _ = page.click(x: 300, y: 196)
        #expect(page.choosing == nil && page.controls["steer_left"] == "One" && page.controls["hardpoint1_fire"] == nil)
        // The edges of a row do not count.
        _ = page.click(x: 177, y: 105)
        #expect(page.choosing == nil)
        // Two lines down, then the first line shown: Two.
        _ = page.click(x: 250, y: 105)
        _ = page.click(x: 261, y: 333)
        _ = page.click(x: 261, y: 333)
        #expect(page.repeats(x: 261, y: 333))
        _ = page.click(x: 300, y: 179)
        #expect(page.controls["steer_right"] == "Two")
        // The list's CANCEL changes nothing.
        _ = page.click(x: 250, y: 120)
        _ = page.click(x: 350, y: 340)
        #expect(page.choosing == nil && page.controls["shift_down"] == "Comma")

        // The right button on Fire waits for a key: Escape and F1 have stars and are not taken, U is.
        page.rightClick(x: 540, y: 139)
        #expect(page.waiting == 26)
        page.press(macKey: 53)
        #expect(page.waiting == nil && page.controls["weapon_fire"] == "Space")
        page.rightClick(x: 540, y: 139)
        page.press(macKey: 122)
        #expect(page.controls["weapon_fire"] == "Space")
        page.rightClick(x: 540, y: 139)
        page.press(macKey: 32)
        #expect(page.controls["weapon_fire"] == "U")

        // RESTORE brings keyboard.map back; the other words leave the page.
        #expect(page.click(x: 200, y: 460) == .stays && page.controls == .standard)
        #expect(page.click(x: 50, y: 460) == .calibrate && page.click(x: 400, y: 460) == .done && page.click(x: 550, y: 460) == .cancelled)
        // Drawn: the list and the message over the picture.
        page.rightClick(x: 540, y: 139)
        #expect(page.draw(art: art).pixels != ControlPage(.standard, standard: .standard, art: art).draw(art: art).pixels)
    }

    @Test func doneKeepsTheKeysAndCancelDoesNot() throws {
        let art = try MenuTests.art()
        let store = MenuTests.store()
        var menus = Menus(art: art, store: store)
        _ = menus.click(x: 60, y: 40)
        _ = menus.click(x: 205, y: 214)
        #expect(menus.page == .controls)
        menus.rightClick(x: 540, y: 139)
        #expect(menus.isWaitingForKey)
        menus.press(macKey: 32)
        _ = menus.click(x: 550, y: 460)
        #expect(menus.page == .options && menus.controls == .standard && store.controls == nil)

        _ = menus.click(x: 205, y: 214)
        menus.rightClick(x: 540, y: 139)
        menus.press(macKey: 32)
        guard case .controls(let kept) = menus.click(x: 400, y: 460) else { Issue.record("DONE"); return }
        #expect(kept["weapon_fire"] == "U" && menus.page == .options && menus.controls == kept && store.controls == kept)

        // Escape closes the list first, then leaves the page as CANCEL.
        _ = menus.click(x: 205, y: 214)
        _ = menus.click(x: 250, y: 88)
        _ = menus.escape()
        #expect(menus.page == .controls)
        _ = menus.escape()
        #expect(menus.page == .options)
        // CALIBRATE is not here.
        _ = menus.click(x: 205, y: 214)
        guard case .notHere = menus.click(x: 50, y: 460) else { Issue.record("CALIBRATE"); return }
    }

    @Test func theCreditsRiseAndEnd() throws {
        let art = try MenuTests.art()
        var menus = Menus(art: art, store: MenuTests.store())
        _ = menus.click(x: 60, y: 40)
        _ = menus.click(x: 205, y: 352)
        #expect(menus.page == .credits && menus.isMoving)
        // Black at first; three seconds later a hundred places have risen.
        let black = menus.draw().pixels
        menus.advance(3)
        #expect(menus.draw().pixels != black)
        var roll = CreditRoll(art: art)
        roll.advance(3)
        #expect(roll.risen == 100 && !roll.isOver)
        // When the last line has gone the pad shows again.
        menus.advance(1000)
        #expect(menus.page == .options && !menus.isMoving)
        // A click ends them, and so does Escape.
        _ = menus.click(x: 205, y: 352)
        _ = menus.click(x: 300, y: 300)
        #expect(menus.page == .options)
        _ = menus.click(x: 205, y: 352)
        _ = menus.escape()
        #expect(menus.page == .options)
    }
}
