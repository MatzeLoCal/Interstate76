import I76Formats
import I76World
import Metal
import simd

/// Draws one mission with Metal.
@MainActor
final class SceneRenderer {
    static let colorFormat = MTLPixelFormat.bgra8Unorm
    static let depthFormat = MTLPixelFormat.depth32Float
    static let samples = 4

    // Laid out like the structs in Shaders.metal.
    private struct FrameUniforms {
        var viewProjection: simd_float4x4
        var clipToWorld: simd_float4x4
        var forward: SIMD4<Float>
        var sun: SIMD4<Float>
        var look: SIMD4<Float>
    }

    private struct PlacedUniforms {
        var transform: Transform
        var anchor: SIMD4<Float>
        var strength: Float
        var plain: Float = 0
    }

    private struct SpriteUniforms {
        /// The picture runs from the first corner to the second and from the first to the third.
        var places: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        var opacity: Float
        /// Negative for what glows.
        var light: Float
    }

    /// A picture in the world, seen from the viewer.
    private struct Quad {
        var uniforms: SpriteUniforms
        var texture: MTLTexture
        var distance: Float
    }

    private struct SkyUniforms {
        var horizonPictures: UInt32 = 0
        var isPlain: UInt32 = 0
        var plain = SIMD4<Float>()
    }

    private struct Batch {
        var picture: Picture
        var vertices: MTLBuffer
        var indices: MTLBuffer
        var count: Int
    }

    private enum Picture {
        case still(MTLTexture)
        case film(Film, [MTLTexture])
        case live(Instruments.Panel)
        case mirror(frame: MTLTexture, glass: MTLTexture)
    }

    private struct DrawnModel {
        var batches: [Batch]
        var isFlat: Bool
        /// Parts that turn to the viewer, and where they stand.
        var facing: [(place: SIMD3<Float>, batches: [Batch])]
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let scenePipeline: MTLRenderPipelineState
    private let skyPipeline: MTLRenderPipelineState
    private let spritePipeline: MTLRenderPipelineState
    private let mirrorPipeline: MTLRenderPipelineState
    private let sceneDepth: MTLDepthStencilState
    private let spriteDepth: MTLDepthStencilState
    private let markDepth: MTLDepthStencilState
    private let skyDepth: MTLDepthStencilState
    private let repeating: MTLSamplerState
    private let clamped: MTLSamplerState

    private var lighting: [SIMD4<Float>]
    private var sun: SIMD4<Float>
    private let strength: Float
    private var ground: [Batch] = []
    private var roads: [Batch] = []
    private var models: [DrawnModel] = []
    private var instances: [Instance] = []
    private var spritePictures: [MTLTexture] = []
    /// The colour of bullets.
    private let spark: MTLTexture
    private let livePictures: LivePictures
    private let reflection: MTLTexture
    private let reflectionPass = MTLRenderPassDescriptor()
    private var clouds: MTLTexture
    private var horizon: MTLTexture
    private var horizonPictures: UInt32 = 0
    /// The sky without clouds: the first pixel of the cloud picture (0x4054ef), or colour 0xef without one.
    private var plainSky = SIMD4<Float>()
    /// Graphic Detail of the Escape pad: brightness, visibility range, clouds, horizon and ground pictures.
    var graphics = Settings()
    /// Of the picture being drawn, in seconds since the start.
    private var time = 0.0
    /// Pictures the scene asks for that could not be loaded.
    private(set) var missingPictures: [String] = []

    enum Failure: Error { case noMetal, outOfMemory(String) }

