import I76Formats
import I76World
import Testing
import simd

@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct WorldTests {
    @Test func everyMissionSceneIsBuilt() throws {
        let files = try TestData.files()
        for name in files.missions {
            let scene = try MissionScene(name, files: files)
            #expect(scene.groundMeshes.contains { !$0.indices.isEmpty }, "\(name) has no ground")
            if !scene.problems.isEmpty { print("measured: \(name): \(scene.problems)") }
        }
    }

    /// Scenery stands on the ground. That pins down the map's orientation, cell size and height scale.
    @Test func objectsStandOnTheGround() throws {
        let files = try TestData.files()
        for name in ["T01", "T05", "S01"] {
            let scene = try MissionScene(name, files: files)
            let gaps = scene.mission.objects.compactMap { object -> Float? in
                let p = object.placement.origin
                return scene.terrain.height(x: p.x, z: p.z).map { abs($0 - p.y) }
            }.sorted()
            #expect(gaps.count > 50)
            #expect(gaps[gaps.count / 2] < 0.1, "\(name)")
        }
    }

    @Test func theFirstMissionStartsWithThePlayersCar() throws {
        let files = try TestData.files()
        let scene = try MissionScene("T01", files: files)
        #expect(scene.mission.world.hour == 15)
        #expect(scene.horizon.count == 16)
        #expect(simd_distance(scene.playerStart.origin, SIMD3(3337.5, 3.3, 35872.5)) < 0.2)
        var builder = ModelBuilder(files: files)
        let car = try builder.car("vppirna1")
        let size = try #require(car.bounds).high - car.bounds!.low
        print("measured: Piranha is \(size) m, pictures \(car.meshes.keys.sorted())")
        #expect((4...6).contains(size.z) && (1.5...2.5).contains(size.x) && (1...1.8).contains(size.y))
        #expect(car.meshes.keys.contains("pp11ftf1"))
    }

    @Test func everyScriptedMissionHasOnePlayer() throws {
        let files = try TestData.files()
        for name in files.missions {
            let mission = try Mission(try files.read(name + ".msn"))
            #expect(mission.objects.count(where: \.isPlayer) == (name.hasPrefix("M") ? 0 : 1), "\(name)")
        }
    }

    /// What faces down is never drawn.
    @Test func groundAndRoadsFaceUp() throws {
        let files = try TestData.files()
        for name in ["T01", "T05", "T17"] {
            let scene = try MissionScene(name, files: files)
            #expect(!scene.roads.meshes.isEmpty)
            for mesh in scene.groundMeshes + Array(scene.roads.meshes.values) {
                var up = 0, down = 0
                for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                    let p = (0..<3).map { mesh.vertices[Int(mesh.indices[i + $0])].position }
                    if simd_cross(p[1] - p[0], p[2] - p[0]).y >= 0 { up += 1 } else { down += 1 }
                }
                #expect(Double(down) < 0.02 * Double(up + down), "\(name): \(down) of \(up + down) triangles face down")
            }
        }
    }

    @Test func daylightFollowsTheOriginalTable() {
        #expect(Daylight(hour: 22).isNight)
        #expect(Daylight(hour: 3).isNight)
        #expect(!Daylight(hour: 4).isNight)
        #expect(Daylight(hour: 12).direction.y > 0.98)
        #expect(Daylight(hour: 15).strength == 1)
        #expect(abs(Daylight(hour: 15).direction.y - 0.7071) < 0.001)
    }
}
