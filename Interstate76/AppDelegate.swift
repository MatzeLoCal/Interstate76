import AppKit
import AVFoundation
import I76Formats
import I76World
import Metal

/// Window, menus and the choice of the game folder.
///
/// Launch arguments (also kept as user defaults):
///   -I76DataPath <folder>       folder that holds I76.ZFS, or NITRO.ZFS for the Nitro Pack
///   -I76Mission <T01|S01|...>   mission to play on its own; without it the original's main menu opens
///   -I76Menu NO                 no main menu: the trip goes on where it was left, or a new one begins; test runs
///                               (-I76RunFor, -I76GarageSnapshot, -I76Log) open none unless given YES
///   -I76MenuClicks 200,300;~170,290;'Joe;return  works the menus once they open: x,y clicks at a place of the 640 x 480
///                               screen, ~x,y points there, 'text types, return, escape and erase press those keys
///   -I76MenuSnapshot <file.png> once the menus are open and worked, save a picture of them (Metal, 1280 x 960) and quit
///   -I76TripFolder <folder>     keeps the trip and its bookmarks there instead of in Application Support, for test runs
///   -I76RunFor <seconds>        open the window, print the frame rate and quit after this time
///   -I76Snapshot <file.png>     render one picture without a window and quit
///   -I76GarageSnapshot <file.png> once the shell's screens between two missions of the trip are open, save a picture of
///                               them (drawn with Metal, 1280 x 960) and quit; -I76GarageClicks 60,300;400,460 clicks at these
///                               places of the 640 x 480 screen first; escape there opens the Options pad
///   -I76SnapshotSize 1280x720
///   -I76Camera x,y,z,yaw,pitch  camera for the picture, angles in degrees; behind the player's car if not given
///   -I76Start x,y,z,yaw         where the car starts in the picture instead of the mission's place
///   -I76Drive 3:up,1.5:up+left  keys to press first, see DriveScript
///   -I76Harm 0:front:300        damage to start with, see Player.harm
///   -I76Car vvstallg            drive another car than the mission's, by the name of its .VCF file
///   -I76Mute YES                no sound
///   -I76Films NO                no films; test runs (-I76RunFor, -I76GarageSnapshot, -I76Log) play none unless given YES
///   -I76Opening NO              without the two films at start
///   -I76FilmSnapshot <file.png> save the picture of the first film after -I76FilmSnapshotAt seconds (3 if not given),
///                               drawn with Metal at 1280 x 960, and quit
///   -I76MapSnapshot <file.png>  save the map once it is shown (press M with -I76Drive), drawn with Metal at 1280 x 960, and quit
///   -I76Outside YES             start with the view from outside instead of the driver's seat
///   -I76Log 120                 run the mission for this many seconds without a window, print what its script does and quit;
///                               together with -I76Snapshot or -I76RunFor the picture or the game goes on from there
///   -I76After 1                 for the log: the player follows this car; -I76Skip YES presses a key in every scene,
///                               -I76Trace 1 prints the way of a car, -I76Destroy 200:barn lets the player destroy something
///                               (also a part of a building by the name of its mesh, such as DW1_BLD1),
///                               -I76Fight YES lets opponents near the player explode
///                               -I76Unhurt YES: nothing harms the player's car
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    private let defaults = UserDefaults.standard
    private var window: NSWindow?
    private var view: GameView?
    private var files: GameFiles?
    private var device: MTLDevice?
    private let missionMenu = NSMenu(title: "Mission")
    private let bookmarkMenu = NSMenu(title: "Load Bookmark")
    /// The trip that is played. Nil while a mission is played on its own.
    private var trip: Trip?
    /// Made once the game's folder is known, because the Nitro Pack keeps its own.
    private lazy var store = TripStore(folder: defaults.string(forKey: "I76TripFolder").map { URL(fileURLWithPath: $0, isDirectory: true) },
                                       edition: files?.edition ?? .original)
    /// What the bookmark menu shows, in its order.
    private var listedBookmarks: [TripStore.Bookmark] = []
    private var book: PartsBook?
    /// The original's screens between two missions of the trip, shown instead of the game while they are open.
    private var shell: ShellView?
    private var art: ShellArt?
    /// The original's main menu, or its Options pad and pages, shown instead of the game or the screens between missions.
    private var menu: MenuView?
    private var menuArt: MenuArt?
    /// The Nitro Pack's Scenario Driver Entry Form: its pictures, the cars the files have, and the driver last chosen.
    private var formArt: ScenarioForm.Art?
    private var nitroCars: [Int: [ScenarioForm.Car]]?
    private var formDriver = 0
    /// The sound a level of Audio Control plays on the shell's pad.
    private var levelSample: AVAudioPlayer?
    private var isMenuClicksArmed = true
    private var isGarageClicksArmed = true
    private var isPadClicksArmed = true
    /// The film that is shown instead of the game, if one plays.
    private var film: FilmView?
    /// Pictures of the films played so far, for test runs.
    private var filmFrames = 0
    /// The film that the mission being played names for after it is won (WRLD +0x11).
    private var afterFilm = ""
    private var isFilmSnapshotArmed = true
    /// The films still to come and what follows them.
    private var waitingFilms: (names: [String], next: () -> Void)?
    /// Counts the calls of `playFilms`, so that only the last one goes on.
    private var filmTurn = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let device = MTLCreateSystemDefaultDevice() else { return quit(saying: "This Mac has no Metal device.") }
        self.device = device
        if let path = defaults.string(forKey: "I76Snapshot") { return snapshot(to: URL(fileURLWithPath: path), device: device) }
        if defaults.double(forKey: "I76Log") > 0, defaults.double(forKey: "I76RunFor") <= 0 { return log() }

        makeMenus()
        guard let files = findGame() else { return NSApp.terminate(nil) }
        self.files = files
        fillMissionMenu()
        let view = GameView(device: device)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.collectionBehavior = .fullScreenPrimary
        window.delegate = self
        window.center()
        // Test runs keep to their own folder, and leave the player's window as it is: the pad's resolution resizes it.
        if defaults.string(forKey: "I76TripFolder") == nil { window.setFrameAutosaveName("Game") }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        self.window = window
        self.view = view
        view.keyboard = Keyboard(keyMap)
        view.showStatus = { [weak window] in window?.subtitle = $0 ?? "" }
        view.playFilm = { [weak self] name in self?.playFilms([name]) { [weak self] in self?.view?.goOn() } }
        view.padAnswered = { [weak self] in self?.padAnswered($0) }
        view.keepOptions = { [weak self] options in
            guard let self else { return }
            do {
                try self.store.keep(options)
            } catch {
                FileHandle.standardError.write(Data("the Play Options could not be kept in \(self.store.folder.path): \(error)\n".utf8))
            }
        }
        view.keepSettings = { [weak self] settings in
            guard let self else { return }
            do {
                try self.store.keep(settings)
            } catch {
                FileHandle.standardError.write(Data("the settings could not be kept in \(self.store.folder.path): \(error)\n".utf8))
            }
        }
        if let path = defaults.string(forKey: "I76MapSnapshot") {
            view.mapShown = { map in
                guard let picture = map.picture, let device = map.device else { exit(1) }
                do {
                    try picture.write(width: 1280, height: 960, device: device, to: URL(fileURLWithPath: path))
                    print("map saved to \(path)")
                    exit(0)
                } catch {
                    print("the map could not be saved: \(error)")
                    exit(1)
                }
            }
        }
        NSApp.activate()
        // The original opens with these two every time it starts (0x40303c, 0x4030ec).
        let opening = defaults.object(forKey: "I76Opening") == nil || defaults.bool(forKey: "I76Opening")
        playFilms(opening ? ["introf01.smk", "credf01.smk"] : []) { [weak self] in
            guard let self else { return }
            if let name = self.defaults.string(forKey: "I76Mission") {
                self.open(mission: name)
            } else if self.showsMenus {
                // As the original: its shell opens on the main menu after the two films (0x4031f5).
                self.showMenus(.start)
            } else if let trip = self.store.current, !trip.isOver {
                self.open(trip)
            } else {
                self.open(Trip())
            }
        }
        let seconds = defaults.double(forKey: "I76RunFor")
        if seconds > 0 { report(after: seconds) }
    }

    private func report(after seconds: Double) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))  // the first second is start-up
            let before = self?.shownFrames ?? 0
            try? await Task.sleep(for: .seconds(seconds))
            let shown = (self?.shownFrames ?? 0) - before
            print("\(shown) frames in \(seconds) s, \(Double(shown) / seconds) per second")
            if let film = self?.film { print("film \(film.status)") }
            if let view = self?.view, let player = view.player {
                print("\(self?.window?.title ?? ""): \(self?.window?.subtitle ?? ""), car at \(player.drive.car.pose.position), camera at \(view.camera.position), \(player.drive.shotsFired) shots, \(view.radio?.status ?? "no radio"), \(view.sounds?.status ?? "no sounds"), \(view.notepadStatus)")
            }
            exit(shown > 0 ? 0 : 1)
        }
    }

    /// Of the game and the films.
    private var shownFrames: Int { (view?.frames ?? 0) + filmFrames + (film?.frames ?? 0) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func windowDidResignKey(_ notification: Notification) { view?.releaseKeys() }

    private func quit(saying text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
        NSApp.terminate(nil)
    }

    // MARK: Game folder

    private func findGame() -> GameFiles? {
        if let path = defaults.string(forKey: "I76DataPath"), let files = try? GameFiles(folder: URL(fileURLWithPath: path)) { return files }
        return askForGame()
    }

    /// Another game folder, such as the Nitro Pack's instead of the original's. The app starts again with it, because
    /// everything it holds was made from the old one.
    @objc private func chooseGameFolder() {
        let before = defaults.string(forKey: "I76DataPath")
        guard askForGame() != nil, defaults.string(forKey: "I76DataPath") != before else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    /// The folder of the original or of the Nitro Pack. Each keeps its own trip, bookmarks and settings.
    private func askForGame() -> GameFiles? {
        while true {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.message = "Choose the folder of your Interstate '76 installation (the one with I76.ZFS), or of the Nitro Pack (with NITRO.ZFS)."
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            do {
                let files = try GameFiles(folder: url)
                defaults.set(url.path, forKey: "I76DataPath")
                return files
            } catch {
                let alert = NSAlert()
                alert.messageText = "This folder cannot be used."
                alert.informativeText = "\(error)"
                alert.runModal()
            }
        }
    }

    // MARK: Missions

    /// A mission on its own, with the car that it names. The trip is left as it is.
    private func open(mission name: String) {
        trip = nil
        let next = follower(of: name)
        play(name, car: defaults.string(forKey: "I76Car"), title: name, next: next.map { next in
            { [weak self] in
                guard let self else { return }
                self.playFilms([self.afterFilm]) { [weak self] in self?.open(mission: next) }
            }
        })
    }

    /// TRAINING on the main menu: the training mission A01 in the shell's car for it, vppa01 (0x10016a20); once it is
    /// won, the main menu again. The Nitro Pack's training is B01 in the same car (0x1000dbe0).
    private func openTraining() {
        trip = nil
        play(files?.edition == .nitro ? "B01" : "A01", car: "vppa01", title: "Training") { [weak self] in
            guard let self else { return }
            self.playFilms([self.afterFilm]) { [weak self] in self?.showMenus(.start) }
        }
    }

    /// The Nitro Pack's scenarios, from the game's own `addon\scenario.dat`; nil for the original game.
    private func scenarios() throws -> Scenarios? {
        guard let files, files.edition == .nitro else { return nil }
        return try Scenarios(files.read("scenario.dat"))
    }

    /// A driver of the Nitro Pack's SCENARIOS: the first of the driver's missions not won yet, in the first of its
    /// recommended cars that the game's files have. The game opens its Scenario Driver Entry Form here (picture 20),
    /// where any of the driver's missions and any recommended car can be chosen; this version does not draw that form
    /// yet. Once the mission is won it is kept as won (`TripStore.keepWon`) and the main menu shows again, as the game
    /// goes back to its form (message 0xc024 at 0x10001a52).
    private func openScenario(_ index: Int) {
        trip = nil
        do {
            guard let files, let scenarios = try scenarios(), scenarios.drivers.indices.contains(index) else { return }
            let driver = scenarios.drivers[index], won = store.wonMissions
            guard let mission = driver.missions.first(where: { !$0.won && !won.contains($0.mission) }) ?? driver.missions.first else { return }
            let car = mission.cars.lazy.compactMap { NitroCars.file($0.number, variant: $0.variant) }.first { files.contains($0) }
            play(mission.mission, car: car.map { String($0.dropLast(4)) }, title: "\(driver.name) – \(mission.title)") { [weak self] in
                guard let self else { return }
                do { try self.store.keepWon(mission.mission) } catch { self.report("The won mission could not be kept.", error) }
                self.playFilms([self.afterFilm]) { [weak self] in self?.showMenus(.start) }
            }
        } catch {
            report("The scenarios cannot be read.", error)
        }
    }

    /// ENTER AREA on the Scenario Driver Entry Form. Once the mission is won it is kept as won and the form shows again,
    /// as the game sends message 0xc024 after a won scenario mission (0x10001a52).
    private func playScenario(_ mission: String, car: String, title: String, driver: Int) {
        trip = nil
        formDriver = driver
        play(mission, car: car, title: title) { [weak self] in
            guard let self else { return }
            do { try self.store.keepWon(mission) } catch { self.report("The won mission could not be kept.", error) }
            self.playFilms([self.afterFilm]) { [weak self] in self?.showMenus(.start, at: .scenarioForm) }
        }
    }

    private func report(_ message: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "\(error)"
        alert.runModal()
    }

    /// The mission of the trip that comes next, with the car as the missions before have left it. If Skeeter still
    /// has field salvage to offer, the screens between the missions come first.
    private func open(_ trip: Trip) {
        guard trip.salvage.isEmpty else { return showShell(trip) }
        var trip = trip
        do {
            guard let files, let book = try partsBook() else { return }
            try trip.prepare(book)
            // Handed to the game as the shell hands it over, under the name of a file of its own.
            let made = try trip.files(files, book)
            self.trip = trip
            keep(trip)
            play(trip.mission, car: Trip.carFile, files: made, carried: trip.build,
                 title: "Trip, scene \(trip.scene) (\(trip.mission))") { [weak self] in self?.goOnWithTrip() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "The car of the trip cannot be built."
            alert.informativeText = "\(error)"
            alert.runModal()
        }
    }

    private func partsBook() throws -> PartsBook? {
        if let book { return book }
        guard let files else { return nil }
        let read = try PartsBook(files: files)
        book = read
        return read
    }

    /// The mission is won and the player wants to go on: the screens between the missions, then the next one.
    private func goOnWithTrip() {
        guard var trip, let files, let drive = view?.player?.drive else { return }
        let list = trip.mission.lowercased() + ".fsi"
        let missionParts = files.contains(list) ? Salvage.missionParts((try? files.read(list)) ?? []) : []
        trip.won(with: drive.car, found: drive.salvage, missionParts: missionParts, seed: .random(in: 1 ... .max), salvages: !playOptions.has(.noSalvage))
        self.trip = trip
        keep(trip)
        // The original writes the car's state, then plays the film (0x4041a6, 0x404265).
        playFilms([afterFilm]) { [weak self] in self?.tripGoesOn(trip) }
    }

    /// After the last mission of the trip and its film, the main menu.
    private func tripGoesOn(_ trip: Trip) {
        guard trip.isOver else { return showShell(trip) }
        self.trip = nil
        showMenus(.start)
    }

    /// The Field Salvage and the Build and Repair Form as the original's shell has them, drawn from DATABASE.MW2.
    private func showShell(_ trip: Trip) {
        // Not while the frame is drawn.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, let device = self.device, let files = self.files else { return }
            // A bookmark loaded while the screens are open replaces them, also a film or the menus.
            self.closeMenus()
            self.closeShell()
            self.dropFilm()
            do {
                guard let book = try self.partsBook() else { return }
                let art = try self.art ?? ShellArt(ShellDatabase(files.read(files.edition.shellDatabase)))
                self.art = art
                let workshop = try Workshop(trip: trip, book: book, art: art, managed: !self.playOptions.has(.noSalvage))
                let shell = try ShellView(device: device, workshop: workshop) { [weak self] outcome, trip in self?.shellAnswered(outcome, trip) }
                shell.escaped = { [weak self] in self?.openPad() }
                self.trip = workshop.trip
                self.view?.hold()
                self.shell = shell
                window.contentView = shell
                window.makeFirstResponder(shell)
                window.title = "Interstate '76 \u{2013} Trip, before scene \(trip.scene) (\(trip.mission))"
                self.snapshot(shell, device: device)
            } catch {
                let alert = NSAlert()
                alert.messageText = "The screens between the missions cannot be shown."
                alert.informativeText = "\(error)\n\nThe trip goes on without the field salvage."
                alert.runModal()
                var trip = trip
                trip.driveOn()
                self.open(trip)
            }
        }
    }

    private func shellAnswered(_ outcome: Workshop.Outcome?, _ trip: Trip) {
        self.trip = trip
        keep(trip)
        switch outcome {
        case .driveOn:
            closeShell()
            open(trip)
        case .saveBookmark: openPad(at: .saveBookmark)
        case nil: break
        }
    }

    /// The Options pad over the screens between the missions, or one of its pages.
    private func openPad(at page: Menus.Page = .options) {
        guard let trip, shell != nil else { return }
        showMenus(.trip(trip), at: page)
    }

    // MARK: Menus

    /// Test runs go without them unless asked for.
    private var showsMenus: Bool {
        if defaults.object(forKey: "I76Menu") != nil { return defaults.bool(forKey: "I76Menu") }
        if defaults.string(forKey: "I76MenuSnapshot") != nil { return true }
        return defaults.double(forKey: "I76RunFor") <= 0 && defaults.string(forKey: "I76GarageSnapshot") == nil && defaults.double(forKey: "I76Log") <= 0
    }

    /// The original's menus instead of what the window shows; at start the game and the screens between the missions
    /// are let go, between the missions they wait under the pad.
    private func showMenus(_ place: Menus.Place, at page: Menus.Page? = nil) {
        // Not while a frame is drawn.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, let device = self.device, let files = self.files else { return }
            self.dropFilm()
            self.view?.hold()
            if case .start = place { self.shell = nil }
            do {
                let art = try self.menuArt ?? MenuArt(ShellDatabase(files.read(files.edition.shellDatabase)), edition: files.edition)
                self.menuArt = art
                var menus = Menus(art: art, store: self.store, place: place, options: self.playOptions, settings: self.settings,
                                  resolutions: window.resolutions, controls: self.keyMap, standardControls: self.standardKeyMap)
                if files.edition == .nitro, let scenarios = try? self.scenarios() {
                    let won = self.store.wonMissions
                    menus.lastDriverIsOpen = scenarios.lastIsOpen(won: won)
                    let formArt = try self.formArt ?? ScenarioForm.Art(ShellDatabase(files.read(files.edition.shellDatabase)))
                    let cars = try self.nitroCars ?? ScenarioForm.Car.all(garage: PartsBook(files: files))
                    (self.formArt, self.nitroCars) = (formArt, cars)
                    menus.scenarios = (formArt, scenarios, won, cars)
                }
                if page == .scenarioForm { menus.openForm(driver: self.formDriver) } else if let page { menus.open(page) }
                let menu = try MenuView(device: device, menus: menus, isMute: self.defaults.bool(forKey: "I76Mute")) { [weak self] in self?.menuAnswered($0) }
                self.menu = menu
                window.contentView = menu
                window.makeFirstResponder(menu)
                window.subtitle = ""
                if case .start = place { window.title = files.edition.title }
                self.workMenus(menu, device: device)
            } catch {
                let alert = NSAlert()
                alert.messageText = "The menus cannot be shown."
                alert.informativeText = "\(error)"
                alert.runModal()
                if case .start = place { self.open(self.store.current.flatMap { $0.isOver ? nil : $0 } ?? Trip()) }
            }
        }
    }

    private func menuAnswered(_ outcome: Menus.Outcome) {
        switch outcome {
        case .newTrip:
            closeMenus()
            open(Trip())
        case .training:
            closeMenus()
            openTraining()
        case .scenario(let index):
            closeMenus()
            openScenario(index)
        case .playScenario(let mission, let car, let title, let driver):
            closeMenus()
            playScenario(mission, car: car, title: title, driver: driver)
        case .load(let trip):
            closeMenus()
            open(trip)
        case .back: closeMenus()
        case .leaveTrip:
            shell = nil
            trip = nil
            window?.title = files?.edition.title ?? Edition.original.title
        case .quit: NSApp.terminate(nil)
        case .notHere(let name): window?.subtitle = "\(name) is not in this version yet"
        case .hear(let name, let item):
            // At the level just chosen, as the game plays it (0x423540, 0x4235a0).
            let settings = menu?.menus.settings ?? self.settings
            levelSample?.stop()
            levelSample = (try? files?.sound(name)).flatMap { try? AVAudioPlayer(data: Data($0)) }
            levelSample?.volume = defaults.bool(forKey: "I76Mute") ? 0 : item == .voices ? settings.voiceVolume : settings.effectsVolume
            levelSample?.play()
        case .resize(let resolution): window?.show(resolution: resolution)
        case .controls(let map): view?.keyboard = Keyboard(map)
        }
    }

    /// Back to the screens between the missions if they wait, else to the game, which goes on only when a mission is
    /// opened.
    private func closeMenus() {
        guard menu != nil, let window else { return }
        menu = nil
        if let shell {
            window.contentView = shell
            window.makeFirstResponder(shell)
        } else if let view {
            window.contentView = view
            window.makeFirstResponder(view)
        }
    }

    /// For test runs: -I76MenuClicks, then -I76MenuSnapshot.
    private func workMenus(_ menu: MenuView, device: MTLDevice) {
        if isMenuClicksArmed, let script = defaults.string(forKey: "I76MenuClicks") {
            isMenuClicksArmed = false
            for step in script.split(separator: ";").map(String.init) where self.menu === menu {
                let numbers = step.trimmingCharacters(in: CharacterSet(charactersIn: "~^")).split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                switch step {
                case "return": menu.enter()
                case "escape": menu.escape()
                case _ where step.hasPrefix("key:"):
                    let name = String(step.dropFirst(4))
                    if let code = Key.names[name] ?? UInt16(name) { menu.press(macKey: code) } else { print("menu step \(step) not understood") }
                case _ where step.hasPrefix("time:"): menu.pass(Double(step.dropFirst(5)) ?? 0)
                case _ where numbers.count == 2 && step.hasPrefix("^"): menu.rightClick(x: numbers[0], y: numbers[1])
                case "erase": menu.type("\u{8}")
                case _ where step.hasPrefix("'"): menu.type(String(step.dropFirst()))
                case _ where numbers.count == 2: step.hasPrefix("~") ? menu.point(x: numbers[0], y: numbers[1]) : menu.press(x: numbers[0], y: numbers[1])
                default: print("menu step \(step) not understood")
                }
            }
            print("menus: \(menu.menus.page), name \"\(menu.menus.name)\"\(menu.menus.problem.map { ", problem \($0)" } ?? ""), "
                  + "settings \(menu.menus.settings.graphics) \(menu.menus.settings.audio), window \(window?.contentLayoutRect.size ?? .zero), "
                  + "keys \(KeyMap.actions.compactMap { action in menu.menus.controls[action].map { "\(action)=\($0)" } }.joined(separator: " "))")
        }
        guard let path = defaults.string(forKey: "I76MenuSnapshot") else { return }
        do {
            try menu.shell.write(width: 1280, height: 960, device: device, to: URL(fileURLWithPath: path))
            print("menus saved to \(path)")
            exit(0)
        } catch {
            print("the menus could not be saved: \(error)")
            exit(1)
        }
    }

    private func closeShell() {
        guard shell != nil, let window, let view else { return }
        shell = nil
        window.contentView = view
        view.goOn()
        window.makeFirstResponder(view)
    }

    /// For test runs: -I76GarageClicks on the first screens that open, then -I76GarageSnapshot.
    private func snapshot(_ shell: ShellView, device: MTLDevice) {
        if isGarageClicksArmed, let clicks = defaults.string(forKey: "I76GarageClicks") {
            isGarageClicksArmed = false
            for pair in clicks.split(separator: ";") {
                let numbers = pair.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if pair == "escape", self.shell === shell { return openPad() }
                if numbers.count == 2, self.shell === shell { shell.press(x: numbers[0], y: numbers[1]) }
            }
        }
        guard let path = defaults.string(forKey: "I76GarageSnapshot") else { return }
        do {
            try shell.shell.write(width: 1280, height: 960, device: device, to: URL(fileURLWithPath: path))
            print("garage saved to \(path)")
            exit(0)
        } catch {
            print("the garage could not be saved: \(error)")
            exit(1)
        }
    }

    private func keep(_ trip: Trip) {
        do {
            try store.keep(trip)
        } catch {
            FileHandle.standardError.write(Data("the trip could not be kept in \(store.folder.path): \(error)\n".utf8))
        }
    }

    /// - Parameter made: the game's files with those this version has made for the mission.
    private func play(_ name: String, car: String?, files made: GameFiles? = nil, carried: TripCar? = nil, title: String, next: (() -> Void)?) {
        closeMenus()
        closeShell()
        dropFilm()
        guard let files = made ?? files, let device, view != nil else { return }
        do {
            let scene = try MissionScene(name, files: files, car: car)
            let renderer = try SceneRenderer(device: device, scene: scene, files: files)
            let script = try script()
            let films = scene.mission.world.introVideos
            afterFilm = films.count > 1 ? films[1] : ""
            window?.title = "\(files.edition.title) – \(title)"
            for item in missionMenu.items { item.state = item.title == name ? .on : .off }
            // As in the original: the mission is loaded, its film plays, then it begins (0x403710).
            playFilms([films.first ?? ""]) { [weak self] in
                guard let self, let view = self.view else { return }
                view.isTrip = self.trip != nil
                view.show(scene, renderer, files: files, script: script, harm: self.defaults.string(forKey: "I76Harm"), inside: !self.defaults.bool(forKey: "I76Outside"),
                          isMute: self.defaults.bool(forKey: "I76Mute"), from: view.player == nil && self.defaults.double(forKey: "I76Log") > 0 ? self.logged(scene) : nil,
                          carried: carried, options: self.playOptions, settings: self.settings, next: next)
                view.goOn()
                self.workPad(view)
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Mission \(name) cannot be opened."
            alert.informativeText = "\(error)"
            alert.runModal()
        }
    }

    // MARK: Escape pad

    /// Lines of the pad that leave the mission.
    private func padAnswered(_ outcome: EscapePad.Outcome) {
        switch outcome {
        // The screens before this mission, which waits after them (the shell's 0xc01e).
        case .reconfigure:
            guard let trip else { return }
            view?.hold()
            showShell(trip)
        // The main menu; the trip waits before this mission, where Continue Trip takes it up (the shell's 0xc00e).
        case .abortMission: showMenus(.start)
        case .exitGame: NSApp.terminate(nil)
        case .resume, .replay, .hear: break
        }
    }

    /// For test runs: -I76PadClicks gives the game's view keys ("escape", "return", "up", "down", "left", "right", "tab",
    /// "space") and clicks the pad at points of the game's picture of 640 x 480, as events of the window, when the mission
    /// begins, or -I76PadAfter seconds later; -I76PadSnapshot writes the pad as its view draws it.
    private func workPad(_ view: GameView, hasWaited: Bool = false) {
        guard isPadClicksArmed, let script = defaults.string(forKey: "I76PadClicks"), let window else { return }
        let after = defaults.double(forKey: "I76PadAfter")
        guard after <= 0 || hasWaited else {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in self?.workPad(view, hasWaited: true) }
            return
        }
        isPadClicksArmed = false
        let codes: [String: UInt16] = ["escape": Key.escape, "return": Key.enter, "up": Key.up, "down": Key.down, "left": Key.left, "right": Key.right,
                                       "tab": Key.tab, "space": Key.space]
        for step in script.split(separator: ";").map(String.init) {
            let numbers = step.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if let code = codes[step] {
                let characters = step == "escape" ? "\u{1b}" : step == "return" ? "\r" : step == "tab" ? "\t" : step == "space" ? " " : ""
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
                    if type == .keyDown { view.keyDown(with: event) } else { view.keyUp(with: event) }
                }
            } else if numbers.count == 2 {
                let (origin, scale) = EscapePadPage.frame(in: view.pad.bounds.size)
                let point = view.pad.convert(NSPoint(x: origin.x + numbers[0] * scale, y: view.pad.bounds.height - origin.y - numbers[1] * scale), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                    // Where the window would send it.
                    let target = view.hitTest(view.convert(point, from: nil))
                    if type == .leftMouseDown { target?.mouseDown(with: event) } else { target?.mouseUp(with: event) }
                }
            } else {
                print("pad step \(step) not understood")
            }
        }
        let options = view.player?.options
        print("pad: \(view.pad.pad.map { "\($0.page), line \($0.selected)" } ?? "closed"), switches \(options?.switches.rawValue ?? -1), \(options?.difficulty.name ?? "-"), paused \(view.player?.isPaused ?? false), "
              + "settings \(view.settings.graphics) \(view.settings.audio), mirror \(view.player?.showsMirror ?? false), window \(window.contentLayoutRect.size)")
        guard let path = defaults.string(forKey: "I76PadSnapshot"), view.pad.isOpen else { return }
        let pad = view.pad
        guard let bitmap = pad.bitmapImageRepForCachingDisplay(in: pad.bounds) else { exit(1) }
        pad.cacheDisplay(in: pad.bounds, to: bitmap)
        do {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            print("pad saved to \(path), \(pad.bounds.size)")
            exit(0)
        } catch {
            print("the pad could not be saved: \(error)")
            exit(1)
        }
    }

    // MARK: Films

    /// The original plays them always; test runs leave them out unless asked for.
    private var playsFilms: Bool {
        if defaults.string(forKey: "I76FilmSnapshot") != nil { return true }
        if defaults.object(forKey: "I76Films") != nil { return defaults.bool(forKey: "I76Films") }
        return defaults.double(forKey: "I76RunFor") <= 0 && defaults.string(forKey: "I76GarageSnapshot") == nil && defaults.double(forKey: "I76Log") <= 0
    }

    /// Plays films of the smk folder one after the other instead of the game, then goes on. A film that the copy does
    /// not have, such as T14's preview.smk, is left out, as the original goes on when Smacker cannot open one
    /// (0x49a1fd). The game holds meanwhile; whatever comes next lets it go on.
    private func playFilms(_ names: [String], then next: @escaping () -> Void) {
        guard playsFilms, let files else { return next() }
        let found = names.filter { !$0.isEmpty && files.film($0) != nil }
        guard !found.isEmpty else { return next() }
        dropFilm()
        view?.hold()
        waitingFilms = (found, next)
        filmTurn += 1
        let turn = filmTurn
        // Not while a frame is drawn.
        DispatchQueue.main.async { [weak self] in
            if self?.filmTurn == turn { self?.playNextFilm() }
        }
    }

    private func playNextFilm() {
        guard let (names, next) = waitingFilms else { return }
        guard let name = names.first else {
            waitingFilms = nil
            if let window, let view {
                window.contentView = view
                window.makeFirstResponder(view)
            }
            return next()
        }
        waitingFilms = (Array(names.dropFirst()), next)
        guard let files, let device, let window, let url = files.film(name) else { return playNextFilm() }
        do {
            let smacker = try Smacker([UInt8](try Data(contentsOf: url, options: .alwaysMapped)))
            let film = try FilmView(device: device, film: smacker, name: name, isMute: defaults.bool(forKey: "I76Mute")) { [weak self] ended in
                DispatchQueue.main.async { [weak self] in self?.filmEnded(ended) }
            }
            self.film = film
            window.contentView = film
            window.makeFirstResponder(film)
            window.subtitle = ""
            snapshot(film)
        } catch {
            FileHandle.standardError.write(Data("film \(name) cannot be played: \(error)\n".utf8))
            playNextFilm()
        }
    }

    private func filmEnded(_ ended: FilmView) {
        // Something else took its place meanwhile.
        guard film === ended else { return }
        print("film \(ended.status) ended")
        filmFrames += ended.frames
        film = nil
        playNextFilm()
    }

    /// Ends the film that plays, and those waiting, without going on from them.
    private func dropFilm() {
        waitingFilms = nil
        filmTurn += 1
        guard let film else { return }
        self.film = nil
        filmFrames += film.frames
        film.end(telling: false)
    }

    private func snapshot(_ film: FilmView) {
        guard let path = defaults.string(forKey: "I76FilmSnapshot"), isFilmSnapshotArmed else { return }
        isFilmSnapshotArmed = false
        let seconds = defaults.object(forKey: "I76FilmSnapshotAt") != nil ? defaults.double(forKey: "I76FilmSnapshotAt") : 3
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak film] in
            guard let film, let device = film.device else { exit(1) }
            do {
                try film.picture.write(width: 1280, height: 960, device: device, to: URL(fileURLWithPath: path))
                print("film \(film.status) saved to \(path)")
                exit(0)
            } catch {
                print("the film could not be saved: \(error)")
                exit(1)
            }
        }
    }

    /// The story goes from T01 to T17, the single missions from S01 to S07.
    private func follower(of name: String) -> String? {
        guard let letter = name.first, let number = Int(name.dropFirst()) else { return nil }
        let next = String(format: "%@%02d", String(letter), number + 1)
        return "TS".contains(letter) && files?.missions.contains(next) == true ? next : nil
    }

    private func script() throws -> DriveScript? { try defaults.string(forKey: "I76Drive").map(DriveScript.init) }

    @objc private func openMission(_ sender: NSMenuItem) { open(mission: sender.title) }

    // MARK: Trip and bookmarks

    @objc private func newTrip() {
        if let current = trip ?? store.current, !current.isOver, current.scene > 1 {
            let alert = NSAlert()
            alert.messageText = "Begin a new trip?"
            alert.informativeText = "The trip under way is at scene \(current.scene). It stays only in the bookmarks that were saved of it."
            alert.addButton(withTitle: "New Trip")
            alert.addButton(withTitle: "Cancel")
            defer { view?.releaseKeys() }
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        open(Trip())
    }

    @objc private func continueTrip() {
        if let current = store.current, !current.isOver { open(current) }
    }

    @objc private func saveBookmark() {
        guard let trip, !trip.isOver else { return }
        // Between the missions it is the original's page.
        if shell != nil { return openPad(at: .saveBookmark) }
        defer { view?.releaseKeys() }
        let alert = NSAlert()
        alert.messageText = "Save Bookmark"
        alert.informativeText = shell == nil ? "The bookmark keeps the trip as it was when this mission began." : "The bookmark keeps the trip as it is now."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = "Scene \(trip.scene)."
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if store.hasBookmark(named: name) {
            let question = NSAlert()
            question.messageText = "Overwrite an existing bookmark?"
            question.informativeText = "There is already a bookmark called \u{201C}\(name)\u{201D}."
            question.addButton(withTitle: "Overwrite")
            question.addButton(withTitle: "Cancel")
            guard question.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            try store.save(trip, as: name, switches: playOptions.switches)
        } catch {
            let failure = NSAlert()
            failure.messageText = "The bookmark could not be saved."
            failure.informativeText = "\(error)"
            failure.runModal()
        }
    }

    @objc private func loadBookmark(_ sender: NSMenuItem) {
        guard listedBookmarks.indices.contains(sender.tag) else { return }
        let bookmark = listedBookmarks[sender.tag]
        var trip = bookmark.trip
        // As the Load Bookmark page: No Salv. Manag. comes with the bookmark.
        var options = playOptions
        if bookmark.switches?.contains(.noSalvage) == true {
            options.switches.insert(.noSalvage)
            trip.beginAfresh()
        } else {
            options.switches.remove(.noSalvage)
        }
        try? store.keep(options)
        open(trip)
    }

    /// The Play Options as last set on the pad; until then those of the installation's I76PLYR.DEF, as the original
    /// reads it at start (0x10016f70).
    private var playOptions: PlayOptions {
        store.playOptions ?? files.flatMap { try? $0.read($0.edition.playerFile) }.flatMap { PlayOptions(playerFile: $0) } ?? PlayOptions()
    }

    /// Graphic Detail and Audio Control in the same way (0x654b80).
    private var settings: Settings {
        store.settings ?? files.flatMap { try? $0.read($0.edition.playerFile) }.flatMap { Settings(playerFile: $0) } ?? Settings()
    }

    /// The actions' keys as Control Configuration last set them, else the game's own input.map, as the game reads it.
    private var keyMap: KeyMap { store.controls ?? gameKeyMap("input.map") ?? standardKeyMap }

    /// What RESTORE brings back: the game's keyboard.map (0x1000eec0).
    private var standardKeyMap: KeyMap { gameKeyMap("keyboard.map") ?? .standard }

    private func gameKeyMap(_ name: String) -> KeyMap? {
        (try? files?.read(name)).map { KeyMap(map: String(decoding: $0, as: UTF8.self)) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === bookmarkMenu else { return }
        menu.removeAllItems()
        listedBookmarks = store.bookmarks
        if listedBookmarks.isEmpty { menu.addItem(withTitle: "No Bookmarks", action: nil, keyEquivalent: "").isEnabled = false }
        for (i, bookmark) in listedBookmarks.enumerated() {
            let when = bookmark.saved.formatted(date: .abbreviated, time: .shortened)
            let item = menu.addItem(withTitle: "\(bookmark.name)   \(bookmark.trip.mission), \(when)", action: #selector(loadBookmark(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        return switch item.action {
        case #selector(saveBookmark): trip.map { !$0.isOver } ?? false
        case #selector(continueTrip): trip == nil && store.current.map { !$0.isOver } == true
        default: true
        }
    }

    // MARK: Menus

    private func makeMenus() {
        let main = NSMenu()
        func add(_ menu: NSMenu) {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        let app = NSMenu()
        app.addItem(withTitle: "About Interstate '76", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Controls", action: #selector(showControls), keyEquivalent: "?").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Choose Game Folder\u{2026}", action: #selector(chooseGameFolder), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Interstate '76", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Interstate '76", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app)
        let trip = NSMenu(title: "Trip")
        trip.addItem(withTitle: "New Trip", action: #selector(newTrip), keyEquivalent: "n").target = self
        trip.addItem(withTitle: "Continue Trip", action: #selector(continueTrip), keyEquivalent: "").target = self
        trip.addItem(.separator())
        trip.addItem(withTitle: "Save Bookmark\u{2026}", action: #selector(saveBookmark), keyEquivalent: "s").target = self
        let load = NSMenuItem(title: "Load Bookmark", action: nil, keyEquivalent: "")
        load.submenu = bookmarkMenu
        bookmarkMenu.delegate = self
        trip.addItem(load)
        add(trip)
        add(missionMenu)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f").keyEquivalentModifierMask = [.command, .control]
        add(window)
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    @objc private func showControls() {
        let alert = NSAlert()
        alert.messageText = "Controls"
        let keys = (view?.keyboard ?? Keyboard(keyMap)).list.map { "\($0.title): \($0.key)" }
        alert.informativeText = """
            As Control Configuration sets them (Options on the main menu, or Escape between missions). UpArrow and the \
            other arrows are the arrow keys, GreyUpArrow and the others the number pad's 8, 4, 6 and 2:

            \(keys.joined(separator: "\n"))

            Also: W A S D drive and U I O K look left, back, at the dash and right, unless the list above gives the key \
            an action that works.

            Kept as the original keeps them: F1 driver's seat, F2 view from outside, the key below Escape the rear mirror; \
            Delete back to the start; Space, Return or Escape skip a scene and close the notepad; any key puts the map away; \
            otherwise Escape opens the pad. Shift and Control hold back every action but the glances while they are down.

            Game controller: triggers for throttle and brake, left stick steers, A handbrake, X reverse, \
            right shoulder button fires, left one takes the next weapon, B links, control pad chooses targets, pressing the sticks uses the first two specials, \
            right stick looks around, Y changes the view, A skips scenes, Options opens the notepad, Menu back to the start
            """
        alert.runModal()
        view?.releaseKeys()
    }

    private func fillMissionMenu() {
        var group: Character?
        // Campaign first, then single missions, then the multiplayer maps.
        let order = "TSAM"
        func rank(_ name: String) -> Int { name.first.flatMap { order.firstIndex(of: $0) }.map { order.distance(from: order.startIndex, to: $0) } ?? 9 }
        for name in (files?.missions ?? []).sorted(by: { (rank($0), $0) < (rank($1), $1) }) {
            if let group, group != name.first { missionMenu.addItem(.separator()) }
            group = name.first
            missionMenu.addItem(withTitle: name, action: #selector(openMission(_:)), keyEquivalent: "").target = self
        }
    }

    // MARK: Snapshot

    private func log() {
        do {
            guard let path = defaults.string(forKey: "I76DataPath") else { throw FormatError.missingFile("-I76DataPath") }
            let scene = try MissionScene(defaults.string(forKey: "I76Mission") ?? "T01", files: try GameFiles(folder: URL(fileURLWithPath: path)), car: defaults.string(forKey: "I76Car"))
            print("problems \(scene.problems)")
            _ = logged(scene)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("log failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private func logged(_ scene: MissionScene) -> Drive? {
        MissionLog.run(scene, seconds: defaults.double(forKey: "I76Log"), after: defaults.string(forKey: "I76After").flatMap { Int($0) }, skips: defaults.bool(forKey: "I76Skip"),
                       traced: defaults.string(forKey: "I76Trace").flatMap { Int($0) }, losses: defaults.string(forKey: "I76Destroy"), fights: defaults.bool(forKey: "I76Fight"),
                       unhurt: defaults.bool(forKey: "I76Unhurt"))
    }

    private func snapshot(to url: URL, device: MTLDevice) {
        do {
            guard let path = defaults.string(forKey: "I76DataPath") else { throw FormatError.missingFile("-I76DataPath") }
            let clock = ContinuousClock(), start = clock.now
            let files = try GameFiles(folder: URL(fileURLWithPath: path))
            let opened = clock.now
            let scene = try MissionScene(defaults.string(forKey: "I76Mission") ?? "T01", files: files, car: defaults.string(forKey: "I76Car"))
            let built = clock.now
            let renderer = try SceneRenderer(device: device, scene: scene, files: files)
            let uploaded = clock.now
            var place: Transform?
            if let text = defaults.string(forKey: "I76Start") {
                let v = text.split(separator: ",").compactMap { Float($0) }
                guard v.count == 4 else { throw FormatError.corrupt("-I76Start needs four numbers") }
                place = Transform(aboutY: v[3] * .pi / 180)
                place?.columns.3 = SIMD4(v[0], v[1], v[2], 1)
            }
            var player = Player(scene, start: place, from: defaults.double(forKey: "I76Log") > 0 ? logged(scene) : nil, inside: !defaults.bool(forKey: "I76Outside"))
            if let harm = defaults.string(forKey: "I76Harm") { player?.harm(harm) }
            if var script = try script() {
                let keyboard = Keyboard(keyMap)
                var before: Set<UInt16> = []
                for _ in 0..<Int(script.duration * 60) {
                    let keys = script.next(1 / 60)
                    for key in keys.subtracting(before) {
                        if player?.isAsking == true, Key.goOn.contains(key) { player?.perform(.goOn) } else if let command = keyboard.commands[key] { player?.perform(command) }
                    }
                    player?.advance(1 / 60, keys: keyboard.driving(keys), triggers: keyboard.firing(keys), glance: keyboard.looking(keys))
                    before = keys
                }
                if let player { print("after the drive: \(player.status), at \(player.drive.car.pose.position), \(player.drive.impacts) impacts, \(player.drive.shotsFired) shots, \(player.drive.hits) hits, fire key \(keyboard.map["weapon_fire"] ?? "none")") }
            }
            var camera = player?.camera ?? Camera(behind: scene.playerStart), seat = player?.seat
            if let text = defaults.string(forKey: "I76Camera") {
                (camera, seat) = (Camera(), nil)
                let v = text.split(separator: ",").compactMap { Double($0) }
                guard v.count == 5 else { throw FormatError.corrupt("-I76Camera needs five numbers") }
                camera.position = SIMD3(v[0], v[1], v[2])
                camera.yaw = Float(v[3]) * .pi / 180
                camera.pitch = Float(v[4]) * .pi / 180
            }
            let size = (defaults.string(forKey: "I76SnapshotSize") ?? "1280x720").split(separator: "x").compactMap { Int($0) }
            guard size.count == 2, size.allSatisfy({ (16...8192).contains($0) }) else { throw FormatError.corrupt("-I76SnapshotSize needs WIDTHxHEIGHT") }
            let page = player?.page(hasNext: true).map { (NotepadPage(files: files, palette: scene.palette), $0) }
            // -I76PadClicks: the Escape pad over the picture, after these clicks at points of 640 x 480 or keys.
            var pad: (EscapePadPage, EscapePad)?
            let settings = store.settings ?? (try? files.read(files.edition.playerFile)).flatMap { Settings(playerFile: $0) } ?? Settings()
            renderer.graphics = settings
            if let steps = defaults.string(forKey: "I76PadClicks"),
               var model = player.map({ EscapePad(options: $0.options, settings: settings, isTrip: defaults.bool(forKey: "I76PadTrip")) }) {
                let keys: [String: EscapePad.Key] = ["escape": .escape, "return": .enter, "up": .previous, "down": .next, "tab": .next, "right": .more, "space": .more, "left": .less]
                var outcome: EscapePad.Outcome?
                for step in steps.split(separator: ";").map(String.init) where !steps.isEmpty {
                    let numbers = step.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    if let key = keys[step] {
                        outcome = model.key(key)
                    } else if numbers.count == 2 {
                        model.press(x: numbers[0] - EscapePad.origin.x, y: numbers[1] - EscapePad.origin.y)
                        outcome = model.release(x: numbers[0] - EscapePad.origin.x, y: numbers[1] - EscapePad.origin.y)
                    }
                    if let outcome { print("pad: \(outcome)") }
                }
                renderer.graphics = model.settings
                print("pad: \(model.page), line \(model.selected), switches \(model.options.switches.rawValue), \(model.options.difficulty.name), "
                      + "settings \(model.settings.graphics) \(model.settings.audio), resolution \(model.resolution)")
                let drawing = EscapePadPage(files: files, palette: scene.palette)
                if !drawing.hasPictures { print("pad: pictures missing") }
                if outcome == nil || outcome.map({ if case .hear = $0 { true } else { false } }) == true { pad = (drawing, model) }
            }
            try Snapshot.write(renderer, camera: camera, drive: player?.drive, seat: seat, page: page, pad: pad, size: SIMD2(size[0], size[1]), device: device, to: url)
            print("archive \(opened - start), scene \(built - opened), upload \(uploaded - built), picture \(clock.now - uploaded)")
            print("\(scene.instances.count) objects, problems \(scene.problems), missing pictures \(renderer.missingPictures)")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("snapshot failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
