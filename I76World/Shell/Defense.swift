import I76Formats

/// The plating of the player's car as the DEFENSE panel of the Build and Repair Form shares it out (`i76shell.dll`
/// 0x10024db0 for the buttons, 0x10024cf0 for BALANCE). Weight moves between the eight plates and a spare in steps of
/// 10, which the panel shows as 1.0; nothing is added or lost on the way. Values by side are kept in the order of the
/// .VCF file, front, left, right, back, as `Condition.Side` takes them.
public struct Defense: Codable, Sendable, Equatable {
    /// Against shots and explosions.
    public var armour: [Int]
    /// Against collisions.
    public var chassis: [Int]
    /// Taken off the plates and not put back: LBS. AVAILABLE.
    public var spare: Int

    public enum Plate: Sendable { case armour, chassis }

    /// What one press moves.
    public static let step = 10
    /// The sides of the panel's rows FRONT, RIGHT, LEFT and REAR. i76.exe swaps the middle two when it reads a car into
    /// its record (0x4b6298), and the shell swaps them back when it writes `vehscn.vcf` (0x10035572).
    public static let rows = [0, 2, 1, 3]

    public init(armour: [Int], chassis: [Int], spare: Int) {
        (self.armour, self.chassis, self.spare) = (armour, chassis, spare)
    }

    /// As the car is built.
    public init(_ configuration: CarConfiguration) {
        self.init(armour: configuration.armour, chassis: configuration.chassis, spare: configuration.spare)
    }

    /// All of it, the spare included.
    public var total: Int { (armour + chassis).reduce(spare, +) }

    /// On the car: the eight plates without the spare.
    public var plated: Int { (armour + chassis).reduce(0, +) }

    /// No plate can be made lighter than a 32nd of the whole (0x10024e22).
    public var least: Int { Int(Double(total) * 0.03125) }

    public subscript(plate: Plate, side: Int) -> Int {
        get { plate == .armour ? armour[side] : chassis[side] }
        set {
            switch plate {
            case .armour: armour[side] = newValue
            case .chassis: chassis[side] = newValue
            }
        }
    }

    /// The minus button: a step off the plate onto the spare, unless the plate would fall below `least`.
    @discardableResult
    public mutating func lighten(_ plate: Plate, side: Int) -> Bool {
        guard armour.indices.contains(side), chassis.indices.contains(side), self[plate, side] - Defense.step >= least else { return false }
        self[plate, side] -= Defense.step
        spare += Defense.step
        return true
    }

    /// The plus button: a step of the spare onto the plate, if there is that much spare.
    @discardableResult
    public mutating func strengthen(_ plate: Plate, side: Int) -> Bool {
        guard armour.indices.contains(side), chassis.indices.contains(side), spare - Defense.step >= 0 else { return false }
        spare -= Defense.step
        self[plate, side] += Defense.step
        return true
    }

    /// BALANCE: the whole, spare included, shared evenly over the eight plates. What does not divide by eight goes to
    /// the front armour; nothing is left spare.
    public mutating func balance() {
        let total = self.total, each = Int(Double(total) * 0.125)
        armour = [each + total % 8, each, each, each]
        chassis = [each, each, each, each]
        spare = 0
    }
}
