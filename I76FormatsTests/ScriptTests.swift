import I76Formats
import I76World
import Testing
import simd

/// The scripts of the missions: the machine on small programs written here, and all missions of the game as they are.
struct ScriptTests {
    /// Writes a script with a single program, in the format of the mission files.
    private struct Program {
        private var actions: [String] = [], numbers: [Int32] = [], code: [(step: Int, value: Int)] = []
        var things: [String] = [], clips: [String] = [], paths: [[SIMD2<Float>]] = []

        private mutating func call(_ action: String, _ arguments: [Int32]) {
            for argument in arguments {
                code.append((5, numbers.count))
                numbers.append(argument)
            }
            if !actions.contains(action) { actions.append(action) }
            code.append((13, actions.firstIndex(of: action)!))
        }

        mutating func act(_ action: String, _ arguments: Int32...) { call(action, arguments) }

        /// Gives orders in every picture until a question is answered with yes.
        mutating func wait(until question: String, _ arguments: Int32..., meanwhile order: (String, [Int32])? = nil, also more: [(String, [Int32])] = []) {
            let start = code.count
            call(question, arguments)
            let choice = code.count
            code += [(9, choice + 2), (8, 0)]
            for order in (order.map { [$0] } ?? []) + more { call(order.0, order.1) }
            code.append((10, start))
            code[choice + 1].value = code.count
        }

