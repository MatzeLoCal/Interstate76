import I76Formats
import simd

/// What a driver who fights knows about the one it fights.
struct Opponent: Sendable {
    var pose: Pose
    var velocity: SIMD3<Float>
    /// A car. Buildings and helicopters are fought like a car that never looks back.
    var isCar: Bool
    /// Drives backwards, so that what it has in front of it is behind the car (0x4680a0).
    var isReversing = false
    var radius: Float = 2
    /// Another one may attack it (0x40ac00). Only the player is shared out like that.
    var hasRoom = true
}

/// One way of fighting of the original's drivers and how long it lasts: the states 1 to 15 of the table at 0x4c3e50.
/// The rules are in Claude/Docs/FIGHTING.md.
struct Fight: Sendable {
    /// The number of the state; 0 before the first choice.
    var tactic = 0
    /// Seconds until the tactic is over (+0xa82c).
    var left: Float = 0
    /// It counts among those who attack its target (+0xa998).
    var isAttacking = false
    /// It hangs back because enough others attack (state 28), and whether it comes closer meanwhile (+0xa9a0).
    var waits = false
    var closesIn = false
    var waitLeft: Float = 0
    /// Tactic 9 first gets away from the target (+0xa97c).
    var backsOff = false

    /// The way the car looks, in radians clockwise from the z axis; backwards while it reverses (0x4680a0).
    static func heading(_ pose: Pose, reversing: Bool = false) -> Float {
        let forward = reversing ? -pose.forward : pose.forward
        return atan2(forward.x, forward.z)
    }

    /// From one place to another, in the same measure (0x469210).
    static func bearing(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Float { Float(atan2(b.x - a.x, b.z - a.z)) }

    /// One of eight directions around a heading: 0 is ahead, 2 to the right, 4 behind, 6 to the left (0x458a30).
    static func sector(heading: Float, bearing: Float) -> Int {
        var angle = bearing - heading
        if angle < 0 { angle += 2 * .pi }
        angle = angle > 5.89049 ? angle - 5.89049 : angle + 0.392699
        return min(Int(angle * 1.27324), 7)
    }

    /// An angle between -pi and pi (0x417e50).
    static func wrapped(_ angle: Float) -> Float { remainder(angle, 2 * .pi) }
}

/// The tables of the original that say how its drivers fight.
enum Tactics {
    /// Why a tactic ends (the functions at +0x90 of each state).
    enum Condition: Sendable {
        case start
        /// A shot has hit (0x41c2c0).
        case wasHit
        /// Its time is over (0x41cc00).
        case timeUp
        /// The target has stopped close by (0x416ed0).
        case targetStopsNear
        /// A building that it attacks is close (0x41f860).
        case closeToThing
        /// Those of the war on the road (0x416cd0, 0x417490) and of turning around (0x41ec20), which this version does
        /// not have yet.
        case roadEnds, roadSplits, turnedAround
    }

    struct Exit: Sendable {
        let condition: Condition
        let alternatives: [Int]
        /// For each aggression from 0 to 4.
        let weights: [[Int]]

        init(_ condition: Condition, _ alternatives: [Int], _ weights: [[Int]]) {
            (self.condition, self.alternatives, self.weights) = (condition, alternatives, weights)
        }
    }

