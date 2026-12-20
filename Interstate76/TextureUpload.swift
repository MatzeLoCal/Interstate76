import I76Formats
import Metal

/// Turns the game's pictures into Metal textures, each one once.
@MainActor
struct TextureUpload {
    private let device: MTLDevice
    private let files: GameFiles
    private let palette: Palette
    private let commands: MTLCommandBuffer
    private let blit: MTLBlitCommandEncoder
    private var known: [String: MTLTexture] = [:]
    private let white: MTLTexture
    private(set) var missing: Set<String> = []

    init(device: MTLDevice, queue: MTLCommandQueue, files: GameFiles, palette: Palette) throws {
        guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { throw SceneRenderer.Failure.noMetal }
        self.device = device
        self.files = files
        self.palette = palette
        self.commands = commands
        self.blit = blit
        white = try TextureUpload.make(device, width: 1, height: 1, layers: nil, label: "white")
        white.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 255, count: 4), bytesPerRow: 4)
    }

    static func make(_ device: MTLDevice, width: Int, height: Int, layers: Int?, label: String) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: true)
        if let layers {
            descriptor.textureType = .type2DArray
            descriptor.arrayLength = layers
        }
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw SceneRenderer.Failure.outOfMemory(label) }
        texture.label = label
        return texture
    }

    private mutating func picture(_ name: String) -> Picture? {
        do {
            if let picture = try files.picture(name, palette: palette) { return picture }
            missing.insert(name)
        } catch {
            missing.insert("\(name): \(error)")
        }
        return nil
    }

    /// The texture for a picture, plain white when the name is empty or the picture cannot be read.
    mutating func texture(_ name: String) throws -> MTLTexture {
        let key = name.lowercased().prefix { $0 != "." }
        guard !key.isEmpty else { return white }
        if let texture = known[String(key)] { return texture }
        guard let picture = picture(String(key)) else {
            known[String(key)] = white
            return white
        }
        let texture = try texture(picture, label: String(key))
        known[String(key)] = texture
        return texture
    }

    func texture(_ picture: Picture, label: String) throws -> MTLTexture {
        let texture = try TextureUpload.make(device, width: picture.width, height: picture.height, layers: nil, label: label)
        texture.replace(region: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0,
                        withBytes: picture.pixels, bytesPerRow: picture.width * 4)
        if texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
        return texture
    }

    /// The frame of the rear mirror and its glass. Colour 1 of the picture lies outside of both.
    func mirror(_ name: String) throws -> (frame: MTLTexture, glass: MTLTexture) {
        let bytes = try files.read(name + ".map")
        return (try texture(try Picture(map: bytes, palette: palette, clear: [1, Picture.clear]), label: "mirror frame"),
                try texture(try Picture(map: bytes, palette: palette, clear: Set(0..<Picture.clear)), label: "mirror glass"))
    }

    /// Pictures of equal size as the layers of one texture.
    mutating func array(_ names: [String]) throws -> MTLTexture {
        let pictures = names.map { picture($0) }
        let width = pictures.compactMap { $0?.width }.max() ?? 1, height = pictures.compactMap { $0?.height }.max() ?? 1
        let texture = try TextureUpload.make(device, width: width, height: height, layers: max(names.count, 1), label: "horizon")
        for (i, picture) in pictures.enumerated() {
            let fits = picture.map { $0.width == width && $0.height == height } ?? false
            let pixels = fits ? picture!.pixels : [UInt8](repeating: 0, count: width * height * 4)
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, slice: i, withBytes: pixels,
                            bytesPerRow: width * 4, bytesPerImage: width * height * 4)
        }
        if texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
        return texture
    }

    func finish() {
        blit.endEncoding()
        commands.commit()
    }
}
