import simd

// The car that the player has chosen as a target (0x44f726 to 0x44f7e8 and 0x460f20 to 0x461270).
extension Drive {
    /// Metres the radar can be set to.
    public static let radarRanges: [Float] = [600, 100]

    /// A place in `otherCars`.
    public var target: Int? { vehicles[0].target.map { $0 - 1 } }

    /// What the radar can choose, the nearest first. Friends and those who take no side are left out (0x460f20); on
    /// multiplayer maps nobody has a side.
    private var seen: [Int] {
        let me = vehicles[0].car.pose.position
        let side = vehicles[0].side
        return vehicles.indices.dropFirst().filter { canSee($0) && (side == 0 || vehicles[$0].side != 0 && vehicles[$0].side != side) }
            .sorted { simd_distance_squared(vehicles[$0].car.pose.position, me) < simd_distance_squared(vehicles[$1].car.pose.position, me) }
    }

    private func canSee(_ i: Int) -> Bool {
        isAlive(i) && !vehicles[i].car.extras.runs(.radarJammer)
            && simd_distance(vehicles[i].car.pose.position, vehicles[0].car.pose.position) < Double(radarRange)
    }

    mutating func keepTarget() {
        if let target = vehicles[0].target, !canSee(target) || !isAlive(0) { vehicles[0].target = nil }
    }

    public mutating func targetNearest() {
        vehicles[0].target = seen.first
        lastTargetKey = time
    }

    /// The next farther one. After five seconds without a choice it begins with the nearest again.
    public mutating func targetNext() {
        let cars = seen
        if let now = vehicles[0].target.flatMap({ cars.firstIndex(of: $0) }), time - lastTargetKey < 5 {
            vehicles[0].target = cars[(now + 1) % cars.count]
        } else {
            vehicles[0].target = cars.first
        }
        lastTargetKey = time
    }

    /// The car that the bonnet points at.
    public mutating func targetAhead() {
        vehicles[0].target = carInSight(of: 0, along: vehicles[0].car.pose.forward).flatMap { canSee($0) ? $0 : nil }
    }

    public mutating func dropTarget() { vehicles[0].target = nil }

    public mutating func switchRadarRange() {
        radarRange = Drive.radarRanges.first { $0 != radarRange } ?? radarRange
    }

    /// The frame around the target, in the colour of its condition. The corners keep their size on the screen.
    public func marks(seenFrom eye: SIMD3<Double>) -> [Sprite] {
        guard let target = vehicles[0].target, fireworks.marks.count == 4 else { return [] }
        let vehicle = vehicles[target], place = vehicle.shown(remainder / Drive.step).pose.point((vehicle.car.spec.low + vehicle.car.spec.high) / 2)
        let distance = Float(simd_distance(place, eye)), corner = distance * 0.025, reach = max(vehicle.car.box.radius * 0.8, corner * 1.3)
        let condition = vehicle.car.condition, share = condition.overall
        let colour = share > 0.95 ? 0 : share > 0.6 ? 1 : share > 0.3 ? 2 : 3
        return zip(fireworks.marks[colour], [SIMD2(-reach, reach - corner), SIMD2(reach - corner, reach - corner), SIMD2(-reach, -reach), SIMD2(reach - corner, -reach)]).map { picture, low in
            Sprite(picture: picture, position: place, low: low, high: low + corner, isUpright: false, opacity: 1, isMark: true)
        }
    }

    // MARK: Switches

    /// The next weapon on the dashboard.
    public mutating func nextWeapon() { vehicles[0].car.armament.cycle() }
    /// All weapons like the chosen one together, or one alone again.
    public mutating func linkWeapons() { vehicles[0].car.armament.link() }
    /// One of the three places for special equipment.
    public mutating func useSpecial(_ i: Int) { if isAlive(0) { vehicles[0].car.useSpecial(i) } }
}