    /// Where a tactic can go when it ends (the records from +0x90 of each state), with the weights for each aggression.
    static let exits: [Int: [Exit]] = [
        0: [Exit(.start, [1, 3, 10, 6, 9, 8], [[10, 50, 0, 25, 50, 1], [4, 60, 1, 25, 70, 1], [3, 70, 2, 15, 80, 1], [2, 80, 3, 10, 90, 1], [1, 90, 5, 50, 100, 1]])],
        1: [Exit(.wasHit, [14, 11, 8], [[100, 0, 1], [100, 8, 1], [100, 5, 1], [100, 1, 1], [100, 0, 1]]),
            Exit(.timeUp, [2, 3, 1, 6, 8], [[0, 90, 10, 1, 1], [20, 80, 5, 1, 1], [40, 60, 4, 1, 1], [60, 40, 2, 1, 1], [50, 50, 1, 1, 1]]),
            Exit(.roadEnds, [4, 5, 6, 13, 9, 8], [[5, 20, 17, 10, 50, 1], [5, 14, 9, 8, 50, 1], [5, 16, 13, 5, 50, 1], [5, 20, 16, 2, 100, 1], [5, 8, 16, 1, 150, 1]])],
        2: [Exit(.timeUp, [1, 3, 6, 5, 8], [[10, 50, 1, 1, 1], [10, 70, 1, 1, 1], [10, 90, 1, 1, 1], [10, 110, 1, 1, 1], [10, 130, 1, 1, 1]]),
            Exit(.roadEnds, [4, 5, 6, 8, 13, 9], [[2, 12, 17, 1, 10, 50], [2, 14, 13, 1, 7, 50], [2, 6, 8, 1, 5, 100], [2, 6, 12, 20, 2, 150], [2, 6, 16, 30, 1, 300]])],
        3: [Exit(.wasHit, [14, 11, 8], [[10, 0, 1], [10, 8, 1], [10, 5, 1], [10, 1, 1], [10, 0, 1]]),
            Exit(.timeUp, [1, 3, 4, 5, 6, 8, 13, 9], [[1, 20, 2, 2, 4, 1, 4, 50], [1, 20, 2, 4, 6, 1, 4, 50], [1, 20, 2, 6, 8, 1, 1, 150], [1, 20, 2, 6, 12, 20, 0, 200], [1, 30, 2, 6, 16, 30, 0, 300]]),
            Exit(.roadEnds, [4, 5, 6, 13, 9, 8], [[5, 25, 17, 10, 50, 1], [5, 14, 9, 8, 50, 1], [5, 16, 13, 5, 50, 1], [5, 20, 16, 2, 100, 1], [5, 8, 16, 1, 150, 1]]),
            Exit(.targetStopsNear, [4, 5, 6, 13, 9, 8], [[5, 25, 17, 10, 50, 1], [5, 14, 9, 8, 50, 1], [5, 16, 13, 5, 50, 1], [5, 20, 16, 2, 100, 1], [5, 8, 16, 1, 150, 1]])],
        4: [Exit(.wasHit, [14, 11, 8], [[10, 10, 1], [10, 8, 1], [10, 5, 1], [10, 1, 1], [10, 0, 1]]),
            Exit(.timeUp, [1, 3, 10, 4, 5, 6, 8, 14, 13, 9], [[2, 2, 0, 3, 6, 4, 1, 0, 3, 50], [2, 4, 9, 2, 8, 6, 1, 6, 6, 50], [2, 8, 32, 2, 10, 8, 2, 8, 2, 150], [2, 16, 50, 2, 25, 12, 4, 20, 1, 200], [2, 42, 100, 2, 8, 16, 5, 30, 1, 300]])],
        5: [Exit(.wasHit, [14, 11, 8], [[10, 10, 1], [10, 8, 1], [10, 5, 1], [10, 1, 1], [10, 0, 1]]),
            Exit(.timeUp, [1, 3, 10, 4, 5, 6, 8, 14, 13, 9], [[2, 2, 0, 2, 15, 10, 1, 0, 4, 50], [2, 4, 9, 2, 12, 6, 1, 1, 7, 50], [2, 8, 10, 2, 8, 8, 1, 2, 5, 150], [2, 16, 30, 2, 4, 12, 5, 20, 3, 200], [2, 42, 80, 2, 8, 16, 20, 30, 1, 300]]),
            Exit(.closeToThing, [14], [[1], [1], [1], [1], [1]])],
        6: [Exit(.wasHit, [14, 11, 8], [[10, 0, 1], [10, 8, 1], [10, 5, 1], [10, 1, 1], [10, 0, 1]]),
            Exit(.timeUp, [1, 3, 10, 4, 5, 6, 8, 14, 13, 9], [[2, 2, 0, 2, 12, 4, 1, 0, 8, 50], [2, 4, 9, 2, 10, 6, 1, 1, 7, 50], [2, 8, 10, 2, 8, 8, 1, 2, 5, 150], [2, 16, 30, 5, 12, 5, 5, 20, 3, 200], [2, 42, 80, 5, 8, 5, 20, 30, 1, 300]]),
            Exit(.closeToThing, [14], [[1], [1], [1], [1], [1]])],
        8: [Exit(.wasHit, [14, 11, 8], [[10, 0, 1], [10, 8, 1], [10, 5, 1], [10, 1, 1], [10, 0, 1]]),
            Exit(.timeUp, [1, 3, 10, 4, 5, 6, 8, 14, 13, 9], [[2, 2, 0, 2, 15, 4, 1, 0, 4, 50], [2, 4, 9, 2, 10, 6, 1, 1, 7, 50], [2, 8, 20, 2, 8, 8, 1, 1, 5, 150], [2, 16, 80, 2, 20, 12, 1, 20, 3, 200], [2, 42, 50, 2, 8, 16, 1, 30, 1, 300]]),
            Exit(.closeToThing, [14], [[1], [1], [1], [1], [1]])],
        9: [Exit(.wasHit, [14, 11, 8], [[10, 0, 1], [10, 8, 1], [10, 5, 1], [10, 1, 1], [10, 0, 1]]),
            Exit(.timeUp, [1, 3, 4, 5, 6, 8, 13], [[2, 2, 2, 15, 4, 1, 4], [2, 4, 2, 12, 6, 1, 4], [2, 8, 2, 8, 8, 1, 1], [2, 16, 2, 12, 12, 20, 1], [2, 42, 2, 8, 16, 30, 1]])],
        10: [Exit(.timeUp, [4, 5, 6, 1, 3, 9], [[2, 10, 2, 50, 10, 500], [2, 6, 4, 40, 20, 600], [2, 8, 8, 30, 30, 700], [2, 16, 16, 20, 40, 800], [2, 8, 32, 3, 50, 900]]),
             Exit(.roadSplits, [4, 5, 6, 1, 3, 9], [[2, 10, 2, 50, 10, 500], [2, 8, 4, 40, 20, 600], [2, 8, 8, 30, 30, 700], [2, 16, 16, 20, 40, 800], [2, 8, 32, 10, 50, 900]])],
        11: [Exit(.timeUp, [4, 6, 1, 3, 8], [[2, 10, 1, 50, 1], [2, 20, 2, 40, 1], [2, 30, 3, 30, 1], [2, 40, 4, 20, 1], [2, 50, 5, 10, 1]])],
        12: [Exit(.turnedAround, [4, 6, 1, 3, 9], [[5, 10, 1, 50, 20], [4, 20, 2, 40, 20], [3, 30, 3, 30, 20], [2, 40, 4, 20, 20], [1, 50, 5, 10, 20]]),
             Exit(.timeUp, [4, 6, 1, 3, 8], [[5, 10, 1, 50, 1], [4, 20, 2, 40, 1], [3, 30, 3, 30, 1], [2, 40, 4, 20, 1], [1, 50, 5, 10, 1]])],
        13: [Exit(.timeUp, [4, 6, 1, 3, 8], [[5, 10, 1, 50, 1], [4, 20, 2, 40, 1], [3, 30, 3, 30, 1], [2, 40, 4, 20, 1], [1, 50, 5, 10, 1]])],
        14: [Exit(.timeUp, [4, 6, 3, 1, 3, 9, 8], [[5, 10, 30, 5, 10, 300, 1], [4, 20, 40, 4, 20, 300, 1], [3, 30, 30, 3, 30, 300, 1], [2, 40, 20, 2, 40, 300, 1], [1, 50, 10, 1, 50, 300, 1]])],
    ]