    init(device: MTLDevice, scene: MissionScene, files: GameFiles) throws {
        guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { throw Failure.noMetal }
        self.device = device
        self.queue = queue

        func pipeline(_ vertex: String, _ fragment: String, blended: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = vertex
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = SceneRenderer.colorFormat
            descriptor.depthAttachmentPixelFormat = SceneRenderer.depthFormat
            descriptor.rasterSampleCount = SceneRenderer.samples
            if blended, let color = descriptor.colorAttachments[0] {
                color.isBlendingEnabled = true
                (color.sourceRGBBlendFactor, color.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
                (color.sourceAlphaBlendFactor, color.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        scenePipeline = try pipeline("sceneVertex", "sceneFragment")
        skyPipeline = try pipeline("skyVertex", "skyFragment")
        spritePipeline = try pipeline("spriteVertex", "spriteFragment", blended: true)
        mirrorPipeline = try pipeline("sceneVertex", "mirrorFragment")

        func depthState(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = compare
            descriptor.isDepthWriteEnabled = write
            guard let state = device.makeDepthStencilState(descriptor: descriptor) else { throw Failure.outOfMemory("depth state") }
            return state
        }
        sceneDepth = try depthState(.greaterEqual, write: true)
        skyDepth = try depthState(.equal, write: false)
        spriteDepth = try depthState(.greaterEqual, write: false)
        markDepth = try depthState(.always, write: false)

        func sampler(_ mode: MTLSamplerAddressMode) throws -> MTLSamplerState {
            let descriptor = MTLSamplerDescriptor()
            descriptor.minFilter = .linear
            descriptor.magFilter = .linear
            descriptor.mipFilter = .linear
            descriptor.maxAnisotropy = 8
            descriptor.sAddressMode = mode
            descriptor.tAddressMode = mode
            guard let state = device.makeSamplerState(descriptor: descriptor) else { throw Failure.outOfMemory("sampler") }
            return state
        }
        repeating = try sampler(.repeat)
        clamped = try sampler(.clampToEdge)

        livePictures = LivePictures(device: device)
        spark = try SceneRenderer.target(device, SceneRenderer.colorFormat, SIMD2(1, 1), usage: .shaderRead, storage: .shared)
        spark.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [150, 235, 255, 255] as [UInt8], bytesPerRow: 4)
        reflection = try SceneRenderer.target(device, SceneRenderer.colorFormat, SceneRenderer.reflectionSize, usage: [.renderTarget, .shaderRead])
        try reflectionPass.draw(into: reflection, device: device)

        lighting = scene.lightRamp.factors.map { SIMD4($0, 1) }
        sun = SIMD4(scene.daylight.direction, 0)
        strength = scene.daylight.strength

        var upload = try TextureUpload(device: device, queue: queue, files: files, palette: scene.palette)
        func batch(_ mesh: Mesh, _ picture: Picture) throws -> Batch? {
            guard !mesh.indices.isEmpty else { return nil }
            guard let vertices = device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<Vertex>.stride),
                  let indices = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * 4) else { throw Failure.outOfMemory("mesh") }
            return Batch(picture: picture, vertices: vertices, indices: indices, count: mesh.indices.count)
        }
        let mirror = scene.cockpit?.mirror
        func picture(_ name: String, of model: Int? = nil) throws -> Picture {
            if let model, model == scene.cockpit?.inside, let panel = Instruments.Panel(rawValue: name) { return .live(panel) }
            if let model, model == mirror, name == "zmiri101" {
                let (frame, glass) = try upload.mirror(name)
                return .mirror(frame: frame, glass: glass)
            }
            guard let film = scene.films[name] else { return .still(try upload.texture(name)) }
            return .film(film, try film.pictures.map { try upload.texture($0) })
        }
        func batches(_ meshes: [String: Mesh], of model: Int? = nil) throws -> [Batch] {
            try meshes.sorted { $0.key < $1.key }.compactMap { try batch($0.value, picture($0.key, of: model)) }
        }
        let groundPicture = Picture.still(try upload.texture(SceneRenderer.groundPicture(scene.mission.world.ground, files: files)))
        ground = try scene.groundMeshes.compactMap { try batch($0, groundPicture) }
        roads = try batches(scene.roads.meshes)
        models = try scene.models.enumerated().map { i, model in
            DrawnModel(batches: try batches(model.meshes, of: i), isFlat: model.isFlat, facing: try model.facing.map { ($0.place, try batches($0.meshes)) })
        }
        instances = scene.instances
        spritePictures = try scene.fireworks.pictures.map { try upload.texture($0) }
        clouds = try upload.texture(scene.mission.world.sky)
        horizon = try upload.array(scene.horizon)
        horizonPictures = scene.horizon.isEmpty ? 0 : UInt32(scene.horizon.count)
        let cloudFile = try? files.read(scene.mission.world.sky), first = cloudFile.flatMap { $0.count > 8 ? Int($0[8]) : nil } ?? 0xef
        plainSky = SIMD4(SIMD3<Float>(scene.palette.colors[first]) / 255, 1)
        upload.finish()
        missingPictures = upload.missing.sorted()
    }

    /// Ground pictures come in a series for different distances, counted in the fifth letter. The second one is the
    /// largest; the GPU makes the smaller ones itself.
    private static func groundPicture(_ name: String, files: GameFiles) -> String {
        var letters = Array(name.lowercased().prefix { $0 != "." })
        guard letters.count > 4, letters[4] == "1" else { return name }
        letters[4] = "2"
        let second = String(letters)
        return files.contains(second + ".m16") || files.contains(second + ".vqm") ? second : name
    }

    /// - Parameter seat: the player sits in the car and `camera` is their eye.
    func draw(camera: Camera, drive: Drive?, seat: DriversSeat? = nil, size: SIMD2<Int>, pass: MTLRenderPassDescriptor, in commands: MTLCommandBuffer) {
        time = drive?.time ?? 0
        guard let drive, let seat else { return draw(camera, drive, moving: drive?.instances ?? [], size: size, pass: pass, in: commands) }
        livePictures.update(seat.instruments, in: commands)
        let around = drive.instances(withPlayer: false)
        if seat.showsMirror, seat.cockpit.mirror != nil {
            let size = SceneRenderer.reflectionSize, height = 2 * atan(tan(Cockpit.mirrorWidth / 2) * Float(size.y) / Float(size.x))
            draw(Camera(seat.mirror(in: drive), fieldOfView: height), drive, moving: around, isMirror: true, size: size, pass: reflectionPass, in: commands)
        }
        draw(camera, drive, moving: around + seat.instances(in: drive), size: size, pass: pass, in: commands)
    }

    private func draw(_ camera: Camera, _ drive: Drive?, moving: [MovingInstance], isMirror: Bool = false, size: SIMD2<Int>, pass: MTLRenderPassDescriptor, in commands: MTLCommandBuffer) {
        let changes = drive?.changes ?? SceneryChanges()
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let aspect = Float(size.x) / Float(max(size.y, 1))
        // The mirror's picture is made brighter where it is shown.
        let look = SIMD4<Float>(isMirror ? 1 : graphics.brightnessPower, 0, 0, 0)
        let uniforms = FrameUniforms(viewProjection: camera.viewProjection(aspect: aspect, far: graphics.farDistance), clipToWorld: camera.clipToWorld(aspect: aspect),
                                     forward: SIMD4(camera.forward, 0), sun: sun, look: look)
        // The light table follows the other values in the same buffer.
        var bytes = withUnsafeBytes(of: uniforms) { Array($0) }
        lighting.withUnsafeBytes { bytes += $0 }
        encoder.setVertexBytes(bytes, length: bytes.count, index: 1)
        encoder.setFragmentBytes(bytes, length: bytes.count, index: 1)
        encoder.setFragmentSamplerState(repeating, index: 0)
        encoder.setFragmentSamplerState(clamped, index: 1)

        encoder.setRenderPipelineState(scenePipeline)
        encoder.setDepthStencilState(sceneDepth)
        encoder.setFrontFacing(.clockwise)
        encoder.setCullMode(.back)
        // The original lights the ground at full strength at any hour; night maps have dark ground pictures.
        // It is stored in world coordinates. A round place near the camera is taken off first, which is exact.
        let anchor = (camera.position / 64).rounded(.toNearestOrEven) * 64
        draw(ground, at: move(matrix_identity_float4x4, to: anchor - camera.position), anchor: SIMD3<Float>(anchor), strength: 1,
             plain: graphics[.terrainTextures] == 0, encoder)
        // Roads lie on the ground; the bias keeps the two apart in the distance.
        encoder.setDepthBias(64, slopeScale: 2, clamp: 0.01)
        draw(roads, at: move(matrix_identity_float4x4, to: anchor - camera.position), anchor: SIMD3<Float>(anchor), strength: strength, encoder)
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        // Junctions lie on the roads in the same way, and oil and fire on top of both.
        for isFlat in [false, true] {
            if isFlat { encoder.setDepthBias(96, slopeScale: 3, clamp: 0.015) }
            for (i, instance) in instances.enumerated() {
                let place = SIMD3<Double>(instance.transform.origin) - camera.position
                changes.forEachModel(of: instance, at: i) { model in
                    if models[model].isFlat == isFlat { draw(models[model], at: move(instance.transform, to: place), encoder) }
                }
            }
            if isFlat { encoder.setDepthBias(128, slopeScale: 4, clamp: 0.02) }
            for instance in moving where models[instance.model].isFlat == isFlat {
                let place = instance.position - camera.position + SIMD3<Double>(instance.turn.origin)
                draw(models[instance.model], at: move(instance.turn, to: place), encoder)
            }
        }
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)

        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(skyPipeline)
        encoder.setDepthStencilState(skyDepth)
        var sky = SkyUniforms(horizonPictures: graphics[.horizon] == 0 ? 0 : horizonPictures, isPlain: graphics[.clouds] == 0 ? 1 : 0, plain: plainSky)
        encoder.setFragmentBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 2)
        encoder.setFragmentTexture(clouds, index: 0)
        encoder.setFragmentTexture(horizon, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if let drive {
            // The farthest first because one shines through the other. The frame around the target lies over everything else.
            let quads = quads(drive.sprites, camera) + drive.streaks.compactMap { quad($0, camera) }
            draw(quads.sorted { $0.distance > $1.distance }, encoder, depth: spriteDepth)
            if !isMirror { draw(self.quads(drive.marks(seenFrom: camera.position), camera), encoder, depth: markDepth) }
        }
        encoder.endEncoding()
    }

