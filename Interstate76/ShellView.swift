import AppKit
import I76Formats
import I76World
import ImageIO
import MetalKit
import UniformTypeIdentifiers

/// Draws the shell's screen or a film with Metal: the picture (640 x 480 for both) as a texture, as large as the
/// target allows with its sides kept, black around it.
@MainActor
final class ShellRenderer {
    static let format: MTLPixelFormat = .bgra8Unorm
    let queue: MTLCommandQueue
    let width: Int, height: Int
    private let pipeline: MTLRenderPipelineState
    private let texture: MTLTexture

    init(device: MTLDevice, width: Int = ShellCanvas.width, height: Int = ShellCanvas.height) throws {
        (self.width, self.height) = (width, height)
        guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { throw SceneRenderer.Failure.noMetal }
        self.queue = queue
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "shell"
        descriptor.vertexFunction = library.makeFunction(name: "shellVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "shellFragment")
        descriptor.colorAttachments[0].pixelFormat = ShellRenderer.format
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let picture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        picture.storageMode = .shared
        picture.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: picture) else { throw SceneRenderer.Failure.outOfMemory("shell") }
        texture.label = "shell"
        self.texture = texture
    }

    func show(_ canvas: ShellCanvas) { show(rgba: canvas.colours) }

    /// Red, green, blue and alpha, `width` x `height`.
    func show(rgba colours: [UInt8]) {
        guard colours.count == width * height * 4 else { return }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: colours, bytesPerRow: width * 4)
    }

    /// How much of the target's width and height the picture takes.
    func scale(_ size: CGSize) -> SIMD2<Float> {
        guard size.width > 0, size.height > 0 else { return [1, 1] }
        let aspect = Float(size.width / size.height), picture = Float(width) / Float(height)
        return aspect > picture ? [picture / aspect, 1] : [1, aspect / picture]
    }

    /// The place of the 640 x 480 screen under a point of a view of this size.
    func place(of point: NSPoint, in size: CGSize) -> (x: Int, y: Int) {
        let scale = self.scale(size)
        let width = size.width * CGFloat(scale.x), height = size.height * CGFloat(scale.y)
        let x = (point.x - (size.width - width) / 2) / width * CGFloat(self.width)
        let y = ((size.height + height) / 2 - point.y) / height * CGFloat(self.height)
        return (Int(x.rounded(.down)), Int(y.rounded(.down)))
    }

    func draw(_ pass: MTLRenderPassDescriptor, size: CGSize, in commands: MTLCommandBuffer) {
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "shell"
        var scale = self.scale(size)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
    }

    /// Draws into a texture of its own and writes it as a PNG file.
    func write(width: Int, height: Int, device: MTLDevice, to url: URL) throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: ShellRenderer.format, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor), let commands = queue.makeCommandBuffer() else { throw SceneRenderer.Failure.noMetal }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        draw(pass, size: CGSize(width: width, height: height), in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let layout = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let image: CGImage? = pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            return CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: layout)?.makeImage()
        }
        guard let image, let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw FormatError.corrupt("cannot write \(url.path)")
        }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw FormatError.corrupt("cannot write \(url.path)") }
    }
}

/// The original's screens between two missions of the trip, worked with the mouse.
@MainActor
final class ShellView: MTKView, MTKViewDelegate {
    private(set) var workshop: Workshop
    let shell: ShellRenderer
    /// Told what the player asks for, and of every change to the trip.
    private let answer: (Workshop.Outcome?, Trip) -> Void
    /// Escape: the Options pad opens over the screens (0x1001da71).
    var escaped: (() -> Void)?
    /// Goes on pressing while the mouse button is held on a DEFENSE button.
    private var held: Timer?

    init(device: MTLDevice, workshop: Workshop, answer: @escaping (Workshop.Outcome?, Trip) -> Void) throws {
        self.workshop = workshop
        self.answer = answer
        shell = try ShellRenderer(device: device)
        super.init(frame: .zero, device: device)
        colorPixelFormat = ShellRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Drawn when something changes, not by the display.
        isPaused = true
        enableSetNeedsDisplay = true
        delegate = self
        shell.show(workshop.draw())
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !event.modifierFlags.contains(.command), let escaped { escaped() } else { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        let (px, py) = shell.place(of: convert(event.locationInWindow, from: nil), in: bounds.size)
        held?.invalidate()
        held = nil
        press(x: px, y: py)
        guard workshop.repeats(x: px, y: py) else { return }
        // The shell presses again every tenth of a second until the button is let go, wherever the pointer goes
        // meanwhile (0x10024ea1).
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.press(x: px, y: py) }
        }
        RunLoop.main.add(timer, forMode: .common)
        held = timer
    }

    override func mouseUp(with event: NSEvent) {
        held?.invalidate()
        held = nil
    }

    /// A click at a place of the 640 x 480 screen.
    func press(x: Int, y: Int) {
        let before = workshop.trip
        let outcome = workshop.click(x: x, y: y)
        shell.show(workshop.draw())
        needsDisplay = true
        if outcome != nil || workshop.trip != before { answer(outcome, workshop.trip) }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let commands = shell.queue.makeCommandBuffer() else { return }
        shell.draw(pass, size: drawableSize, in: commands)
        commands.present(drawable)
        commands.commit()
    }
}