    /// The moves of 0x420520 by way of fighting, distance, where the target is seen from the car and where the car is
    /// seen from the target: one hexadecimal digit each (the table at 0x4ed020).
    private static let moves: [UInt8] = Array((
        "5555555555455555334444443222200073224001122200001444444155555545" +
        "5555555555455555334444442222200072224000022200001444444155555545" +
        "5555555555445555334444442244400072224000022244401444444155555445" +
        "5555555555445555334444443322420172224000130000011444444155555445" +
        "5555555555445555334444442222222232224000000000001444444155555445" +
        "71866683aa4886633388888822888000732280010222888018888881a166668a" +
        "71866680aa8666633388888822888800732280010228888018886681a166668a" +
        "71666663aa8666633388888822444400732444010224444014446641a166664a" +
        "71566653aa5556633344444422444400732444010224444014446641a166665a" +
        "5555555555555555334444442244440073244401022444401444444155555555" +
        "72220000aaaaaaaa3322223332222223b00042221100000011110001aaaaaaaa" +
        "73330111aaaaaaaa3222223333222223b00042221100000011110001aaaaaaaa" +
        "a335551133333a333322223332222223b00042221100000011110001111a1111" +
        "a3555551333333333322223332222223b0004222110000001111000111111111" +
        "5555555555446555334444442222222232224000000000001444444155556445" +
        "886666888a4886683388888822888000732280010222888018888881a166888a" +
        "8886668888866668338888882288880072228000022888801888668188666688" +
        "6666666666866666224444442244440072244400022444400444664066666646" +
        "6656665666565666224444442244440072244401022444400444664066665656" +
        "5555555555555555224444442244440072244400022444400444444055555555" +
        "7000722200000000111111111111111173337111333333333333333333333333" +
        "7000722200000000111111111111111173337111333333333333333333333333" +
        "7000722200000000111111111111111173337111333333333333333333333333" +
        "5566666555446655334444443322420172224000130000011444444155566445" +
        "5555555555446555334444442222222232224000000000001444444155556445").utf8)

