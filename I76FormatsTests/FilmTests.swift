import Foundation
import I76Formats
import I76World
import Testing

/// The Smacker films of smk/ (Claude/Docs/FILMS.md).
@Suite(.enabled(if: TestData.folder != nil, "set I76_DATA to the game's folder"))
struct FilmTests {
    static func film(_ name: String, in files: GameFiles? = nil) throws -> Smacker {
        let files = try files ?? TestData.files()
        guard let url = files.film(name) else { throw FormatError.missingFile(name) }
        return try Smacker([UInt8](try Data(contentsOf: url)))
    }

    /// FNV-1a of the picture's colours, as Claude/Analysis/smkdec.py computes it.
    static func checksum(_ decoder: Smacker.Decoder) -> UInt32 {
        var colours: [UInt8] = []
        decoder.colours(into: &colours)
        return colours.reduce(0x811c_9dc5 as UInt32) { ($0 ^ UInt32($1)) &* 0x0100_0193 }
    }

    @Test func everyFilmOpensAndBeginsAsItsChunksSay() throws {
        let files = try TestData.files()
        let names = ["ang05f01", "ang06f01", "ang16f01", "credf01", "introf01", "out01f01", "out02f01", "out03f01", "out04f01", "out08f01", "out12f01",
                     "out15f01", "out17f01"] + (1...16).map { String(format: "int%02df01", $0) }
        #expect(names.count == 29)
        for name in names {
            #expect(files.film(name + ".smk") != nil, "\(name)")
            let film = try FilmTests.film(name + ".SMK", in: files)
            #expect(film.width == 640 && film.height == 480 && abs(film.frameDuration - 0.06666) < 1e-9, "\(name)")
            #expect(film.sound == Smacker.Sound(rate: 22050, channels: 1, bits: 8, isCompressed: true), "\(name)")
            var decoder = Smacker.Decoder(film)
            // A wrong tree or a wrong rule would run past the chunk or stop far before its end.
            for _ in 0..<12 {
                #expect(try decoder.decodeNext())
                #expect((0..<32).contains(decoder.spareBits.picture) && (0..<32).contains(decoder.spareBits.sound), "\(name) \(decoder.next)")
            }
        }
        #expect(try FilmTests.film("introf01.smk", in: files).frameCount == 3700)
    }

    /// The same pictures as the prototype decodes, and as much sound as there are pictures.
    @Test func int08PlaysToItsEnd() throws {
        let film = try FilmTests.film("INT08F01.SMK")
        #expect(film.frameCount == 261)
        var decoder = Smacker.Decoder(film), samples = 0, sums: [Int: UInt32] = [:]
        var first = 0
        while try decoder.decodeNext() {
            #expect((0..<32).contains(decoder.spareBits.picture) && (0..<32).contains(decoder.spareBits.sound), "frame \(decoder.next - 1)")
            if decoder.next == 1 { first = decoder.sound.count }
            samples += decoder.sound.count
            if [3, 100, 260].contains(decoder.next - 1) { sums[decoder.next - 1] = FilmTests.checksum(decoder) }
        }
        #expect(decoder.isOver && decoder.next == 261)
        #expect(sums == [3: 0x23d7_4cf6, 100: 0x0402_0560, 260: 0xfe17_3a80])
        // A second of sound comes ahead with the first frame, then a fifteenth of a second with each.
        #expect(first == 23524 && samples == 383_628)
        #expect(abs(Double(samples) / 22050 - Double(film.frameCount) * film.frameDuration) < 0.01)
        #expect(!(try decoder.decodeNext()))
    }

    /// Every frame of all 29 films, about half a minute; run with I76_ALL_FILMS=1 (TEST_RUNNER_I76_ALL_FILMS for xcodebuild).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["I76_ALL_FILMS"] != nil)) func everyFrameOfEveryFilm() throws {
        let files = try TestData.files()
        var frames = 0, seconds = 0.0
        for name in try FileManager.default.contentsOfDirectory(atPath: try #require(TestData.folder).appendingPathComponent("smk").path).sorted() {
            let film = try FilmTests.film(name, in: files)
            var decoder = Smacker.Decoder(film), samples = 0
            while try decoder.decodeNext() {
                #expect((0..<32).contains(decoder.spareBits.picture) && (0..<32).contains(decoder.spareBits.sound), "\(name) \(decoder.next - 1)")
                samples += decoder.sound.count
            }
            let length = Double(film.frameCount) * film.frameDuration
            #expect(abs(Double(samples) / 22050 - length) < 0.1, "\(name): \(Double(samples) / 22050) s of sound, \(length) s of pictures")
            frames += film.frameCount
            seconds += length
        }
        print("all films: \(frames) frames, \(Int(seconds)) s")
        #expect(frames == 27_278)
    }

    @Test func brokenFilmsAreRefused() throws {
        var bytes = [UInt8](try Data(contentsOf: try #require(try TestData.files().film("out12f01.smk"))))
        #expect(throws: FormatError.self) { try Smacker(Array(bytes.prefix(200))) }
        bytes[3] = UInt8(ascii: "4")
        #expect(throws: FormatError.corrupt("SMK4 films are not supported")) { try Smacker(bytes) }
    }

    /// Before every mission of the trip, after the won ones, and the two that T05 and T06 play themselves.
    @Test func theMissionsNameTheirFilms() throws {
        let files = try TestData.files()
        var named: [String: [String]] = [:]
        for name in files.missions where name.hasPrefix("T") {
            let mission = try Mission(try files.read(name + ".msn"))
            named[name] = mission.world.introVideos.map { $0.lowercased() }
            for film in mission.world.introVideos where !film.isEmpty && film.lowercased() != "preview.smk" {
                #expect(files.film(film) != nil, "\(name): \(film)")
            }
        }
        #expect(named["T01"] == ["int01f01.smk", "out01f01.smk"] && named["T16"] == ["int16f01.smk", "ang16f01.smk"])
        #expect(named["T17"] == ["", "out17f01.smk"] && named["T14"] == ["int14f01.smk", "preview.smk"] && named["T07"] == ["int07f01.smk", ""])
        for (mission, film) in [("T05", "ang05f01.smk"), ("T06", "ang06f01.smk")] {
            let script = try #require(try Mission(try files.read(mission + ".msn")).script)
            #expect(script.clips.map { $0.lowercased() }.contains(film), "\(mission)")
        }
    }
}
