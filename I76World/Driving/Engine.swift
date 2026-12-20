/// Moves a value towards a target by a fraction of the distance, as the original does everywhere.
func approach(_ now: Float, _ target: Float, _ fraction: Float) -> Float {
    (0...0.95).contains(fraction) && abs(target - now) >= 0.005 ? now + fraction * (target - now) : target
}

/// The lever of the automatic gearbox.
public enum GearSelector: Int, Sendable, CaseIterable {
    case park, reverse, neutral, drive
    /// Third gear at most.
    case third
    /// Second gear at most.
    case second
}

/// Engine and automatic gearbox (0x46a320 and 0x46a140 in the original).
public struct Engine: Sendable {
    /// Watts at best. Falls with damage.
    public internal(set) var power: Float
    /// 1 at a standstill, then 2 to 4.
    public private(set) var gear = 1
    public private(set) var rpm: Float = 1050
    /// Watts at the present speed.
    public private(set) var output: Float = 0

    private static let idle: Float = 1050
    private static let ratios: [Float] = [0, 0, 1.67, 0.96, 0.67]

    init(power: Float) {
        self.power = power
        updateOutput()
    }

    /// - Parameters:
    ///   - speed: metres per second, without direction.
    ///   - loose: the driven wheels spin, lock or hang in the air.
    mutating func update(throttle: Float, speed: Float, selector: GearSelector, loose: Bool, dt: Float) {
        let uncoupled = selector == .park || selector == .neutral
        if uncoupled { gear = 1 }
        if loose || uncoupled {
            rpm = min(approach(rpm, throttle < 0.002 ? Engine.idle : throttle * 4950 + Engine.idle, 2 * dt), 6000)
        } else {
            if selector != .reverse { shift(throttle: throttle, kmh: speed * 3.6, selector: selector) }
            let wheelTurns = speed * 0.5973836 * 60
            rpm = gear == 1 ? Engine.idle : Engine.ratios[gear] * wheelTurns * 3.538 + 850
        }
        updateOutput()
    }

    /// The power curve is a parabola with its peak at 3500 turns.
    private mutating func updateOutput() {
        let off = (rpm - 3500) / 3500
        output = power * (1 - off * off)
    }

    private mutating func shift(throttle: Float, kmh: Float, selector: GearSelector) {
        let coasting = throttle < 0.0625
        switch gear {
        case 1 where throttle > 0.002: gear = 2
        case 2 where selector != .second && (kmh > 62 || coasting && kmh > 25): gear = 3
        case 3 where selector == .drive && (kmh > 106 || coasting && kmh > 40): gear = 4
        default: break
        }
        let highest = selector == .second ? 2 : selector == .third ? 3 : 4
        if gear > highest { gear = highest; return }
        switch gear {
        case 4 where kmh < 31 || throttle >= 0.25 && kmh < 98: gear = 3
        case 3 where kmh < 12 || throttle >= 0.3125 && kmh < 60: gear = 2
        case 2 where throttle < 0.002 && kmh < 0.5: gear = 1
        default: break
        }
    }
}
