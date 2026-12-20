import Foundation
import I76Formats
import I76World
import Testing

/// Skeeter's maps of the area, which the M key shows (Claude/Docs/MAP.md).
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct MapTests {
    @Test func everyMissionNamesAMapThatCanBeRead() throws {
        let files = try TestData.files()
        var maps: [String: String] = [:]
        for name in files.missions {
            let mission = try Mission(try files.read(name + ".msn"))
            let colours = mission.world.palette.lowercased()
            let palette = try Palette(try files.read(colours == "t013_16.act" ? "t13_16.act" : colours))
            let map = mission.world.map.lowercased()
            maps[name] = map
            let picture = try #require(try files.picture(map, palette: palette), "\(name): \(map)")
            #expect(picture.width == 640 && picture.height == 480, "\(name)")
        }
        #expect(maps.count == 40)
        #expect(maps["T01"] == "zmap6t01.map" && maps["T04"] == "zmap6t04.map" && maps["A01"] == "zmap6a01.map")
        // The melee missions share one map.
        #expect((1...15).allSatisfy { maps[String(format: "M%02d", $0)] == "zmap6m00.map" })
    }

    /// The picture begins with its top row, as the notepad's: the first rows are the dark seat above the paper.
    @Test func theMapOfT01() throws {
        let files = try TestData.files()
        let picture = try #require(try files.picture("zmap6t01", palette: try Palette(try files.read("t01_16.act"))))
        func brightness(row: Int) -> Int {
            stride(from: row * 640 * 4, to: (row + 1) * 640 * 4, by: 4).reduce(0) { $0 + Int(picture.pixels[$1]) + Int(picture.pixels[$1 + 1]) + Int(picture.pixels[$1 + 2]) } / 640
        }
        let checksum = picture.pixels.reduce(0x811c_9dc5 as UInt32) { ($0 ^ UInt32($1)) &* 0x0100_0193 }
        // Measured 2026-12-12: rows 0, 240 and 479 are 122, 248 and 177 bright; the picture is the one in Claude/Docs/map-t01.png.
        #expect(brightness(row: 240) > 2 * brightness(row: 0))
        #expect(checksum == 0xbe5f_bff9)
    }
}
