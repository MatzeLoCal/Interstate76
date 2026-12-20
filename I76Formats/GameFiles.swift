import Foundation
import Synchronization

/// Which game a folder holds. Both have the same formats; the Nitro Pack is a game of its own with its own names for
/// the archive, the shell's database and the player file (Claude/Docs/NITRO.md).
public enum Edition: String, Sendable, CaseIterable {
    case original, nitro

    public var title: String { self == .nitro ? "Interstate '76 Nitro Pack" : "Interstate '76" }
    var archive: String { self == .nitro ? "nitro.zfs" : "i76.zfs" }
    /// The shell's database: its pictures, pages and parts.
    public var shellDatabase: String { self == .nitro ? "database.tvf" : "database.mw2" }
    /// The player file with the Play Options and the graphic and audio settings.
    public var playerFile: String { self == .nitro ? "nitplyr.def" : "i76plyr.def" }
}

/// Finds and reads the files of an installed copy of the game: loose files, the archive, and the packs inside it.
public final class GameFiles: Sendable {
    private struct PackedFile: Sendable {
        var pack: String
        var offset: Int
        var size: Int
    }

    private static let looseFolders = ["addon", "miss16"]

    private let loose: [String: URL]
    /// Files this version makes itself, such as the car the trip has built. They come before all others.
    private let made: [String: [UInt8]]
    /// The tracks of the CD as the GOG release has them, music/2.mp3 to 17.mp3.
    private let tracks: [Int: URL]
    /// The films, smk/*.SMK, by their names in lower case.
    private let films: [String: URL]
    private let archive: ZFSArchive
    private let packed: [String: PackedFile]
    private let packs = Mutex<[String: [UInt8]]>([:])
    public let edition: Edition