    /// - Parameters:
    ///   - mode: the way of fighting, 0 to 4.
    ///   - distance: in metres.
    static func move(mode: Int, distance: Float, seen: Int, seenFrom: Int) -> Int {
        let band = distance < 24 ? (distance < 9 ? 0 : 1) : distance < 200 ? (distance < 60 ? 2 : 3) : 4
        let digit = moves[(5 * mode + band) * 64 + seen * 8 + seenFrom]
        return Int(digit <= 57 ? digit - 48 : digit - 87)
    }
}

extension Driver {
    /// The weapons that the car can bring to bear, which some tactics need.
    struct Arms: Sendable {
        /// A weapon pointing ahead with ammunition left (0x41c3b0).
        var forward = false
        /// A mortar, or a missile that is fired from a distance, with ammunition left (0x41c450).
        var distant = false
        /// The speed of the shots of the first weapon pointing ahead (+0xa74c).
        var shotSpeed: Float?

        init(_ armament: Armament) {
            for weapon in armament.weapons where weapon.works && weapon.ammunition > 0 && weapon.fitted.row != nil {
                if weapon.fitted.aim == .front {
                    forward = true
                    if shotSpeed == nil { shotSpeed = weapon.definition.projectile.topSpeed }
                }
                let kind = weapon.definition.kind
                if kind == .mortar || kind == .missile && Driver.isFiredFromAfar(weapon.definition) { distant = true }
            }
        }
    }

    /// The missiles that are fired when the target is in front, wherever the shots will be (0x418256).
    static func isFiredFromAfar(_ weapon: WeaponDefinition) -> Bool { (1...4).contains(weapon.number) || (101...103).contains(weapon.number) }

    // MARK: Choosing

