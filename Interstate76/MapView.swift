import AppKit
import I76Formats
import MetalKit

/// Skeeter's map of the area, which the M key shows in place of the game (0x49cdf0). Each mission names one picture of
/// 640 x 480 (WRLD +0x79); it is drawn whole, as large as the window allows.
@MainActor
final class MapView: MTKView, MTKViewDelegate {
    private(set) var picture: ShellRenderer?

    init(device: MTLDevice) {
        super.init(frame: .zero, device: device)
        colorPixelFormat = ShellRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Drawn when it is shown or its size changes, not 60 times a second.
        isPaused = true
        enableSetNeedsDisplay = true
        isHidden = true
        autoresizingMask = [.width, .height]
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    /// The map of a mission. Without one, M does nothing; the original says "No map specified for this mission".
    func load(_ name: String, files: GameFiles, palette: Palette) {
        picture = nil
        isShown = false
        guard !name.isEmpty, let device, let map = try? files.picture(name, palette: palette),
              let renderer = try? ShellRenderer(device: device, width: map.width, height: map.height) else { return }
        renderer.show(rgba: map.pixels)
        picture = renderer
    }

    var isShown: Bool {
        get { !isHidden }
        set {
            isHidden = !newValue
            if newValue { needsDisplay = true }
        }
    }

    /// Keys go to the game, which closes the map.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let picture, let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let commands = picture.queue.makeCommandBuffer() else { return }
        picture.draw(pass, size: drawableSize, in: commands)
        commands.present(drawable)
        commands.commit()
    }
}