    /// Smoke, explosions and signs.
    private func quads(_ sprites: [Sprite], _ camera: Camera) -> [Quad] {
        sprites.compactMap { sprite in
            let place = SIMD3<Float>(sprite.position - camera.position), distance = simd_length(place)
            // Smoke that blows past the camera thins out instead of covering the view. The original does not do this.
            let isSmoke = !sprite.isUpright && !sprite.isMark, opacity = isSmoke ? sprite.opacity * min(max((distance - 2) / 6, 0), 1) : sprite.opacity
            guard opacity > 0 else { return nil }
            var right = camera.right, up = camera.up
            if sprite.isUpright {
                let turn = SceneRenderer.towardsViewer(place)
                (right, up) = (turn.direction(SIMD3(1, 0, 0)), turn.direction(SIMD3(0, 1, 0)))
            }
            func corner(_ x: Float, _ y: Float) -> SIMD4<Float> { SIMD4(place + right * x + up * y, 1) }
            let places = (corner(sprite.low.x, sprite.low.y), corner(sprite.high.x, sprite.low.y), corner(sprite.low.x, sprite.high.y), corner(sprite.high.x, sprite.high.y))
            return Quad(uniforms: SpriteUniforms(places: places, opacity: opacity, light: isSmoke ? strength : -1), texture: spritePictures[sprite.picture], distance: distance)
        }
    }

