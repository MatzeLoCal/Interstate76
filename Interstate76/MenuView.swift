import AppKit
import AVFoundation
import I76Formats
import I76World
import MetalKit

/// The original's menus outside the missions (see `Menus`), drawn with Metal like the screens between the missions:
/// the mouse points and clicks, the keyboard types the name of a bookmark, Escape goes back to the pad.
@MainActor
final class MenuView: MTKView, MTKViewDelegate {
    private(set) var menus: Menus
    let shell: ShellRenderer
    /// Told what the player chose.
    private let answer: (Menus.Outcome) -> Void
    /// Goes on pressing while the mouse button is held on an arrow.
    private var held: Timer?
    private var sound: AVAudioPlayer?

    init(device: MTLDevice, menus: Menus, isMute: Bool, answer: @escaping (Menus.Outcome) -> Void) throws {
        self.menus = menus
        self.answer = answer
        shell = try ShellRenderer(device: device)
        super.init(frame: .zero, device: device)
        colorPixelFormat = ShellRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Drawn when something changes, not by the display.
        isPaused = true
        enableSetNeedsDisplay = true
        delegate = self
        if !isMute {
            sound = try? AVAudioPlayer(data: Data(menus.art.click))
            sound?.prepareToPlay()
        }
        shell.show(menus.draw())
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let (x, y) = shell.place(of: convert(event.locationInWindow, from: nil), in: bounds.size)
        point(x: x, y: y)
    }

    override func mouseDown(with event: NSEvent) {
        let (x, y) = shell.place(of: convert(event.locationInWindow, from: nil), in: bounds.size)
        held?.invalidate()
        held = nil
        press(x: x, y: y)
        guard menus.repeats(x: x, y: y) else { return }
        // Every tenth of a second while the button is held (0x100130fa).
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.press(x: x, y: y) }
        }
        RunLoop.main.add(timer, forMode: .common)
        held = timer
    }

    override func mouseUp(with event: NSEvent) {
        held?.invalidate()
        held = nil
    }

    /// Control Configuration waits for a key after a click with the right button.
    override func rightMouseDown(with event: NSEvent) {
        let (x, y) = shell.place(of: convert(event.locationInWindow, from: nil), in: bounds.size)
        rightClick(x: x, y: y)
    }

    func rightClick(x: Int, y: Int) {
        menus.rightClick(x: x, y: y)
        settle(nil)
    }

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command) else { return super.keyDown(with: event) }
        if menus.isWaitingForKey {
            if !event.isARepeat { press(macKey: Key.place(event)) }
            return
        }
        switch event.keyCode {
        case 53: settle(menus.escape())
        case 36, 76: settle(menus.enter())
        case 51, 117:
            menus.erase()
            settle(nil)
        default:
            menus.type(event.characters ?? "")
            settle(nil)
        }
    }

    /// The pointer at a place of the 640 x 480 screen.
    func point(x: Int, y: Int) {
        if menus.point(x: x, y: y) { settle(nil) }
    }

    /// A click at a place of the 640 x 480 screen.
    func press(x: Int, y: Int) {
        let clicks = menus.clicks
        let outcome = menus.click(x: x, y: y)
        if menus.clicks != clicks {
            sound?.currentTime = 0
            sound?.play()
        }
        settle(outcome)
    }

    func type(_ text: String) {
        menus.type(text)
        settle(nil)
    }

    /// For test runs: time goes on for the credits.
    func pass(_ seconds: Double) {
        menus.advance(seconds)
        settle(nil)
    }

    /// A key while Control Configuration waits for one.
    func press(macKey code: UInt16) {
        menus.press(macKey: code)
        settle(nil)
    }

    func enter() { settle(menus.enter()) }
    func escape() { settle(menus.escape()) }

    func open(_ page: Menus.Page) {
        menus.open(page)
        settle(nil)
    }

    private func settle(_ outcome: Menus.Outcome?) {
        shell.show(menus.draw())
        needsDisplay = true
        moves(menus.isMoving)
        if let outcome { answer(outcome) }
    }

    /// The credits are drawn by the display; otherwise only when something changes.
    private var lastFrame: CFTimeInterval?
    private func moves(_ isMoving: Bool) {
        guard isMoving == isPaused else { return }
        lastFrame = nil
        isPaused = !isMoving
        enableSetNeedsDisplay = !isMoving
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        if menus.isMoving {
            let now = CACurrentMediaTime()
            menus.advance(min(now - (lastFrame ?? now), 0.1))
            lastFrame = now
            shell.show(menus.draw())
            if !menus.isMoving { moves(false) }
        }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let commands = shell.queue.makeCommandBuffer() else { return }
        shell.draw(pass, size: drawableSize, in: commands)
        commands.present(drawable)
        commands.commit()
    }
}
