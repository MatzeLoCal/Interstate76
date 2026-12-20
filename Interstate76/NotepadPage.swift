import AppKit
import I76Formats
import I76World

/// Draws the notepad over the game: what there is to do, and how the mission ended.
@MainActor
struct NotepadPage {
    enum Content: Equatable {
        case goals([Notepad.Goal])
        /// - Parameters:
        ///   - hasNext: another mission follows.
        ///   - cheated: a cheat of the Play Options was on, so the mission does not count.
        case won([Notepad.Goal], hasNext: Bool, cheated: Bool = false)
        case lost(String?)
    }

    private let picture: CGImage?
    private let font: NSFont

    /// The original's picture is made for this size, and so are all measures below (0x45e2b0).
    private static let size = CGSize(width: 640, height: 480)
    private static let text = CGRect(x: 82, y: 102, width: 448, height: 280)
    private static let gap: CGFloat = 16

    init(files: GameFiles, palette: Palette) {
        picture = (try? files.picture("znpd6101", palette: palette)).flatMap { NotepadPage.image($0) }
        // The handwriting comes with the game. Without it the original takes Arial.
        let descriptor = (try? files.read("lee_____.ttf")).flatMap { CTFontManagerCreateFontDescriptorFromData(Data($0) as CFData) }
        font = descriptor.map { CTFontCreateWithFontDescriptor($0, 14, nil) as NSFont } ?? NSFont(name: "Arial Bold", size: 13) ?? .boldSystemFont(ofSize: 13)
    }

    /// Unlike the pictures of cars and houses this one begins with its top row.
    private static func image(_ picture: I76Formats.Picture) -> CGImage? {
        let row = picture.width * 4
        guard let provider = CGDataProvider(data: Data(picture.pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// - Parameter context: with the origin at the bottom left.
    func draw(_ content: Content, in context: CGContext, size: CGSize) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(.black)
        context.fill(CGRect(origin: .zero, size: size))
        let scale = min(size.width / NotepadPage.size.width, size.height / NotepadPage.size.height)
        context.translateBy(x: (size.width - NotepadPage.size.width * scale) / 2, y: (size.height - NotepadPage.size.height * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        if let picture { context.draw(picture, in: CGRect(origin: .zero, size: NotepadPage.size)) }

        var top = NotepadPage.size.height - NotepadPage.text.minY
        func write(_ text: String, crossedOut: Bool = false) {
            top -= self.write(text, below: top, crossedOut: crossedOut, in: context) + NotepadPage.gap
        }
        func write(_ goals: [Notepad.Goal]) { for goal in goals where !goal.isHidden { write(goal.text, crossedOut: goal.isReached) } }
        switch content {
        case .goals(let goals): write(goals)
        case .won(let goals, let hasNext, let cheated):
            write("Mission accomplished!")
            write(goals)
            // As i76.exe says it on its own pad (0x4fd018).
            if cheated { write("Cheaters aren't allowed to advance.") }
            write(hasNext ? "Return: on to the next mission" : "Return: once more from the start")
        case .lost(let reason):
            write(reason ?? "You have lost.")
            write("Return: try again")
        }
    }

    /// - Returns: the height of the text.
    private func write(_ text: String, below top: CGFloat, crossedOut: Bool, in context: CGContext) -> CGFloat {
        let color = CGColor(gray: 16 / 255, alpha: 1)
        let frames = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .init(kCTForegroundColorAttributeName as String): color]))
        let room = CGSize(width: NotepadPage.text.width, height: 1000)
        let needed = CTFramesetterSuggestFrameSizeWithConstraints(frames, CFRange(), nil, room, nil)
        let box = CGRect(x: NotepadPage.text.minX, y: top - ceil(needed.height), width: room.width, height: ceil(needed.height))
        let frame = CTFramesetterCreateFrame(frames, CFRange(), CGPath(rect: box, transform: nil), nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        guard crossedOut, let lines = CTFrameGetLines(frame) as? [CTLine] else { return box.height }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        context.setStrokeColor(CGColor(gray: 0.2, alpha: 1))
        context.setLineWidth(1)
        for (line, origin) in zip(lines, origins) {
            var ascent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, nil, nil), y = box.minY + origin.y + ascent * 0.4
            context.move(to: CGPoint(x: box.minX + origin.x, y: y))
            context.addLine(to: CGPoint(x: box.minX + origin.x + width, y: y))
        }
        context.strokePath()
        return box.height
    }
}

/// Lies over the game and shows the notepad.
@MainActor
final class NotepadView: NSView {
    var page: NotepadPage?
    var content: NotepadPage.Content? {
        didSet {
            guard content != oldValue else { return }
            isHidden = content == nil
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let content, let context = NSGraphicsContext.current?.cgContext else { return }
        page?.draw(content, in: context, size: bounds.size)
    }
}
