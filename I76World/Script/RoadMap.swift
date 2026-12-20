import I76Formats
import simd

/// Finds ways for drivers: along a road, or over open ground from one to the next.
struct RoadMap: Sendable {
    /// A cross section of a road.
    struct Spot: Sendable, Hashable { var road: Int, index: Int }

    private let roads: [[(left: SIMD2<Double>, right: SIMD2<Double>)]]
    private let firstBridge: Int
    /// Roads whose ends meet.
    private let isLoop: [Bool]
    /// The pieces between two cross sections, by the first one.
    private let grid: [SIMD2<Int>: [Spot]]

    private static let gridSize = 50.0
    /// Drivers keep this far from the right edge of a road, in metres (0x40cda0).
    private static let lane = 2.45
    /// The size of the fields over which they look for a way.
    private static let field = 10.0
    /// The original looks at no more than this many (0x40f1e0).
    private static let mostFields = 1000

    /// The missions mark ravines as blocked even where a bridge leads over them, and the original does not look for
    /// bridges. Here they are roads like all others.
    /// - Parameter bridges: cross sections of the bridges.
    init(_ roads: [Mission.Road] = [], bridges: [[(left: SIMD2<Double>, right: SIMD2<Double>)]] = []) {
        self.roads = roads.map { $0.edges.map { (SIMD2<Double>($0.left), SIMD2<Double>($0.right)) } } + bridges
        firstBridge = roads.count
        isLoop = self.roads.map { road in
            guard road.count > 3, let a = road.first, let b = road.last else { return false }
            return simd_distance(a.right, b.right) < 9
        }
        var grid: [SIMD2<Int>: [Spot]] = [:]
        for (r, road) in self.roads.enumerated() {
            for i in road.indices.dropLast() {
                let corners = [road[i].left, road[i].right, road[i + 1].left, road[i + 1].right]
                let low = RoadMap.cell(corners.reduce(corners[0], simd_min) - 12), high = RoadMap.cell(corners.reduce(corners[0], simd_max) + 12)
                for z in low.y...high.y { for x in low.x...high.x { grid[SIMD2(x, z), default: []].append(Spot(road: r, index: i)) } }
            }
        }
        self.grid = grid
    }

    private static func cell(_ p: SIMD2<Double>) -> SIMD2<Int> { SIMD2(Int((p.x / gridSize).rounded(.down)), Int((p.y / gridSize).rounded(.down))) }

    /// The roads near a place, each with its nearest cross section.
    private func spots(near p: SIMD2<Double>, within reach: Double) -> [Int: (spot: Spot, distance: Double)] {
        var found: [Int: (spot: Spot, distance: Double)] = [:]
        for piece in grid[RoadMap.cell(p)] ?? [] {
            let road = roads[piece.road], a = (road[piece.index].left + road[piece.index].right) / 2, b = (road[piece.index + 1].left + road[piece.index + 1].right) / 2
            let way = b - a, t = min(max(simd_dot(p - a, way) / max(simd_length_squared(way), 1e-6), 0), 1)
            let distance = simd_distance(p, a + way * t) - simd_distance(road[piece.index].left, road[piece.index].right) / 2
            guard distance < reach, distance < found[piece.road]?.distance ?? .infinity else { continue }
            found[piece.road] = (Spot(road: piece.road, index: t < 0.5 ? piece.index : piece.index + 1), distance)
        }
        return found
    }

    /// The right lane between two cross sections of a road. A closed road is taken the shorter way round.
    private func lane(on road: Int, from a: Int, to b: Int) -> [SIMD2<Double>] {
        let sections = roads[road], count = sections.count
        var direction = b >= a ? 1 : -1, steps = abs(b - a)
        if isLoop[road], steps > count / 2 { (direction, steps) = (-direction, count - steps) }
        guard steps > 0 else { return [] }
        return (0...steps).map { k in
            let i = ((a + direction * k) % count + count) % count
            let (right, left) = direction > 0 ? (sections[i].right, sections[i].left) : (sections[i].left, sections[i].right)
            let width = simd_distance(left, right)
            return right + (left - right) * min(RoadMap.lane / max(width, 0.1), 0.5)
        }
    }

    /// The way between two places. It ends at the second one, or where the search had to give up.
    /// - Parameter avoids: goes around ground that cars cannot drive on.
    func way(from start: SIMD2<Double>, to goal: SIMD2<Double>, on ground: Ground, avoids: Bool) -> [SIMD2<Double>] {
        // The original compares the distance to the edges with the root of 111 metres.
        let here = spots(near: start, within: 6), there = spots(near: goal, within: 6)
        let shared = here.keys.filter { there[$0] != nil }.min { here[$0]!.distance + there[$0]!.distance < here[$1]!.distance + there[$1]!.distance }
        if let shared, let a = here[shared]?.spot.index, let b = there[shared]?.spot.index { return lane(on: shared, from: a, to: b) + [goal] }
        return smooth(search(from: start, to: goal, on: ground, avoids: avoids), from: start, to: goal, on: ground, avoids: avoids)
    }

    private func isBridge(_ p: SIMD2<Double>) -> Bool { spots(near: p, within: 3).contains { $0.key >= firstBridge } }

