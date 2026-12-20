import Foundation
import I76Formats

/// The tests read an installed copy of the game. Its folder is passed as the environment variable I76_DATA, so that no
/// path and no game file is part of the project. With `xcodebuild test`, name it TEST_RUNNER_I76_DATA.
enum TestData {
    static let folder: URL? = ProcessInfo.processInfo.environment["I76_DATA"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    static func files() throws -> GameFiles {
        guard let folder else { throw FormatError.missingFile("the folder named by I76_DATA") }
        return try GameFiles(folder: folder)
    }

    /// The Nitro Pack, in the environment variable I76_NITRO (TEST_RUNNER_I76_NITRO). Its tests are left out without it.
    static let nitroFolder: URL? = ProcessInfo.processInfo.environment["I76_NITRO"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    static func nitroFiles() throws -> GameFiles {
        guard let nitroFolder else { throw FormatError.missingFile("the folder named by I76_NITRO") }
        return try GameFiles(folder: nitroFolder)
    }

    static func archive() throws -> ZFSArchive {
        guard let folder else { throw FormatError.missingFile("the folder named by I76_DATA") }
        return try ZFSArchive(contentsOf: folder.appendingPathComponent("I76.ZFS"))
    }
}