    /// Shots, trails and flames: a band that turns its broad side to the viewer.
    private func quad(_ streak: Streak, _ camera: Camera) -> Quad? {
        let from = SIMD3<Float>(streak.from - camera.position), to = SIMD3<Float>(streak.to - camera.position), middle = (from + to) / 2
        let across = simd_cross(to - from, middle), size = simd_length(across), distance = simd_length(middle)
        guard size > 0.0001 else { return nil }
        // Bullets are never thinner than about a pixel.
        let thinnest = streak.picture == nil ? distance * 0.0012 : 0, side = across / (2 * size)
        func corner(_ place: SIMD3<Float>, _ side: SIMD3<Float>, _ width: Float) -> SIMD4<Float> { SIMD4(place + side * max(width, thinnest), 1) }
        let places = (corner(from, -side, streak.startWidth), corner(to, -side, streak.endWidth), corner(from, side, streak.startWidth), corner(to, side, streak.endWidth))
        let uniforms = SpriteUniforms(places: places, opacity: streak.opacity, light: streak.glows ? -1 : strength)
        return Quad(uniforms: uniforms, texture: streak.picture.map { spritePictures[$0] } ?? spark, distance: distance)
    }

    private func draw(_ quads: [Quad], _ encoder: MTLRenderCommandEncoder, depth: MTLDepthStencilState) {
        guard !quads.isEmpty else { return }
        encoder.setRenderPipelineState(spritePipeline)
        encoder.setDepthStencilState(depth)
        for quad in quads {
            var uniforms = quad.uniforms
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SpriteUniforms>.stride, index: 2)
            encoder.setFragmentTexture(quad.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// Upright, and turned so that the viewer looks along the z axis. `place` is seen from the viewer.
    private static func towardsViewer(_ place: SIMD3<Float>) -> Transform {
        let distance = max(simd_length(SIMD2(place.x, place.z)), 0.001), forward = SIMD3(place.x, 0, place.z) / distance
        return Transform(SIMD4(forward.z, 0, -forward.x, 0), SIMD4(0, 1, 0, 0), SIMD4(forward, 0), SIMD4(place, 1))
    }

    private func draw(_ model: DrawnModel, at transform: Transform, _ encoder: MTLRenderCommandEncoder) {
        draw(model.batches, at: transform, strength: strength, encoder)
        for part in model.facing { draw(part.batches, at: SceneRenderer.towardsViewer(transform.point(part.place)), strength: strength, encoder) }
    }

    private func move(_ transform: Transform, to place: SIMD3<Double>) -> Transform {
        var moved = transform
        moved.columns.3 = SIMD4(SIMD3<Float>(place), 1)
        return moved
    }

    private func draw(_ batches: [Batch], at transform: Transform, anchor: SIMD3<Float> = .zero, strength: Float, plain: Bool = false, _ encoder: MTLRenderCommandEncoder) {
        var placed = PlacedUniforms(transform: transform, anchor: SIMD4(anchor, 0), strength: strength, plain: plain ? 1 : 0)
        encoder.setVertexBytes(&placed, length: MemoryLayout<PlacedUniforms>.stride, index: 2)
        for batch in batches {
            encoder.setVertexBuffer(batch.vertices, offset: 0, index: 0)
            switch batch.picture {
            case .still(let texture): encoder.setFragmentTexture(texture, index: 0)
            case .film(let film, let textures): encoder.setFragmentTexture(textures[film.frame(at: time)], index: 0)
            case .live(let panel):
                guard let texture = livePictures.texture(panel) else { continue }
                encoder.setFragmentTexture(texture, index: 0)
                encoder.setFragmentSamplerState(clamped, index: 0)
            case .mirror(let frame, let glass):
                encoder.setRenderPipelineState(mirrorPipeline)
                encoder.setFragmentSamplerState(clamped, index: 0)
                encoder.setFragmentTexture(frame, index: 0)
                encoder.setFragmentTexture(glass, index: 1)
                encoder.setFragmentTexture(reflection, index: 2)
            }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: batch.count, indexType: .uint32, indexBuffer: batch.indices, indexBufferOffset: 0)
            switch batch.picture {
            case .still, .film: break
            case .live: encoder.setFragmentSamplerState(repeating, index: 0)
            case .mirror:
                encoder.setRenderPipelineState(scenePipeline)
                encoder.setFragmentSamplerState(repeating, index: 0)
            }
        }
    }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    /// Four times the size of the mirror's own picture.
    private static let reflectionSize = SIMD2(1024, 256)

    static func target(_ device: MTLDevice, _ format: MTLPixelFormat, _ size: SIMD2<Int>, samples: Int = 1, usage: MTLTextureUsage = .renderTarget,
                       storage: MTLStorageMode = .private) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.x, height: size.y, mipmapped: false)
        descriptor.usage = usage
        descriptor.storageMode = storage
        if samples > 1 {
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = samples
        }
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure.outOfMemory("render target") }
        return texture
    }
}

extension MTLRenderPassDescriptor {
    /// Prepares the pass for a picture outside the window: several samples per pixel and reversed depth.
    @MainActor
    func draw(into result: MTLTexture, device: MTLDevice) throws {
        let size = SIMD2(result.width, result.height)
        colorAttachments[0].texture = try SceneRenderer.target(device, SceneRenderer.colorFormat, size, samples: SceneRenderer.samples)
        colorAttachments[0].resolveTexture = result
        colorAttachments[0].loadAction = .clear
        colorAttachments[0].storeAction = .multisampleResolve
        depthAttachment.texture = try SceneRenderer.target(device, SceneRenderer.depthFormat, size, samples: SceneRenderer.samples)
        depthAttachment.loadAction = .clear
        depthAttachment.clearDepth = 0
        depthAttachment.storeAction = .dontCare
    }
}