    /// What the driver of 0x412830 does once per step while it fights.
    mutating func fight(_ car: Car, _ target: Opponent, in world: Surroundings, _ dt: Float) {
        let distance = Float(simd_distance(car.pose.position, target.pose.position)), arms = Arms(car.armament)
        fight.left -= dt
        if fight.tactic == 0 {
            choose(Tactics.exits[0]![0], target, distance, arms)
        } else if let exit = Tactics.exits[fight.tactic]?.first(where: { holds($0.condition, target, distance) }) {
            choose(exit, target, distance, arms)
        }
        wasShot = false

        // Enough others attack the player: it waits at a distance until one of them gives up (0x41e600 and 0x41e640).
        if !fight.waits, !target.hasRoom { beginWaiting(distance) }
        if fight.waits, target.hasRoom { fight.waits = false }
        if fight.waits { return wait(car, target, distance, in: world, dt) }

        // Far away it looks for a road to the target, as the original does from 200 metres (state 20 from 0x41e080).
        if distance > 200 { return follow((target.pose, target.velocity), right: 0, ahead: 0, car, in: world, dt) }

        switch fight.tactic {
        case 4: combat(0, car, target, distance, arms, in: world, dt)
        case 5: combat(3, car, target, distance, arms, in: world, dt)
        case 6: combat(1, car, target, distance, arms, in: world, dt)
        case 8: combat(2, car, target, distance, arms, in: world, dt)
        case 9: takeAim(car, target, distance, in: world, dt)
        case 13: combat(1, car, target, distance, arms, reversing: true, in: world, dt)
        case 14: combat(4, car, target, distance, arms, in: world, dt)
        default:
            // Round and round at 10 metres per second (0x41cbb0).
            turn(car, to: Fight.heading(car.pose) + 1, speed: 10, in: world, dt)
        }
    }

    private func holds(_ condition: Tactics.Condition, _ target: Opponent, _ distance: Float) -> Bool {
        switch condition {
        case .start, .roadEnds, .roadSplits, .turnedAround: false
        case .wasHit: wasShot
        case .timeUp: fight.left <= 0
        case .targetStopsNear: simd_length(target.velocity) < 5 && distance < 30
        case .closeToThing: !target.isCar && distance < target.radius + 35
        }
    }

    /// One of the alternatives by their weights for its aggression. One that cannot begin is left out and another one
    /// drawn, up to 17 times; then it drives round in circles (0x412680).
    private mutating func choose(_ exit: Tactics.Exit, _ target: Opponent, _ distance: Float, _ arms: Arms) {
        var weights = exit.weights[aggression]
        var sum = weights.reduce(0, +)
        for _ in 0...17 where sum >= 1 {
            var rest = dice.roll(sum), k = 0
            while weights[k] <= rest { rest -= weights[k]; k += 1 }
            if canBegin(exit.alternatives[k], target, distance, arms) { return begin(exit.alternatives[k], target) }
            sum -= weights[k]
            weights[k] = 0
        }
        begin(15, target)
    }

    /// The conditions of each tactic (from +0x0c of its state). The war on the road needs both on the same road; this
    /// version has no such war yet, so they never are.
    private func canBegin(_ tactic: Int, _ target: Opponent, _ distance: Float, _ arms: Arms) -> Bool {
        switch tactic {
        case 1, 2, 3, 10, 11: false
        case 4: target.isCar
        case 5: arms.forward && target.isCar
        case 6: arms.forward
        case 9: arms.forward && (arms.distant || !target.isCar)
        case 13: simd_length(target.velocity) < 5 && distance < 40
        default: true
        }
    }

    /// How long each tactic lasts and whether the car counts as an attacker meanwhile (the functions at +0x08).
    private mutating func begin(_ tactic: Int, _ target: Opponent) {
        fight.tactic = tactic
        fight.isAttacking = true
        switch tactic {
        case 4: fight.left = 7
        case 5, 6: fight.left = 20 + Float(dice.roll(15))
        case 8: fight.left = 10 + Float(dice.roll(10))
        case 9:
            fight.left = 7 + Float(dice.roll(10))
            fight.backsOff = true
        case 13: fight.left = 5 + Float(dice.roll(4))
        case 14:
            fight.isAttacking = aggression > dice.roll(4)
            fight.left = target.isCar ? 0.3 + 0.1 * Float(aggression) : 0.5
        default:
            fight.isAttacking = false
            fight.left = 30 + Float(dice.roll(5))
        }
    }

