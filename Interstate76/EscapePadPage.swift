import AppKit
import I76Formats
import I76World

/// Draws the Escape pad over the game as i76.exe does (0x496870): the page's picture in the middle of a picture of
/// 640 x 480, the lines in the colour 0x101010, the selected one on a grey box with a black edge, an x in the box of each
/// switch that is on, the value of a line in its own column, and under a level an x for each of its steps.
@MainActor
struct EscapePadPage {
    private var pictures: [String: CGImage] = [:]
    /// The x of the boxes and of the levels' steps, 13 x 16 (6x1.vqm).
    private let cross: CGImage?
    /// Lee 18: the lines (font 2, 0x4fb048). Arial Bold 14: the buttons (font 1).
    private let hand: CTFont
    private let printed: CTFont

    private static let size = CGSize(width: 640, height: 480)
    private static let ink = CGColor(red: 16 / 255, green: 16 / 255, blue: 16 / 255, alpha: 1)
    /// GetStockObject(GRAY_BRUSH) and the black pen of a new device context.
    private static let box = CGColor(red: 128 / 255, green: 128 / 255, blue: 128 / 255, alpha: 1)
    /// The text of a line begins 3 pixels inside it, and the lines of a long text follow each other 24 apart (0x496ced, 0x4994b0).
    private static let inset = 3, step = 24

    init(files: GameFiles, palette: Palette) {
        for page in EscapePadPage.pages {
            if let picture = EscapePadPage.image(files, page.picture, palette) { pictures[page.picture] = picture }
        }
        cross = EscapePadPage.image(files, "6x1", palette)
        let lee = (try? files.read("lee_____.ttf")).flatMap { CTFontManagerCreateFontDescriptorFromData(Data($0) as CFData) }
        hand = EscapePadPage.font(lee.map { CTFontCreateWithFontDescriptor($0, 100, nil) } ?? CTFontCreateWithName("Arial" as CFString, 100, nil), cell: 18)
        printed = EscapePadPage.font(CTFontCreateWithName("Arial-BoldMT" as CFString, 100, nil), cell: 14)
    }

    /// CreateFontIndirect takes the height of the whole cell, ascent and descent; Core Text the height of the em.
    private static func font(_ font: CTFont, cell: CGFloat) -> CTFont {
        CTFontCreateCopyWithAttributes(font, cell * 100 / (CTFontGetAscent(font) + CTFontGetDescent(font)), nil, nil)
    }

