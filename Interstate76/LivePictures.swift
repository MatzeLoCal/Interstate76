import I76Formats
import I76World
import Metal

/// The pictures of the instruments on the GPU. Each has three textures that take turns, so that none is written while an
/// earlier frame still reads it.
@MainActor
final class LivePictures {
    private struct Entry {
        var version = 0
        var textures: [MTLTexture] = []
        var current = 0
    }

    private let device: MTLDevice
    private var entries: [Instruments.Panel: Entry] = [:]

    init(device: MTLDevice) { self.device = device }

    func texture(_ panel: Instruments.Panel) -> MTLTexture? { entries[panel].map { $0.textures[$0.current] } }

    /// Uploads what has changed. Call it once per frame.
    func update(_ instruments: Instruments, in commands: MTLCommandBuffer) {
        let changed = instruments.shown.filter { entries[$0.key]?.version != $0.value.version }
        guard !changed.isEmpty, let blit = commands.makeBlitCommandEncoder() else { return }
        for (panel, shown) in changed {
            let picture = shown.picture
            var entry = entries[panel] ?? Entry()
            if entry.textures.first.map({ $0.width != picture.width || $0.height != picture.height }) ?? true {
                entry.textures = (0..<3).compactMap { _ in try? TextureUpload.make(device, width: picture.width, height: picture.height, layers: nil, label: panel.rawValue) }
                guard entry.textures.count == 3 else { continue }
            }
            entry.version = shown.version
            entry.current = (entry.current + 1) % 3
            let texture = entry.textures[entry.current]
            texture.replace(region: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0, withBytes: picture.pixels, bytesPerRow: picture.width * 4)
            if texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
            entries[panel] = entry
        }
        blit.endEncoding()
    }
}