    private mutating func beginWaiting(_ distance: Float) {
        fight.waits = true
        fight.isAttacking = false
        fight.waitLeft = 3 + Float(dice.roll(5))
        fight.closesIn = distance < 30 ? false : dice.roll(2) == 1
    }

    /// Between 50 and 160 metres from the target, now closer and now farther away (0x41e450).
    private mutating func wait(_ car: Car, _ target: Opponent, _ distance: Float, in world: Surroundings, _ dt: Float) {
        fight.waitLeft -= dt
        if distance < 50 || distance > 160 || fight.waitLeft <= 0 {
            fight.closesIn = distance < 50 ? false : distance > 160 ? true : !fight.closesIn
            fight.waitLeft = 4 + Float(dice.roll(5))
        }
        let bearing = Fight.bearing(from: car.pose.position, to: target.pose.position)
        turn(car, to: fight.closesIn ? bearing : bearing + .pi, speed: car.cruisingSpeed, in: world, dt)
    }

    // MARK: Moves

    /// One of the moves of the table, chosen by distance and by where each sees the other (0x420520).
    private mutating func combat(_ mode: Int, _ car: Car, _ target: Opponent, _ distance: Float, _ arms: Arms, reversing: Bool = false, in world: Surroundings, _ dt: Float) {
        let heading = Fight.heading(car.pose, reversing: reversing), bearing = Fight.bearing(from: car.pose.position, to: target.pose.position)
        let back = Fight.bearing(from: target.pose.position, to: car.pose.position), aside = Fight.heading(target.pose, reversing: target.isReversing)
        let seen = Fight.sector(heading: heading, bearing: bearing), seenFrom = target.isCar ? Fight.sector(heading: aside, bearing: back) : 4
        let full: Float = 1000, own = reversing ? 20 : car.cruisingSpeed
        func turn(_ angle: Float, _ speed: Float) { self.turn(car, to: heading + angle, speed: speed, reversing: reversing, in: world, dt) }
        switch Tactics.move(mode: mode, distance: distance, seen: seen, seenFrom: seenFrom) {
        case 0: turn(-.pi / 4, own)
        case 1: turn(-.pi / 4, full)
        case 2: turn(.pi / 4, own)
        case 3: turn(.pi / 4, full)
        case 4: pursue(car, target, arms, in: world, dt)
        case 5: ram(car, target, in: world, dt)
        case 6: holdOff(car, target, distance, in: world, dt)
        case 7:
            // Out of the target's line of fire, by where the car is seen from it.
            turn(Fight.wrapped(back - aside) >= 0 ? .pi / 4 : -.pi / 4, full)
        case 8:
            pursue(car, target, arms, in: world, dt)
            if distance < 24, abs(Fight.wrapped(bearing - heading)) < 0.19 { brake() }
        case 10: turn(0, full)
        case 11: turn(0, own)
        case 14:
            pursue(car, target, arms, in: world, dt)
            if distance < 140, abs(Fight.wrapped(bearing - heading)) < 0.1 { brake() }
        default: break
        }
    }

    /// Behind where the shots of its forward weapons would meet the target, 20 metres back, at the target's pace and a
    /// share of the gap (0x41fd00; the speeds as in 0x41ef40).
    private mutating func pursue(_ car: Car, _ target: Opponent, _ arms: Arms, in world: Surroundings, _ dt: Float) {
        let aim = Driver.meeting(car.pose.position, target, speed: arms.shotSpeed) ?? target.pose.position
        let here = SIMD2(car.pose.position.x, car.pose.position.z), there = SIMD2(aim.x, aim.z)
        let gap = max(Float(simd_distance(here, there)) - 20, 0), pace = simd_length(target.velocity)
        var speed = gap > 150 ? 1000 : gap > 50 ? pace + 0.7 * (gap - 2) : gap >= 1 ? pace + 0.4 * (gap - 1) : pace * 0.5
        let turn = Fight.wrapped(Fight.bearing(from: car.pose.position, to: aim) - Fight.heading(car.pose))
        if abs(turn) > 1 { speed = min(speed, car.cruisingSpeed) }
        steer(car, towards: there, speed: speed, in: world, dt)
    }