    /// These pictures begin with their top row.
    private static func image(_ files: GameFiles, _ name: String, _ palette: Palette) -> CGImage? {
        guard let picture = try? files.picture(name, palette: palette),
              let provider = CGDataProvider(data: Data(picture.pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: picture.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static let pages: [EscapePad.Page] = [.main, .abort, .leave(.mission), .playOptions, .graphics, .audio]
    var hasPictures: Bool { pictures.count == EscapePadPage.pages.count && cross != nil }

    /// Where the game's picture of 640 x 480 lies in a view of this size, and how much larger it is drawn.
    static func frame(in size: CGSize) -> (origin: CGPoint, scale: CGFloat) {
        let scale = min(size.width / EscapePadPage.size.width, size.height / EscapePadPage.size.height)
        return (CGPoint(x: (size.width - EscapePadPage.size.width * scale) / 2, y: (size.height - EscapePadPage.size.height * scale) / 2), scale)
    }

    /// A point of a view with its origin at the top left, on the pad.
    static func padPoint(_ point: CGPoint, in size: CGSize) -> (x: Int, y: Int) {
        let (origin, scale) = frame(in: size)
        let x = (point.x - origin.x) / scale - CGFloat(EscapePad.origin.x), y = (point.y - origin.y) / scale - CGFloat(EscapePad.origin.y)
        return (Int(x.rounded(.down)), Int(y.rounded(.down)))
    }

    /// - Parameter context: with the origin at the bottom left. Only the pad is drawn; the game shows around it.
    func draw(_ pad: EscapePad, in context: CGContext, size: CGSize) {
        context.saveGState()
        defer { context.restoreGState() }
        let (origin, scale) = EscapePadPage.frame(in: size)
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        // The pad's own picture: x to the right, y up, its bottom left corner at 0, 0.
        context.translateBy(x: CGFloat(EscapePad.origin.x), y: EscapePadPage.size.height - CGFloat(EscapePad.origin.y + EscapePad.height))
        let whole = CGRect(x: 0, y: 0, width: EscapePad.width, height: EscapePad.height)
        context.clip(to: whole)
        context.interpolationQuality = .none
        if let picture = pictures[pad.page.picture] { context.draw(picture, in: whole) } else {
            context.setFillColor(CGColor(gray: 0.8, alpha: 1))
            context.fill(whole)
        }
        context.textMatrix = .identity
        for (i, line) in pad.lines.enumerated() { draw(line, isSelected: i == pad.selected, in: context) }
    }

    /// A rectangle of the pad, measured from its top, for drawing.
    private static func rect(_ box: EscapePad.Box) -> CGRect {
        CGRect(x: box.left, y: EscapePad.height - box.bottom, width: box.right - box.left, height: box.bottom - box.top)
    }

    /// 0x496ab0.
    private func draw(_ line: EscapePad.Line, isSelected: Bool, in context: CGContext) {
        let (box, valueBox) = EscapePad.boxes(line.slot)
        let font = line.kind == .button ? printed : hand
        if isSelected {
            // Rectangle fills inside its pen, which is one pixel wide.
            let rect = EscapePadPage.rect(box)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(rect)
            context.setFillColor(EscapePadPage.box)
            context.fill(rect.insetBy(dx: 1, dy: 1))
        }
        var left = box.left + EscapePadPage.inset
        // The words follow the box of a switch: 13 for the x and 2 more (0x496b3c).
        if line.kind == .tick { left += 13 + 2 }
        if EscapePad.isCentred(line.slot) {
            left = box.left + (box.right - box.left - Int(width(line.text, font).rounded())) / 2
        }
        write(line.text, font: font, left: left, top: box.top + EscapePadPage.inset, right: box.right, in: context)
        if line.kind == .tick, line.value != 0, let cross {
            context.draw(cross, in: EscapePadPage.rect(EscapePad.Box(valueBox.left + 13 + 5, valueBox.top + 3, cross.width, cross.height)))
        }
        // As many as the value, from the left under the line (0x496d5b).
        if line.marks, let cross {
            for mark in 0..<line.value {
                let left = box.left + EscapePad.marksFrom.x + mark * EscapePad.markStep, top = box.top + EscapePad.marksFrom.y
                context.draw(cross, in: EscapePadPage.rect(EscapePad.Box(left, top, cross.width, cross.height)))
            }
        }
        // A value from the left of its rectangle; one too wide for it ends at its right edge instead (0x496dd3).
        if line.values.indices.contains(line.value), !valueBox.isEmpty {
            let text = line.values[line.value], wide = Int(width(text, font).rounded())
            let left = wide <= valueBox.right - valueBox.left ? valueBox.left : valueBox.right - wide
            write(text, font: font, left: left, top: valueBox.top, right: .max, in: context)
        }
    }

    private func attributed(_ text: String, _ font: CTFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .init(kCTForegroundColorAttributeName as String): EscapePadPage.ink])
    }

    private func width(_ text: String, _ font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(text, font)), nil, nil, nil))
    }

    /// TextOut from the top left corner of the words; what is wider than the line goes on below, word by word (0x4994b0).
    private func write(_ text: String, font: CTFont, left: Int, top: Int, right: Int, in context: CGContext) {
        var rows: [String] = []
        for word in text.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
            if let last = rows.last, CGFloat(left) + width(last + " " + word, font) <= CGFloat(right) {
                rows[rows.count - 1] = last + " " + word
            } else {
                rows.append(word)
            }
        }
        for (i, row) in rows.enumerated() where !row.isEmpty {
            let baseline = top + i * EscapePadPage.step + Int(CTFontGetAscent(font).rounded())
            context.textPosition = CGPoint(x: CGFloat(left), y: CGFloat(EscapePad.height - baseline))
            CTLineDraw(CTLineCreateWithAttributedString(attributed(row, font)), context)
        }
    }
}

/// Lies over the game while the Escape pad is open; it takes the mouse there. The keys come from the game's view.
@MainActor
final class EscapePadView: NSView {
    var page: EscapePadPage?
    private(set) var pad: EscapePad?
    /// What a line did, after the pad has changed.
    var answered: ((EscapePad.Outcome?) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }

    var isOpen: Bool { pad != nil }

    func open(_ pad: EscapePad) {
        self.pad = pad
        isHidden = false
        needsDisplay = true
    }

    func close() {
        pad = nil
        isHidden = true
    }

    /// The mouse is taken where the pad is shown, else it goes to the game.
    override func hitTest(_ point: NSPoint) -> NSView? { isOpen ? super.hitTest(point) : nil }

    private func padPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        let point = convert(event.locationInWindow, from: nil)
        return EscapePadPage.padPoint(CGPoint(x: point.x, y: bounds.height - point.y), in: bounds.size)
    }

    override func mouseDown(with event: NSEvent) {
        let (x, y) = padPoint(event)
        pad?.press(x: x, y: y)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let (x, y) = padPoint(event)
        act { $0.release(x: x, y: y) }
    }

    func key(_ key: EscapePad.Key) { act { $0.key(key) } }

    /// A click as a test run gives it: down and up at a point of the game's picture of 640 x 480.
    func click(x: Int, y: Int) {
        pad?.press(x: x - EscapePad.origin.x, y: y - EscapePad.origin.y)
        act { $0.release(x: x - EscapePad.origin.x, y: y - EscapePad.origin.y) }
    }

    private func act(_ change: (inout EscapePad) -> EscapePad.Outcome?) {
        guard var pad else { return }
        let outcome = change(&pad)
        self.pad = pad
        needsDisplay = true
        answered?(outcome)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pad, let context = NSGraphicsContext.current?.cgContext else { return }
        page?.draw(pad, in: context, size: bounds.size)
    }
}