    private func cost(_ field: SIMD2<Int>, on ground: Ground, avoids: Bool) -> Float {
        let x = Double(field.x) * RoadMap.field, z = Double(field.y) * RoadMap.field
        if [2, 3, 4, 6, 7].contains(ground.terrain.kind(x: x, z: z)) || isBridge(SIMD2(x, z)) { return 0.5 }
        return avoids && ground.terrain.isBlocked(x: x, z: z) ? 1_000_000 : 15
    }

    /// Field by field towards the goal, rather on a road than beside it.
    private func search(from start: SIMD2<Double>, to goal: SIMD2<Double>, on ground: Ground, avoids: Bool) -> [SIMD2<Double>] {
        func field(_ p: SIMD2<Double>) -> SIMD2<Int> { SIMD2(Int((p.x / RoadMap.field).rounded()), Int((p.y / RoadMap.field).rounded())) }
        func place(_ f: SIMD2<Int>) -> SIMD2<Double> { SIMD2(Double(f.x), Double(f.y)) * RoadMap.field }
        func left(_ f: SIMD2<Int>) -> Float {
            let way = simd_abs(goal - place(f)), short = min(way.x, way.y), long = max(way.x, way.y)
            return Float(long - short + 1.414 * short)
        }
        struct Field { var cost: Float, from: SIMD2<Int>?, isDone = false }
        let first = field(start)
        var known: [SIMD2<Int>: Field] = [first: Field(cost: 0, from: nil)]
        var open = Heap(), best = (field: first, left: left(first)), count = 0
        open.insert(first, at: best.left)
        while let next = open.removeFirst(), count < RoadMap.mostFields {
            guard var current = known[next], !current.isDone else { continue }
            current.isDone = true
            known[next] = current
            count += 1
            let rest = left(next)
            if rest < best.left { best = (next, rest) }
            if simd_distance(place(next), goal) < 11 { break }
            for dz in -1...1 {
                for dx in -1...1 where dx != 0 || dz != 0 {
                    let neighbour = SIMD2(next.x + dx, next.y + dz)
                    let cost = current.cost + self.cost(neighbour, on: ground, avoids: avoids) * (dx != 0 && dz != 0 ? 1.41421 : 1)
                    if let old = known[neighbour], old.isDone || old.cost <= cost { continue }
                    known[neighbour] = Field(cost: cost, from: next)
                    open.insert(neighbour, at: cost + left(neighbour))
                }
            }
        }
        var way: [SIMD2<Double>] = [], at: SIMD2<Int>? = best.field
        while let field = at { way.append(place(field)); at = known[field]?.from }
        return way.reversed()
    }

    /// Puts the parts of a way that follow a road into its right lane and straightens the rest. The original does this in
    /// its own, longer way (0x40dae0 to 0x40dcd0).
    private func smooth(_ fields: [SIMD2<Double>], from start: SIMD2<Double>, to goal: SIMD2<Double>, on ground: Ground, avoids: Bool) -> [SIMD2<Double>] {
        var way: [SIMD2<Double>] = [], i = 0, last = start
        while i < fields.count {
            // The road that the way stays on longest from here.
            var longest: (end: Int, from: Spot, to: Spot)?
            for (road, entry) in spots(near: fields[i], within: 3) {
                var end = i, spot = entry.spot
                while end + 1 < fields.count, let next = spots(near: fields[end + 1], within: 3)[road] { (end, spot) = (end + 1, next.spot) }
                if end > longest?.end ?? i { longest = (end, entry.spot, spot) }
            }
            if let longest, longest.end > i + 1, longest.from != longest.to {
                way += lane(on: longest.from.road, from: longest.from.index, to: longest.to.index)
                i = longest.end + 1
            } else {
                // As far as the straight line costs no more than the fields.
                var end = i
                while end + 1 < fields.count, end < i + 20, spots(near: fields[end + 1], within: 0).isEmpty,
                      isOpen(from: last, to: fields[end + 1], on: ground, avoids: avoids) { end += 1 }
                way.append(fields[end])
                i = end + 1
            }
            last = way.last ?? start
        }
        if let end = way.last, simd_distance(end, goal) < 25 { way.append(goal) }
        return way
    }

    private func isOpen(from a: SIMD2<Double>, to b: SIMD2<Double>, on ground: Ground, avoids: Bool) -> Bool {
        guard avoids else { return true }
        let steps = max(Int(simd_distance(a, b) / 4), 1)
        return (1...steps).allSatisfy { k in
            let p = a + (b - a) * (Double(k) / Double(steps))
            return !ground.terrain.isBlocked(x: p.x, z: p.y) || isBridge(p)
        }
    }
}

/// The fields still to be looked at, the most promising first.
private struct Heap {
    private var items: [(key: Float, field: SIMD2<Int>)] = []

    mutating func insert(_ field: SIMD2<Int>, at key: Float) {
        items.append((key, field))
        var i = items.count - 1
        while i > 0, items[i].key < items[(i - 1) / 2].key {
            items.swapAt(i, (i - 1) / 2)
            i = (i - 1) / 2
        }
    }

    mutating func removeFirst() -> SIMD2<Int>? {
        guard let first = items.first else { return nil }
        items[0] = items[items.count - 1]
        items.removeLast()
        var i = 0
        while true {
            var least = i
            for child in [2 * i + 1, 2 * i + 2] where child < items.count && items[child].key < items[least].key { least = child }
            guard least != i else { return first.field }
            items.swapAt(i, least)
            i = least
        }
    }
}