        func script() throws -> Script {
            var bytes: [UInt8] = []
            func add(_ value: Int) { bytes += (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
            func add(_ value: Float) { add(Int(value.bitPattern)) }
            func add(_ text: String, _ length: Int) { bytes += Array(text.utf8) + [UInt8](repeating: 0, count: length - text.utf8.count) }
            func list<Item>(_ items: [Item], _ write: (Item) -> Void) { add(items.count); items.forEach(write) }
            list(actions) { add($0, 40) }
            list(things) { add($0, 40); add($0, 8) }
            list(clips) { add($0, 40) }
            list(paths) { points in add("path", 40); list(points) { add($0.x); add(Float(0)); add($0.y) } }
            // One program that gets all numbers as its arguments.
            precondition(numbers.count <= 40)
            add(1); add(0); add(numbers.count)
            for i in 0..<40 { add(i < numbers.count ? i : 0) }
            list(numbers) { add(Int($0)) }
            // Parameters lie below the frame of the program, whose own two places follow them.
            list(code.map { $0.step == 5 ? ($0.step, $0.value - numbers.count - 1) : $0 } + [(12, numbers.count)]) { add($0.0); add($0.1) }
            return try Script(bytes)
        }
    }

    private static func drive(_ program: Program, goals: [Assignment.Goal] = [], failures: [String] = [], clips: [Double] = [], others: [SceneCar] = [],
                              obstacles: Obstacles = Obstacles(), roads: [Mission.Road] = []) throws -> Drive {
        var assignment = Assignment()
        (assignment.goals, assignment.failures) = (goals, failures)
        let actors = program.things.indices.map { Actor.car($0) }
        return Drive(try CollisionTests.sceneCar(at: 2000), others: others, obstacles: obstacles, roads: roads,
                     script: SceneScript(try program.script(), assignment: assignment, actors: actors, clips: clips), on: try DrivingTests.ground())
    }

    private static func run(_ drive: inout Drive, _ seconds: Double, until: (Drive) -> Bool = { _ in false }) {
        let end = drive.time + seconds
        while drive.time < end, !until(drive) { drive.step(Controls()) }
    }

    // MARK: The machine

    @Test func aProgramCountsAndWaits() throws {
        var program = Program()
        // 0 + 1 + 1 - 1 = 1, then four seconds.
        program.act("rand", 7, 1)
        program.wait(until: "true")
        program.act("reveal", 2)
        program.wait(until: "isKeypress")
        program.act("success", 1)
        program.act("success", 2)
        program.act("fail", 2)
        program.act("successAll", 2)
        var drive = try Self.drive(program, goals: [.init("one"), .init("two", isHidden: true)])
        Self.run(&drive, 1)
        #expect(drive.notepad?.goals.map(\.isHidden) == [false, false] && drive.notepad?.goals.map(\.isReached) == [false, false])
        #expect(drive.notepad?.notes == 1 && drive.runningPrograms == 1)
        drive.pressKey()
        let pressed = drive.time
        Self.run(&drive, 5) { $0.outcome != nil }
        #expect(drive.outcome == .won && abs(drive.time - pressed - 2) < 0.15, "won after \(drive.time - pressed) s")
        #expect(drive.notepad?.goals.map(\.isReached) == [true, true] && drive.notepad?.goals.map(\.hasFailed) == [false, false] && drive.notepad?.notes == 3)
        #expect(drive.runningPrograms == 0 && drive.scriptProblems.isEmpty)
    }

    @Test func aLostMissionNamesItsReason() throws {
        var program = Program()
        program.things = ["user"]
        program.wait(until: "isDead", 0)
        program.act("failAllObj", 1, 2)
        var drive = try Self.drive(program, failures: ["too slow", "too dead"])
        Self.run(&drive, 3)
        #expect(drive.outcome == nil)
        drive.blowUp(car: 0)
        Self.run(&drive, 3)
        #expect(drive.outcome == .lost("too dead"))
    }

    @Test func brokenProgramsStopAndSayWhy() throws {
        var program = Program()
        program.act("juggle", 1)
        program.act("goto", 1)
        var drive = try Self.drive(program)
        Self.run(&drive, 1)
        #expect(drive.scriptProblems == ["goto with 1 arguments", "juggle"], "\(drive.scriptProblems)")
        #expect(throws: FormatError.self) { try Script([1, 0, 0, 0]) }
        #expect(throws: FormatError.self) { try Script([]) }
    }

    // MARK: Radio

    @Test func theRadioSpeaksOneAfterTheOther() throws {
        var program = Program()
        program.clips = ["first.wav", "second.wav", "urgent.wav", "idle.wav"]
        program.act("cb", 0)
        program.act("cb", 1)
        program.act("cbPrior", 3, 5)
        program.wait(until: "isKeypress")
        program.act("cbPrior", 2, 1)
        program.wait(until: "isCBEmpty")
        program.act("cbPrior", 3, 5)
        program.act("cb", 0)
        var drive = try Self.drive(program, clips: [2, 3, 1.5, 4]), heard: [(clip: String, from: Double)] = []
        func listen(_ seconds: Double) {
            Self.run(&drive, seconds) { drive in
                if let playing = drive.radio?.playing, playing.clip != heard.last?.clip { heard.append((playing.clip, drive.time)) }
                return false
            }
        }
        listen(4)
        #expect(heard.map(\.clip) == ["first.wav", "second.wav"] && abs(heard[1].from - 2) < 0.1, "what is only small talk waits for silence")
        drive.pressKey()
        listen(4)
        #expect(heard.map(\.clip) == ["first.wav", "second.wav", "urgent.wav", "first.wav"], "\(heard)")
        #expect(abs(heard[3].from - heard[2].from - 1.5) < 0.1, "nobody waits for small talk")
    }

    // MARK: Drivers

    /// 10 metres wide, along z. Drivers on the right side are at x 2002.55 on the way there and at 1997.45 on the way back.
    private static func road() -> Mission.Road {
        Mission.Road(surface: 0, edges: (0...40).map { (left: SIMD2<Float>(1995, 1990 + 10 * Float($0)), right: SIMD2<Float>(2005, 1990 + 10 * Float($0))) })
    }

    @Test func aDriverKeepsToTheRightLane() throws {
        var program = Program()
        program.things = ["user", "other"]
        program.paths = [[SIMD2(2000, 2350), SIMD2(2000, 2010)]]
        program.wait(until: "isArrived", 1, meanwhile: ("goto", [1, 0, 20]))
        program.act("success", 1)
        var drive = try Self.drive(program, goals: [.init("there and back")], others: [try CollisionTests.sceneCar(at: 2020)], roads: [Self.road()]), there: [Double] = [], back: [Double] = [], top: Float = 0
        Self.run(&drive, 60) { drive in
            let car = drive.otherCars[0], p = car.pose.position
            top = max(top, car.speed)
            if (2120...2280).contains(p.z) { if car.pose.forward.z > 0 { there.append(p.x) } else { back.append(p.x) } }
            return drive.notepad!.goals[0].isReached
        }
        print("measured: x \(there.min()!) to \(there.max()!) there, \(back.min()!) to \(back.max()!) back, at most \(top) m/s, \(drive.time) s")
        #expect(drive.notepad!.goals[0].isReached)
        #expect(there.allSatisfy { abs($0 - 2002.55) < 1 } && back.allSatisfy { abs($0 - 1997.45) < 1 })
        #expect(top > 19 && top < 21)
    }

    @Test func aDriverGoesAroundAHouse() throws {
        var program = Program()
        program.things = ["user", "other"]
        program.paths = [[SIMD2(2000, 2300)]]
        program.wait(until: "isArrived", 1, meanwhile: ("goto", [1, 0, 20]))
        program.act("success", 1)
        // 20 metres wide, right in the way at z 2000.
        var drive = try Self.drive(program, goals: [.init("there")], others: [try CollisionTests.sceneCar(at: 1900, x: 2001)], obstacles: Obstacles([CollisionTests.block(kind: 2)]))
        Self.run(&drive, 60) { $0.notepad!.goals[0].isReached }
        #expect(drive.notepad!.goals[0].isReached && drive.otherCars[0].condition.overall == 1, "at \(drive.otherCars[0].pose.position) after \(drive.time) s")
    }

    @Test func aDriverStaysBesideAnother() throws {
        var program = Program()
        program.things = ["user", "other"]
        program.paths = [[SIMD2(2000, 2900)]]
        for _ in 0..<3 { program.act("null") }
        program.wait(until: "isKeypress", meanwhile: ("goto", [0, 0, 20]))
        var second = Program()
        second.things = program.things
        second.wait(until: "isKeypress", meanwhile: ("follow", [1, 0, 0, 0, 4, -10]))
        // The player's car keeps its speed because the script drives it; the other one follows in a drive of its own.
        var leader = try Self.drive(program)
        Self.run(&leader, 10)
        #expect(abs(leader.car.speed - 20) < 1 && leader.car.pose.position.z > 2100, "\(leader.car.speed) m/s")
        var follower = try Self.drive(second, others: [try CollisionTests.sceneCar(at: 1950, x: 1990)])
        Self.run(&follower, 20)
        let gap = follower.otherCars[0].pose.position - follower.car.pose.position
        #expect(simd_distance(SIMD2(gap.x, gap.z), SIMD2(4, -10)) < 4 && follower.otherCars[0].speed < 0.5, "it stands at \(gap)")
    }

    // MARK: Fighting

    /// A car with weapons of the game: turrets on top, droppers at the back, the others in front.
    private static func armed(_ files: [String], at z: Float, x: Float = 2000, yaw: Float = 0) throws -> SceneCar {
        let weapons = try files.enumerated().map { n, file in
            let weapon = try WeaponDefinition(try TestData.files().read(file + ".gdf"))
            let aim: FittedWeapon.Aim = weapon.isTurret ? .turret : weapon.kind == .dropper ? .back : .front
            var mount = Transform(aboutY: aim == .back ? .pi : 0)
            mount.columns.3 = weapon.kind == .dropper ? SIMD4(0, 0.4, -2.5, 1) : SIMD4(0, 1, 1, 1)
            return FittedWeapon(weapon, row: n, aim: aim, mount: mount)
        }
        var start = Transform(aboutY: yaw)
        start.columns.3 = SIMD4(x, 100, z, 1)
        return SceneCar(name: "armed", spec: try DrivingTests.spec(), weapons: weapons, start: start)
    }

    @Test(.enabled(if: TestData.folder != nil)) func anAttackerComesAndShoots() throws {
        var program = Program()
        program.things = ["user", "enemy"]
        program.wait(until: "isKeypress", meanwhile: ("attack", [1, 0]))
        var drive = try Self.drive(program, others: [try Self.armed(["gmmedium"], at: 2300, yaw: .pi)]), closest = Double.infinity
        Self.run(&drive, 60) { drive in
            closest = min(closest, simd_distance(drive.otherCars[0].pose.position, drive.car.pose.position))
            return drive.car.condition.overall < 0.9
        }
        print("measured: \(drive.shotsFired) shots, \(drive.hits) hits, closest \(Int(closest)) m, player at \(drive.car.condition.overall) after \(drive.time) s, \(drive.tactic(of: 1) ?? "-")")
        // A machine gun reaches a car that stands still from far away.
        #expect(drive.shotsFired > 0 && closest < 290)
        #expect(drive.car.condition.overall < 0.9, "the player's car is hit")
    }

    @Test(.enabled(if: TestData.folder != nil)) func onlySoManyAttackThePlayerAtOnce() throws {
        var program = Program()
        program.things = ["user", "first", "second"]
        program.wait(until: "isKeypress", meanwhile: ("attack", [1, 0]), also: [("attack", [2, 0])])
        let others = [try Self.armed(["gmmedium"], at: 2200, x: 1990, yaw: .pi), try Self.armed(["gmmedium"], at: 2200, x: 2010, yaw: .pi)]
        var drive = try Self.drive(program, others: others), waited = false, together = 0
        Self.run(&drive, 20) { drive in
            waited = waited || drive.tactic(of: 1) == "waits" || drive.tactic(of: 2) == "waits"
            if drive.tactic(of: 1) != "waits", drive.tactic(of: 2) != "waits" { together += 1 }
            return false
        }
        #expect(waited && together < 10, "one of them waits while the other attacks")
        // The limit is raised before the orders are given.
        var more = Program()
        more.things = program.things
        more.act("setMaxAttackers", 0, 2)
        more.wait(until: "isKeypress", meanwhile: ("attack", [1, 0]), also: [("attack", [2, 0])])
        var both = try Self.drive(more, others: others), waits = 0
        Self.run(&both, 20) { drive in
            if drive.tactic(of: 1) == "waits" || drive.tactic(of: 2) == "waits" { waits += 1 }
            return false
        }
        print("measured: \(together) steps together with one at most, \(waits) steps of waiting with two")
        #expect(waits == 0)
    }

    @Test(.enabled(if: TestData.folder != nil)) func aGuardStaysAndShoots() throws {
        var program = Program()
        program.things = ["user", "guard"]
        program.wait(until: "isKeypress", meanwhile: ("guard", [1, 0]))
        var drive = try Self.drive(program, others: [try Self.armed(["tmmedium"], at: 2060, x: 2030)])
        let start = drive.otherCars[0].pose.position
        Self.run(&drive, 20) { $0.car.condition.overall < 0.95 }
        print("measured: \(drive.shotsFired) shots, player at \(drive.car.condition.overall) after \(drive.time) s")
        #expect(simd_distance(drive.otherCars[0].pose.position, start) < 1, "it does not move")
        #expect(drive.shotsFired > 0 && drive.car.condition.overall < 0.95)
    }

    /// The script names a film by its place among the clips; the app takes it and plays it (T05, T06).
    @Test func playMovieHandsTheFilmToTheApp() throws {
        var program = Program()
        program.clips = ["hello.wav", "Ang05f01.smk"]
        program.act("playMovie", 1)
        program.act("playMovie", 7)
        var drive = try Self.drive(program, clips: [2, 0])
        Self.run(&drive, 1)
        // Clip names are read in lower case.
        #expect(drive.takeFilm() == "ang05f01.smk")
        #expect(drive.takeFilm() == nil)
        #expect(drive.scriptProblems.isEmpty)
    }

    // MARK: The missions of the game

    /// Commands that this version does not carry out yet.
    private static let missing: [String: Set<String>] = ["T12": ["control", "driveControl"]]

    /// The player follows the first car and destroys every opponent who comes near. Nothing harms it, because it does
    /// not shoot back.
    private static func play(_ scene: MissionScene, _ seconds: Double, skips: Bool = false, _ each: (inout Drive) -> Void = { _ in }) throws -> Drive {
        var drive = try #require(Drive(scene)), chauffeur = Chauffeur(), near: [Int: Double] = [:]
        drive.isPlayerUnhurt = true
        // With Arcade Phys. the chauffeur takes the corners no faster than the wheels hold. Without it, it skids, falls
        // behind and in T16 stops behind a wreck 25 m short of where the first call comes.
        drive.apply(PlayOptions(switches: .arcade))
        while drive.time < seconds, drive.outcome == nil {
            if skips, drive.isInScene { drive.pressKey() }
            let prey = drive.opponents(within: 300).first
            drive.step(chauffeur.controls(in: drive, after: prey ?? 1))
            for i in drive.opponents(within: 60) {
                if drive.time - near[i, default: drive.time] > 3 { drive.blowUp(car: i) } else { near[i] = near[i] ?? drive.time }
            }
            each(&drive)
        }
        return drive
    }

    @Test(.enabled(if: TestData.folder != nil)) func everyMissionRunsItsScript() throws {
        let files = try TestData.files()
        var told = 0, heard = 0, won: [String] = [], lost: [String] = []
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            guard let script = scene.script else {
                #expect(name.hasPrefix("M"), "\(name) has no script")
                continue
            }
            told += 1
            for (thing, actor) in zip(script.script.things, script.actors) { #expect(actor != .nothing, "\(name): \(thing.name) is not there") }
            // The release itself lacks a few recordings.
            let silent = zip(script.script.clips, script.clips).filter { $0.1 == nil && !$0.0.hasSuffix(".smk") }.map(\.0)
            if !silent.isEmpty { print("measured: \(name) lacks the recordings \(silent)") }
            #expect(!script.assignment.goals.isEmpty && !script.assignment.failures.isEmpty || name == "A01", "\(name)")

            var messages: Set<Int> = []
            let drive = try Self.play(scene, 240) { drive in if let playing = drive.radio?.playing { messages.insert(playing.number) } }
            heard += messages.count
            let problems = Set(drive.scriptProblems).subtracting(Self.missing[name] ?? [])
            #expect(problems.isEmpty, "\(name): \(problems)")
            // In T08 the player has to find the way alone, and this one does not. T11 speaks first when a car comes near
            // the crash site; since enemy1 fights, this player chases it instead and stays away.
            #expect(!messages.isEmpty || name == "T08" || name == "T11", "\(name) is silent")
            for car in [drive.car] + drive.otherCars { #expect(car.pose.position.x.isFinite && car.speed < 150, "\(name)") }
            if case .won = drive.outcome { won.append(name) }
            if case .lost(let reason) = drive.outcome {
                lost.append(name)
                #expect(reason != nil, "\(name) is lost without a reason")
            }
        }
        print("measured: \(told) scripts, \(heard) messages, won \(won), lost \(lost)")
        #expect(told == 25)
        // Since the opponents fight, this player no longer wins S04: it chases one of them into a ravine.
        #expect(won.contains("T17"))
    }

    @Test(.enabled(if: TestData.folder != nil)) func theFirstMissionCanBeWonAndLost() throws {
        let scene = try MissionScene("T01", files: try TestData.files())
        // The way the story wants it: after Taurus, blow up the stand, kill the three at the diner.
        var plan: [(time: Double, thing: String)] = [(205, "fireworks"), (289, "enemy1"), (290, "enemy2"), (305, "enemy3")]
        var drive = try #require(Drive(scene)), chauffeur = Chauffeur(), scenes = 0, wasInScene = false
        #expect(drive.notepad?.goals.map(\.isHidden) == [true, true, true, true])
        while drive.time < 500, drive.outcome == nil {
            drive.step(chauffeur.controls(in: drive, after: 1))
            if drive.isInScene, !wasInScene { scenes += 1 }
            wasInScene = drive.isInScene
            #expect((drive.scene != nil) == drive.isInScene || drive.time < 0.1)
            if let next = plan.first, drive.time >= next.time { drive.destroy(next.thing); plan.removeFirst() }
        }
        #expect(drive.outcome == .won && scenes == 2, "after \(drive.time) s")
        #expect(drive.notepad?.goals.allSatisfy { $0.isReached && !$0.isHidden } == true)

        // Whoever stands still loses Taurus.
        drive = try #require(Drive(scene))
        Self.run(&drive, 200) { $0.outcome != nil }
        #expect(drive.outcome == .lost("See, you have to keep up with Taurus, otherwise you lose him."), "after \(drive.time) s")
        // A key ends the intro.
        drive = try #require(Drive(scene))
        Self.run(&drive, 2)
        #expect(drive.isInScene)
        drive.pressKey()
        Self.run(&drive, 1)
        #expect(!drive.isInScene && drive.notepad?.goals[0].isHidden == false)
        // Whoever dies has lost.
        drive.blowUp(car: 0)
        Self.run(&drive, 20) { $0.outcome != nil }
        guard case .lost(.some) = drive.outcome else { Issue.record("\(String(describing: drive.outcome))"); return }
    }

    @Test(.enabled(if: TestData.folder != nil)) func taurusRecitesEveryPoem() throws {
        // T08 begins in silence.
        var drive = try #require(Drive(try MissionScene("T08", files: try TestData.files()))), heard: [String] = []
        Self.run(&drive, 6)
        for _ in 0..<15 {
            drive.askForPoem()
            let first = drive.radio?.playing?.number
            drive.askForPoem()
            #expect(first != nil && drive.radio?.playing?.number == first)
            Self.run(&drive, 120) { drive in
                if let clip = drive.radio?.playing?.clip, clip != heard.last { heard.append(clip) }
                return drive.radio?.playing == nil
            }
        }
        let poems = heard.filter { $0.hasPrefix("posta") }
        #expect(heard.count == 45 && poems.count == 15 && Set(poems).count == 15 && heard.count(where: { $0 == "gdsgc40.wav" }) == 15, "\(heard)")
    }

    @Test(.enabled(if: TestData.folder != nil)) func soundsAreUnpacked() throws {
        let files = try TestData.files(), pencil = try SoundClip(try files.sound("cnote"))
        #expect(abs(pencil.duration - 0.85) < 0.02 && pencil.samplesPerSecond == 11025 && pencil.bitsPerSample == 8 && pencil.channels == 1)
        #expect(throws: (any Error).self) { try files.sound("no such sound") }
    }

    @Test(.enabled(if: TestData.folder != nil)) func gatesSlideOpenAndShut() throws {
        // S06, S07, T07, T10 and T12 have some; the way lies along the building's own axes.
        let files = try TestData.files()
        var found: [String: Int] = [:]
        for name in ["S06", "S07", "T07", "T10", "T12"] {
            let scene = try MissionScene(name, files: files)
            found[name] = scene.gates.count
            for gate in scene.gates { #expect((6...11).contains(simd_length(gate.way)) && (0.5...6).contains(gate.time), "\(name): \(gate.way) in \(gate.time) s") }
        }
        print("measured: gates \(found)")
        #expect(found.values.allSatisfy { $0 > 0 })
    }
}
