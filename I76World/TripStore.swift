import Foundation
import I76Formats

/// The trip under way and the bookmarks, as JSON files of this version in Application Support. The original's bookmarks
/// (`save000.cmp` and `savegame.dir`) are not read.
///
/// A bookmark holds the trip as it is between two missions, as in the original, where bookmarks are saved on the salvage
/// screens. Saved during a mission, it is the trip as it was when that mission began.
public struct TripStore: Sendable {
    public struct Bookmark: Codable, Sendable {
        /// Of this file, in case it changes.
        public var format = 1
        public var name: String
        public var saved: Date
        public var trip: Trip
        /// The Play Options' switches when it was saved. Loading it takes over No Salv. Manag. (0x100134d8); bookmarks
        /// saved before 2026-12-12 have none and count as with salvage.
        public var switches: PlayOptions.Switches?
    }

    private struct Options: Codable {
        var format = 1
        var options: PlayOptions
    }

    private struct Current: Codable {
        var format = 1
        var trip: Trip
    }

    public let folder: URL
    /// To the thousandth of a second, so that bookmarks saved in the same second keep their order.
    private static let dates = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// - Parameters:
    ///   - folder: another place than Application Support, for test runs.
    ///   - edition: the Nitro Pack keeps its trips, bookmarks and settings apart from the original's.
    public init(folder: URL? = nil, edition: Edition = .original) {
        self.folder = folder ?? URL.applicationSupportDirectory.appending(path: edition == .nitro ? "Interstate76 Nitro" : "Interstate76",
                                                                          directoryHint: .isDirectory)
    }

    private var currentFile: URL { folder.appending(path: "Trip.json") }
    private var optionsFile: URL { folder.appending(path: "PlayOptions.json") }
    private var settingsFile: URL { folder.appending(path: "Settings.json") }
    private var scenariosFile: URL { folder.appending(path: "Scenarios.json") }
    private var controlsFile: URL { folder.appending(path: "input.map") }
    private var bookmarkFolder: URL { folder.appending(path: "Bookmarks", directoryHint: .isDirectory) }

    /// The trip that was played last. Nil if there is none.
    public var current: Trip? {
        guard let data = try? Data(contentsOf: currentFile) else { return nil }
        return try? JSONDecoder().decode(Current.self, from: data).trip
    }

    public func keep(_ trip: Trip) throws {
        try write(Current(trip: trip), to: currentFile)
    }

    /// The Play Options as they were last set. Nil until they are, then the original's I76PLYR.DEF counts.
    public var playOptions: PlayOptions? {
        guard let data = try? Data(contentsOf: optionsFile) else { return nil }
        return try? JSONDecoder().decode(Options.self, from: data).options
    }

    /// The original writes I76PLYR.DEF; its installation is not written to here.
    public func keep(_ options: PlayOptions) throws {
        try write(Options(options: options), to: optionsFile)
    }

    /// Graphic Detail and Audio Control as they were last set. Nil until they are, then I76PLYR.DEF counts.
    public var settings: Settings? {
        guard let data = try? Data(contentsOf: settingsFile) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: data)
    }

    /// Written when the Escape pad closes, as the original writes I76PLYR.DEF (0x4951f0).
    public func keep(_ settings: Settings) throws {
        try write(settings, to: settingsFile)
    }

    /// The Nitro Pack's scenario missions won so far, such as "P01". The game writes a 1 into the "won" column of its
    /// own `addon\scenario.dat` (0x1001c7e0); this version keeps them here and leaves the game folder as it is.
    public var wonMissions: Set<String> {
        guard let data = try? Data(contentsOf: scenariosFile) else { return [] }
        return (try? JSONDecoder().decode(Won.self, from: data)).map { Set($0.won) } ?? []
    }

    /// Adds a won scenario mission.
    public func keepWon(_ mission: String) throws {
        var won = wonMissions
        won.insert(mission.uppercased())
        try write(Won(won: won.sorted()), to: scenariosFile)
    }

    private struct Won: Codable { var won: [String] }

    /// The keys as Control Configuration last set them, in the original's own file `input.map`. Nil until they are set,
    /// then the game's `input.map` counts.
    public var controls: KeyMap? {
        guard let data = try? Data(contentsOf: controlsFile) else { return nil }
        return KeyMap(map: String(decoding: data, as: UTF8.self))
    }

    /// Written by DONE, as the shell writes the game's `input.map` (0x1000fd30); the game's installation is not
    /// written to.
    public func keep(_ controls: KeyMap) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(controls.map.utf8).write(to: controlsFile, options: .atomic)
    }

    /// Newest first.
    public var bookmarks: [Bookmark] {
        let files = (try? FileManager.default.contentsOfDirectory(at: bookmarkFolder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in try TripStore.dates.parse(try decoder.singleValueContainer().decode(String.self)) }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Bookmark.self, from: Data(contentsOf: $0)) }
            .sorted { $0.saved > $1.saved }
    }

    public func hasBookmark(named name: String) -> Bool { FileManager.default.fileExists(atPath: file(of: name).path) }

    /// Replaces a bookmark of the same name.
    public func save(_ trip: Trip, as name: String, switches: PlayOptions.Switches = []) throws {
        try write(Bookmark(name: name, saved: Date(), trip: trip, switches: switches), to: file(of: name))
    }

    /// One file per name. Letters that a file name cannot hold become underscores.
    private func file(of name: String) -> URL {
        let safe = String(name.map { $0.isLetter || $0.isNumber || " .-_".contains($0) ? $0 : "_" })
        return bookmarkFolder.appending(path: safe + ".json")
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(TripStore.dates))
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written whole or not at all.
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