    /// - Parameter folder: the folder that holds I76.ZFS, or NITRO.ZFS for the Nitro Pack.
    public init(folder: URL) throws {
        func contents(_ url: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
        let top = try contents(folder)
        guard let (edition, archiveURL) = Edition.allCases.lazy.compactMap({ edition in
            top.first { $0.lastPathComponent.lowercased() == edition.archive }.map { (edition, $0) }
        }).first else {
            throw FormatError.missingFile("I76.ZFS or NITRO.ZFS")
        }
        self.edition = edition
        var loose: [String: URL] = [:]
        for name in GameFiles.looseFolders {
            guard let url = top.first(where: { $0.lastPathComponent.lowercased() == name }) else { continue }
            for file in try contents(url) where loose[file.lastPathComponent.lowercased()] == nil {
                loose[file.lastPathComponent.lowercased()] = file
            }
        }
        // The font of the notepad, the shell's database, the player file with the Play Options and the files of the keys
        // (input.map as the player set them, keyboard.map as they come) lie beside the archive.
        for file in top where ["ttf", "mw2", "tvf"].contains(file.pathExtension.lowercased())
            || ["i76plyr.def", "nitplyr.def", "input.map", "keyboard.map"].contains(file.lastPathComponent.lowercased()) {
            loose[file.lastPathComponent.lowercased()] = file
        }
        self.loose = loose
        var tracks: [Int: URL] = [:]
        if let music = top.first(where: { $0.lastPathComponent.lowercased() == "music" }) {
            for file in try contents(music) where file.pathExtension.lowercased() == "mp3" {
                if let number = Int(file.deletingPathExtension().lastPathComponent) { tracks[number] = file }
            }
        }
        self.tracks = tracks
        var films: [String: URL] = [:]
        if let folder = top.first(where: { $0.lastPathComponent.lowercased() == "smk" }) {
            for file in try contents(folder) where file.pathExtension.lowercased() == "smk" { films[file.lastPathComponent.lowercased()] = file }
        }
        self.films = films
        archive = try ZFSArchive(contentsOf: archiveURL)
        var packed: [String: PackedFile] = [:]
        for name in archive.names where name.hasSuffix(".pix") {
            guard let bytes = try archive.read(name) else { continue }
            let pack = String(name.dropLast(4)) + ".pak"
            for entry in try PackIndex(bytes).entries where packed[entry.name] == nil {
                packed[entry.name] = PackedFile(pack: pack, offset: entry.offset, size: entry.size)
            }
        }
        self.packed = packed
        made = [:]
    }

    private init(_ other: GameFiles, made: [String: [UInt8]]) {
        (loose, tracks, films, archive, packed, edition) = (other.loose, other.tracks, other.films, other.archive, other.packed, other.edition)
        self.made = made
        packs.withLock { $0 = other.packs.withLock { $0 } }
    }

    /// The same installation with files that this version has made. A made file hides one of the same name.
    public func adding(_ files: [String: [UInt8]]) -> GameFiles {
        GameFiles(self, made: made.merging(Dictionary(uniqueKeysWithValues: files.map { ($0.key.lowercased(), $0.value) })) { $1 })
    }

    /// Names of all files, in lower case.
    public var names: Set<String> { Set(loose.keys).union(archive.names).union(packed.keys).union(made.keys) }

    public func contains(_ name: String) -> Bool {
        let name = name.lowercased()
        return made[name] != nil || loose[name] != nil || packed[name] != nil || archive.contains(name)
    }

    public func read(_ name: String) throws -> [UInt8] {
        let name = name.lowercased()
        if let bytes = made[name] { return bytes }
        if let url = loose[name] { return [UInt8](try Data(contentsOf: url)) }
        if let file = packed[name] {
            let pack = try pack(file.pack)
            guard file.offset + file.size <= pack.count else { throw FormatError.corrupt("\(name) lies outside \(file.pack)") }
            return Array(pack[file.offset..<file.offset + file.size])
        }
        guard let bytes = try archive.read(name) else { throw FormatError.missingFile(name) }
        return bytes
    }

    /// A track of the game's CD, nil if the copy does not have it.
    public func music(track: Int) -> URL? { tracks[track] }

    /// A film of the smk folder, such as "INTROF01.SMK"; nil if the copy does not have it.
    public func film(_ name: String) -> URL? { films[name.lowercased()] }

    /// A sound as a .WAV file. Many are kept as .GPW files, which have 28 bytes in front of that.
    /// - Parameter name: with or without extension.
    public func sound(_ name: String) throws -> [UInt8] {
        let stem = name.lowercased().prefix { $0 != "." }
        if contains(stem + ".wav") { return try read(stem + ".wav") }
        let bytes = try read(stem + ".gpw"), header = 28
        guard bytes.starts(with: Array("GAS0".utf8)), bytes.dropFirst(header).starts(with: Array("RIFF".utf8)) else { throw FormatError.corrupt("\(stem).gpw is not a sound") }
        return Array(bytes[header...])
    }

    private func pack(_ name: String) throws -> [UInt8] {
        if let pack = packs.withLock({ $0[name] }) { return pack }
        guard let bytes = try archive.read(name) else { throw FormatError.missingFile(name) }
        packs.withLock { $0[name] = bytes }
        return bytes
    }

    /// The missions in the installation, by file name without extension.
    public var missions: [String] {
        loose.keys.filter { $0.hasSuffix(".msn") }.map { String($0.dropLast(4)).uppercased() }.sorted()
    }

    /// - Parameter name: without extension.
    public func containsPicture(_ name: String) -> Bool { [".map", ".m16", ".vqm"].contains { contains(name + $0) } }

    /// Decodes the picture a mesh or definition refers to. The same picture exists in up to three formats; the one with
    /// the most pixels is used, and the 16-bit one when they are equal.
    public func picture(_ name: String, palette: Palette) throws -> Picture? {
        let stem = name.lowercased().prefix { $0 != "." }
        var best: Picture?
        func offer(_ candidate: Picture) {
            if candidate.width * candidate.height > (best.map { $0.width * $0.height } ?? 0) { best = candidate }
        }
        if contains(stem + ".m16") { offer(try Picture(m16: try read(stem + ".m16"))) }
        if contains(stem + ".vqm") {
            offer(try Picture(vqm: try read(stem + ".vqm"), palette: palette) { name throws(FormatError) in
                guard let bytes = try? read(name) else { throw .missingFile(name) }
                return try CodeBook(bytes)
            })
        }
        if contains(stem + ".map") { offer(try Picture(map: try read(stem + ".map"), palette: palette)) }
        return best
    }
}
