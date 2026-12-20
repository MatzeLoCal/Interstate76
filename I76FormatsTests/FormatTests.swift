import CryptoKit
import Foundation
import I76Formats
import Testing

/// The expected numbers come from the separate Python readers in Claude/Analysis (ref.py), not from this code.
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct FormatTests {
    @Test func everyFileInTheArchiveUnpacks() throws {
        let archive = try TestData.archive()
        var hash = SHA256()
        for name in archive.names {
            hash.update(data: Data(name.utf8))
            hash.update(data: Data(try #require(try archive.read(name))))
        }
        #expect(archive.names.count == 6116)
        #expect(hash.finalize().hex == "6d6ac2fd0f2412d7c2b6032575a76f516b6dfea8f7ab38dd0578d0f56806ff55")
    }

    @Test func everyPackedFileIsFound() throws {
        let archive = try TestData.archive()
        var contents: [String: ArraySlice<UInt8>] = [:]
        for name in archive.names where name.hasSuffix(".pix") {
            let pack = try #require(try archive.read(name.dropLast(4) + ".pak"))
            var end = 0
            for entry in try PackIndex(try #require(try archive.read(name))).entries {
                #expect(entry.offset == end, "\(entry.name) in \(name)")
                end = entry.offset + entry.size
                contents[entry.name] = pack[entry.offset..<end]
            }
            #expect(end == pack.count, "\(name) does not cover its pack")
        }
        var hash = SHA256()
        for name in contents.keys.sorted(by: { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }) {
            hash.update(data: Data(name.utf8))
            hash.update(data: Data(contents[name]!))
        }
        #expect(contents.count == 23243)
        #expect(hash.finalize().hex == "d98c322f031db579247c338f0d8cdc6e22acf8e2299b89f3498a660e5a6e6ecc")
    }

    @Test func everyMeshIsRead() throws {
        let files = try TestData.files()
        var count = 0, vertices = 0, faces = 0, corners = 0
        for name in files.names where name.hasSuffix(".geo") {
            let geometry = try Geometry(try files.read(name))
            count += 1
            vertices += geometry.positions.count
            faces += geometry.faces.count
            corners += geometry.faces.reduce(0) { $0 + $1.corners.count }
        }
        #expect(count == 8780)
        #expect(vertices == 201_637)
        #expect(faces == 109_844)
        #expect(corners == 393_428)
    }

    @Test func everyPictureIsDecoded() throws {
        let files = try TestData.files()
        let palette = try Palette(try files.read("t01_16.act"))
        var counts: [String: Int] = [:]
        // The files of the keys beside the archive share the pictures' extension.
        for name in files.names where !["input.map", "keyboard.map"].contains(name) {
            let kind = String(name.suffix(4))
            switch kind {
            case ".m16": _ = try Picture(m16: try files.read(name))
            case ".map":
                _ = try Picture(map: try files.read(name), palette: palette)
            case ".vqm":
                _ = try Picture(vqm: try files.read(name), palette: palette) { book throws(FormatError) in
                    guard let bytes = try? files.read(book) else { throw .missingFile(book) }
                    return try CodeBook(bytes)
                }
            case ".tmt": _ = try TextureTable(try files.read(name))
            default: continue
            }
            counts[kind, default: 0] += 1
        }
        print("measured: pictures decoded \(counts.sorted { $0.key < $1.key })")
        #expect((counts[".m16"] ?? 0) == 5632)
        #expect((counts[".vqm"] ?? 0) >= 5987)
    }

    /// The same picture exists as .M16 with its own colours and as .MAP with the palette's. Where the palette does not
    /// recolour it for the mission, they must look alike, which checks the order of the colour bits.
    @Test func sixteenBitColoursMatchThePalette() throws {
        let files = try TestData.files()
        let palette = try Palette(try files.read("t01_16.act"))
        for name in ["r2ayr_11", "nk_6cld3"] {
            let a = try Picture(m16: try files.read(name + ".m16")), b = try Picture(map: try files.read(name + ".map"), palette: palette)
            #expect(a.width == b.width && a.height == b.height)
            let difference = zip(a.pixels, b.pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            let mean = Double(difference) / Double(a.width * a.height * 3)
            print("measured: \(name) differs by \(mean) of 255 on average")
            #expect(mean < 16)
        }
    }

    @Test func everyDefinitionIsRead() throws {
        let files = try TestData.files()
        var cars = 0, paints = 0, scenery = 0, withoutBody: [String] = []
        for name in files.names {
            switch name.suffix(4) {
            case ".sdf":
                _ = try SceneryDefinition(try files.read(name))
                scenery += 1
            case ".vcf":
                let car = try CarConfiguration(try files.read(name))
                guard files.contains(car.body) else { withoutBody.append(name); continue }
                let body = try CarBody(try files.read(car.body))
                #expect(!body.parts.intact.isEmpty, "\(name)")
                for wheel in car.wheels.compactMap(\.self) { _ = try WheelDefinition(try files.read(wheel)) }
                cars += 1
            case ".vtf":
                _ = try CarPaint(try files.read(name))
                paints += 1
            default: continue
            }
        }
        #expect(withoutBody.sorted() == ["norlepr.vcf", "norroyl.vcf"], "the release itself lacks their bodies")
        print("measured: \(scenery) scenery, \(cars) cars, \(paints) paint jobs")
        #expect(scenery >= 371 && cars > 0 && paints > 0)
    }

    @Test func everyMissionIsRead() throws {
        let files = try TestData.files()
        var zones = 0, roads = 0, edges = 0, objects = 0, heights = 0
        for name in files.missions {
            let mission = try Mission(try files.read(name + ".msn"))
            zones += mission.zones.count { $0 != nil }
            roads += mission.roads.count
            edges += mission.roads.reduce(0) { $0 + $1.edges.count }
            objects += mission.objects.count
            let blocks = try TerrainBlocks(try files.read(mission.terrain))
            for block in 0..<blocks.count {
                for z in 0..<TerrainBlocks.side { for x in 0..<TerrainBlocks.side { heights += Int((blocks.height(block: block, x: x, z: z) * 10).rounded()) } }
            }
        }
        #expect(files.missions.count == 40)
        #expect(zones == 911)
        #expect(roads == 651)
        #expect(edges == 89_595)
        #expect(objects == 2782)
        #expect(heights == 5_054_393_770)
    }

    @Test func damagedDataIsRefused() {
        #expect(throws: FormatError.self) { try Geometry([]) }
        #expect(throws: FormatError.self) { try Geometry(Array("OEG.".utf8) + [UInt8](repeating: 0xFF, count: 40)) }
        #expect(throws: FormatError.self) { try Mission(Array("BWD2".utf8) + [UInt8](repeating: 0xFF, count: 40)) }
        #expect(throws: FormatError.self) { try Picture(m16: [UInt8](repeating: 0xFF, count: 16)) }
        #expect(throws: FormatError.self) { try PackIndex(Array("3\r\nA 0 1\r\n".utf8)) }
        #expect(throws: FormatError.self) { try CodeBook([255, 255, 255, 255]) }
    }
}

extension Sequence<UInt8> {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