    /// Flat out at where it meets the target (0x420240).
    private mutating func ram(_ car: Car, _ target: Opponent, in world: Surroundings, _ dt: Float) {
        let aim = Driver.meeting(car.pose.position, target, speed: car.speed) ?? target.pose.position
        steer(car, towards: SIMD2(aim.x, aim.z), speed: 1000, in: world, rams: true, dt)
    }

    /// Facing the target 60 metres away (0x4203a0).
    private mutating func holdOff(_ car: Car, _ target: Opponent, _ distance: Float, in world: Surroundings, _ dt: Float) {
        let bearing = Fight.bearing(from: car.pose.position, to: target.pose.position)
        let isFacing = abs(Fight.wrapped(bearing - Fight.heading(car.pose))) < 0.19
        let speed = isFacing ? (distance - 60) * 0.2 : abs(controls.steering) > 0.4 ? car.cruisingSpeed : simd_length(target.velocity)
        turn(car, to: bearing, speed: max(speed, 0), in: world, dt)
        if isFacing, distance < 60 { brake() }
    }

    /// Away to 70 metres, then turns to face the target and stands, for weapons that reach that far (0x41c680).
    private mutating func takeAim(_ car: Car, _ target: Opponent, _ distance: Float, in world: Surroundings, _ dt: Float) {
        let bearing = Fight.bearing(from: car.pose.position, to: target.pose.position)
        if fight.backsOff, distance < 70 { return turn(car, to: bearing + .pi, speed: 1000, in: world, dt) }
        fight.backsOff = false
        turn(car, to: bearing, speed: 10, in: world, dt)
        if abs(Fight.wrapped(bearing - Fight.heading(car.pose))) < 0.1 { brake() }
    }

    /// Towards a heading (0x40fe80) at a speed (0x40f9c0). Backwards the car's rear goes that way.
    private mutating func turn(_ car: Car, to heading: Float, speed: Float, reversing: Bool = false, in world: Surroundings, _ dt: Float) {
        guard reversing else {
            let here = SIMD2(car.pose.position.x, car.pose.position.z)
            return steer(car, towards: here + SIMD2(Double(sin(heading)), Double(cos(heading))) * 20, speed: speed, in: world, dt)
        }
        if car.forwardSpeed > 0.5 { return brake() }
        let turn = Fight.wrapped(Fight.heading(car.pose, reversing: true) - heading)
        controls = Controls(throttle: car.pedal(for: speed, skill: throttleSkill), steering: -car.wheel(for: turn, skill: steeringSkill))
        controls.lever = .reverse
    }

    private mutating func brake() {
        controls.throttle = -1
        controls.lever = .drive
    }

    /// Where something at a speed from a place meets the target, if within 5 seconds (0x4180f0 and 0x417e90).
    static func meeting(_ from: SIMD3<Double>, _ target: Opponent, speed: Float?) -> SIMD3<Double>? {
        guard let speed, speed > 1 else { return nil }
        let way = SIMD3<Float>(target.pose.position - from), velocity = target.velocity
        // |way + velocity t| = speed t
        let a = simd_dot(velocity, velocity) - speed * speed, b = 2 * simd_dot(way, velocity), c = simd_dot(way, way)
        let t: Float
        if abs(a) < 1e-4 {
            guard abs(b) > 1e-4 else { return nil }
            t = -c / b
        } else {
            let root = b * b - 4 * a * c
            guard root >= 0 else { return nil }
            let roots = [(-b - root.squareRoot()) / (2 * a), (-b + root.squareRoot()) / (2 * a)].filter { $0 > 0.01 }
            guard let first = roots.min() else { return nil }
            t = first
        }
        guard t > 0.01, t < 5 else { return nil }
        return target.pose.position + SIMD3<Double>(velocity * t)
    }
}
