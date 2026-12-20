import Foundation
import I76World
import simd

/// Runs a mission without a picture and prints what its script does, for tests.
@MainActor
enum MissionLog {
    /// - Parameters:
    ///   - leader: the car that the player follows, as a place in the drive's list. Without one the player stands still.
    ///   - skips: presses a key in every scene.
    ///   - traced: a car whose way is printed every two seconds.
    ///   - losses: things to destroy and when, such as "200:barn,230:enemy1".
    ///   - fights: the player follows opponents who are near, and those within 60 metres explode after three seconds.
    ///   - unhurt: nothing harms the player's car.
    /// - Returns: the state at the end.
    @discardableResult
    static func run(_ scene: MissionScene, seconds: Double, after leader: Int?, skips: Bool, traced: Int?, losses: String?, fights: Bool, unhurt: Bool = false) -> Drive? {
        guard var drive = Drive(scene) else {
            print("nobody can drive in this mission")
            return nil
        }
        drive.isPlayerUnhurt = unhurt
        let names = Dictionary(zip(scene.script?.actors ?? [], scene.script?.script.things.map(\.name) ?? []), uniquingKeysWith: { a, _ in a })
        func name(_ car: Int) -> String { names[.car(car)] ?? "car \(car)" }
        func place(_ p: SIMD3<Double>) -> String { "\(Int(p.x)) \(Int(p.z))" }
        func say(_ text: String) { print(String(format: "%6.1f  ", drive.time) + text) }
        var chauffeur = Chauffeur(), message = 0, inScene = false, goals = drive.notepad?.goals ?? [], orders: [String?] = [], lost: Set<Int> = [], problems = 0
        var planned: [(time: Double, thing: String)] = []
        for entry in (losses ?? "").split(separator: ",") {
            let halves = entry.split(separator: ":")
            if halves.count == 2, let time = Double(halves[0]) { planned.append((time, String(halves[1]))) }
        }
        var near: [Int: Double] = [:], gone: [Int: Float] = [:], places: [Int: SIMD3<Double>] = [:], tactics: [String?] = [], health = 10
        let start = ContinuousClock.now
        for goal in goals { say("goal: \(goal.text)\(goal.isHidden ? " (hidden)" : "")") }
        for (i, car) in ([drive.car] + drive.otherCars).enumerated() where !car.armament.weapons.isEmpty {
            say("\(name(i)) carries " + car.armament.weapons.map { "\($0.definition.name) (\($0.fitted.aim), \($0.ammunition))" }.joined(separator: ", "))
        }
        while drive.time < seconds, drive.outcome == nil {
            if skips, drive.isInScene { drive.pressKey() }
            let prey = fights ? drive.opponents(within: 300).first : nil
            drive.step((prey ?? leader).map { chauffeur.controls(in: drive, after: $0) } ?? Controls())
            while let next = planned.first, drive.time >= next.time {
                say("the player destroys \(next.thing)")
                drive.destroy(next.thing)
                planned.removeFirst()
            }
            if fights {
                for i in drive.opponents(within: 60) {
                    if drive.time - near[i, default: drive.time] > 3 { drive.blowUp(car: i) } else { near[i] = near[i] ?? drive.time }
                }
            }
            if let playing = drive.radio?.playing, playing.number != message {
                message = playing.number
                say("radio: \(playing.clip), \(String(format: "%.1f", playing.duration)) s")
            }
            if drive.isInScene != inScene {
                inScene = drive.isInScene
                say(inScene ? "a scene begins" : "the scene ends")
            }
            for (old, new) in zip(goals, drive.notepad?.goals ?? []) where old != new { say("goal \(new.isReached ? "reached" : new.hasFailed ? "failed" : "shown"): \(new.text)") }
            goals = drive.notepad?.goals ?? []
            let cars = [drive.car] + drive.otherCars, now = cars.indices.map { drive.order(of: $0) }
            for i in now.indices where now[i] != (orders.indices.contains(i) ? orders[i] : nil) {
                say("\(name(i)) at \(place(cars[i].pose.position)), \(Int(cars[i].speed)) m/s: \(now[i] ?? "no orders")")
            }
            orders = now
            let fighting = cars.indices.map { drive.tactic(of: $0) }
            for i in fighting.indices where fighting[i] != nil && fighting[i] != (tactics.indices.contains(i) ? tactics[i] : nil) {
                say("\(name(i)) at \(place(cars[i].pose.position)), \(Int(simd_distance(cars[i].pose.position, drive.car.pose.position))) m from the player: \(fighting[i]!)")
            }
            tactics = fighting
            if Int(drive.car.condition.overall * 10) < health {
                health = Int(drive.car.condition.overall * 10)
                say("the player's car is at \(health * 10) percent, \(drive.shotsFired) shots so far")
            }
            if Int(drive.time * 60 + 0.5) % 900 == 0 {
                for i in cars.indices {
                    let here = cars[i].pose.position
                    if let old = places[i], simd_distance(old, here) < 8, let order = now[i], order.hasPrefix("drive") || order.hasPrefix("evade") || order.hasPrefix("race"), cars[i].condition.end == nil {
                        say("STUCK: \(name(i)) at \(place(here)), \(order), \(drive.way(of: i))")
                    }
                    places[i] = here
                }
            }
            if let traced, cars.indices.contains(traced), Int(drive.time * 60 + 0.5) % 120 == 0 {
                let car = cars[traced], c = car.controls
                say("  \(name(traced)) at \(place(car.pose.position)), \(Int(car.speed)) m/s, pedal \(String(format: "%.2f, wheel %.2f", c.throttle, c.steering)), \(car.selector), \(drive.way(of: traced))")
            }
            for i in cars.indices where cars[i].condition.end != nil && lost.insert(i).inserted { say("\(name(i)) is lost") }
            for (i, thing) in (scene.script?.actors ?? []).enumerated() where gone[i] != drive.health(ofThing: i) {
                let now = drive.health(ofThing: i)
                if case .car = thing, now > 0 { continue }
                if let old = gone[i], old != now { say("\(scene.script!.script.things[i].name): \(Int(now * 100)) percent") }
                gone[i] = now
            }
            for problem in drive.scriptProblems.dropFirst(problems) { say("PROBLEM: \(problem)") }
            problems = drive.scriptProblems.count
        }
        say("the end: \(drive.outcome.map { "\($0)" } ?? "still running"), \(drive.runningPrograms) programs, player at \(place(drive.car.pose.position))")
        for (i, car) in drive.otherCars.enumerated() { say("  \(name(i + 1)) at \(place(car.pose.position)), \(Int(car.speed)) m/s, \(drive.order(of: i + 1) ?? "no orders")") }
        print("shots \(drive.shotsFired), hits \(drive.hits), player at \(Int(drive.car.condition.overall * 100)) percent")
        print("took \(ContinuousClock.now - start)")
        return drive
    }
}
