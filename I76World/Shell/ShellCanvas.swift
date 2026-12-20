import I76Formats

/// The screen of the original's shell: 640 x 480 places in a palette of 256 colours, drawn into as `i76shell.dll`
/// draws into its own bitmap (0x10039390 lays a drawing, 0x100395b0 writes, 0x10038fd0 puts the screen's picture
/// back), then shown whole.
public struct ShellCanvas: Sendable {
    public static let width = 640
    public static let height = 480

    /// From the top row down.
    public private(set) var pixels: [UInt8]
    /// Red, green and blue of each place, 0 to 255.
    public private(set) var palette: [UInt8]
    private var picture: [UInt8]

    public init(_ picture: ShellPicture) {
        var pixels = [UInt8](repeating: 0, count: ShellCanvas.width * ShellCanvas.height)
        for y in 0..<min(picture.height, ShellCanvas.height) {
            for x in 0..<min(picture.width, ShellCanvas.width) { pixels[y * ShellCanvas.width + x] = picture.pixels[y * picture.width + x] }
        }
        self.pixels = pixels
        self.picture = pixels
        palette = picture.palette
    }

    /// Puts the screen's own picture back in a rectangle.
    public mutating func restore(x: Int, y: Int, width: Int, height: Int) {
        for row in max(y, 0)..<min(y + height, ShellCanvas.height) {
            let from = row * ShellCanvas.width + max(x, 0), to = row * ShellCanvas.width + min(x + width, ShellCanvas.width)
            if from < to { pixels[from..<to] = picture[from..<to] }
        }
    }

    /// The shadow the shell lays under a list or a message (0x1000b2e0, 0x1000b550): six places of colour 15 under the
    /// box and right of it, moved six in.
    public mutating func shade(x: Int, y: Int, width: Int, height: Int) {
        fill(x: x + 6, y: y + height, width: width, height: 6, with: 15)
        fill(x: x + width, y: y + 6, width: 6, height: height, with: 15)
    }

    public mutating func fill(x: Int, y: Int, width: Int, height: Int, with value: UInt8) {
        for row in max(y, 0)..<max(min(y + height, ShellCanvas.height), max(y, 0)) {
            let from = row * ShellCanvas.width + max(x, 0), to = row * ShellCanvas.width + min(x + width, ShellCanvas.width)
            if from < to { pixels.replaceSubrange(from..<to, with: repeatElement(value, count: to - from)) }
        }
    }

    /// Lays a drawing with its top left corner at x, y. Turned, it is drawn upside down and back to front, as the shell
    /// draws the weapons at the back of the car.
    public mutating func draw(_ drawing: ShellDrawing, x: Int, y: Int, turned: Bool = false) {
        for row in 0..<drawing.height {
            let y = y + row
            guard y >= 0, y < ShellCanvas.height else { continue }
            for column in 0..<drawing.width {
                let x = x + column
                guard x >= 0, x < ShellCanvas.width else { continue }
                let source = turned ? (drawing.height - 1 - row) * drawing.width + drawing.width - 1 - column : row * drawing.width + column
                if let value = drawing.pixels[source] { pixels[y * ShellCanvas.width + x] = value }
            }
        }
    }

    /// Writes from x, y (the top of the letters); nothing is drawn past the end of the screen. With a pen, the letters'
    /// value 1 is laid in its colour, as the Options pad and its pages lay them through a table that turns 1 into 200,
    /// a ballpoint blue (0x1000e616).
    public mutating func write(_ text: String, font: ShellFont, x: Int, y: Int, pen: UInt8? = nil) {
        var x = x
        for code in ShellFont.codes(text) {
            guard let glyph = font.glyph(code) else { continue }
            for row in 0..<font.height {
                let y = y + row
                guard y >= 0, y < ShellCanvas.height else { continue }
                for column in 0..<glyph.width {
                    let x = x + column
                    guard x >= 0, x < ShellCanvas.width else { continue }
                    if let value = glyph.pixels[row * glyph.width + column] { pixels[y * ShellCanvas.width + x] = value == 1 ? pen ?? 1 : value }
                }
            }
            x += glyph.width
        }
    }

    /// Writes words in lines no wider than `width`, each `step` below the last (0x1001b0e0): a line takes as many words as
    /// fit, a longer word stands alone.
    public mutating func write(_ text: String, font: ShellFont, x: Int, y: Int, width: Int, step: Int, pen: UInt8? = nil) {
        var y = y, line = ""
        for word in text.split(whereSeparator: \.isWhitespace) {
            let longer = line.isEmpty ? String(word) : line + " " + word
            if line.isEmpty || font.width(longer) <= width {
                line = longer
            } else {
                write(line, font: font, x: x, y: y, pen: pen)
                y += step
                line = String(word)
            }
        }
        if !line.isEmpty { write(line, font: font, x: x, y: y, pen: pen) }
    }

    /// Red, green, blue and alpha, four bytes to a pixel, from the top row down.
    public var colours: [UInt8] {
        var out = [UInt8](repeating: 255, count: pixels.count * 4)
        for (i, place) in pixels.enumerated() {
            let p = Int(place) * 3
            out[i * 4] = palette[p]
            out[i * 4 + 1] = palette[p + 1]
            out[i * 4 + 2] = palette[p + 2]
        }
        return out
    }
}

/// What the shell's screens are drawn from, read from DATABASE.MW2 once. The numbers are the file's, from 0.
public struct ShellArt: Sendable {
    public let buildForm: ShellPicture
    public let inventory: ShellPicture
    public let noSalvage: ShellPicture
    /// The Build and Repair Form with "Salvage and repair is not available with the salvage management option off" (28).
    public let unmanaged: ShellPicture
    /// The lettering of the lists.
    public let hand: ShellFont
    /// The small lettering of the names of places on the car.
    public let small: ShellFont
    /// Red, yellow and green strokes under damaged parts.
    public let marks: [[ShellDrawing]]
    /// The lists that open, the questions and the messages.
    public let dialogs: [ShellDrawing]
    public let engines: [[ShellDrawing]]
    public let suspensions: [[ShellDrawing]]
    public let brakes: [[ShellDrawing]]
    public let wheels: [[ShellDrawing]]
    /// Machine guns and cannons, rockets, flame throwers, mortars, droppers: by the first letters of their drawing.
    public let weapons: [String: [ShellDrawing]]
    public let specials: [ShellDrawing]
    public let repairTime: [ShellDrawing]

    public init(_ database: ShellDatabase) throws(FormatError) {
        func sets(_ range: ClosedRange<Int>) throws(FormatError) -> [[ShellDrawing]] {
            var sets: [[ShellDrawing]] = []
            for i in range { sets.append(try database.drawings(i)) }
            return sets
        }
        buildForm = try database.picture(0)
        inventory = try database.picture(2)
        noSalvage = try database.picture(29)
        unmanaged = try database.picture(28)
        hand = try database.font(68)
        small = try database.font(70)
        marks = try sets(32...34)
        dialogs = try database.drawings(35)
        engines = try sets(36...39)
        suspensions = try sets(40...43)
        brakes = try sets(44...47)
        wheels = try sets(48...51)
        let weapons = try sets(52...56)
        self.weapons = ["slg": weapons[0], "spp": weapons[1], "flm": weapons[2], "mor": weapons[3], "drp": weapons[4]]
        specials = try database.drawings(58)
        repairTime = try database.drawings(62)
    }
}
