/// Graphic Detail and Audio Control of the Escape pad and of the shell's Options pad: the bytes 0x40 to 0x55 of the original's player file I76PLYR.DEF,
/// which `i76.exe` holds at 0x654b80 to 0x654b95. What each does, and what this version makes of it, is in
/// Claude/Docs/ESCAPE.md.
public struct Settings: Codable, Equatable, Sendable {
    /// A byte's place, counted from 0x40 of the file.
    public enum Item: Int, CaseIterable, Sendable {
        /// 1 to 7 in `resolutions` (0x5a60c0).
        case resolution = 0
        /// Off and On.
        case clouds = 1
        /// Low and High.
        case terrainDetail = 2
        /// Off, Low and High.
        case shadows = 6
        /// Low, Med. and High.
        case terrainResolution = 7
        /// Low and High.
        case objectDetail = 9
        /// Near, Med. and Far.
        case visibility = 0x0a
        /// Off and On.
        case terrainTextures = 0x0b
        /// 1 to 10.
        case brightness = 0x0c
        /// Off, Low and High; the mirror key goes round the same byte (0x445656).
        case mirror = 0x0d
        /// Off and On: the instruments over the picture in outside views (0x401ee2); a key turns it round (0x44e0f4).
        case outsideInstruments = 0x0e
        /// Off and On.
        case horizon = 0x0f
        /// 1 to 10, 1 is off; the same for the next two.
        case music = 0x10
        case effects = 0x11
        case voices = 0x12
        /// 1 to 8, 1 is off.
        case channels = 0x13
    }

    /// The bytes 0x40 to 0x4f. Three between terrain detail and shadows, and the one after terrain resolution, are not on
    /// the pad.
    public private(set) var graphics: [UInt8]
    /// The bytes 0x50 to 0x55: music, effects, voices, channels and two that are not on the pad.
    public private(set) var audio: [UInt8]

    /// What 0x499ba0 picks for a computer of 166 MHz and up (the fourth set at 0x4fe200), and the levels of the installed
    /// I76PLYR.DEF, for when there is no player file.
    public static let graphicsDefaults: [UInt8] = [5, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1, 1, 3, 1, 0, 1]
    public static let audioDefaults: [UInt8] = [3, 4, 10, 8, 1, 0]

    /// The names of the Screen Resolution line (0x4fc790); 0 has none. 1600 x 1268 is the game's spelling.
    public static let resolutions: [(name: String, width: Int, height: Int)] = [
        ("", 0, 0), ("1600x1268", 1600, 1268), ("1280x1024", 1280, 1024), ("1024x768", 1024, 768), ("800x600", 800, 600),
        ("640x480", 640, 480), ("480x360", 480, 360), ("320x200", 320, 200),
    ]
    /// All seven.
    public static let offered = Set(1..<resolutions.count)

    public init() {
        graphics = Settings.graphicsDefaults
        audio = Settings.audioDefaults
    }

    /// From I76PLYR.DEF. Nil if the file is too short.
    public init?(playerFile bytes: [UInt8]) {
        guard bytes.count >= 0x56 else { return nil }
        graphics = Array(bytes[0x40..<0x50])
        audio = Array(bytes[0x50..<0x56])
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        graphics = try values.decode([UInt8].self, forKey: .graphics)
        audio = try values.decode([UInt8].self, forKey: .audio)
        guard graphics.count == 16, audio.count == 6 else {
            throw DecodingError.dataCorruptedError(forKey: .graphics, in: values, debugDescription: "16 and 6 bytes")
        }
    }

    public subscript(_ item: Item) -> Int {
        get { Int(self[byte: item.rawValue]) }
        set { self[byte: item.rawValue] = UInt8(clamping: newValue) }
    }

    /// Any byte from 0x40, also those that are not on the pad.
    subscript(byte i: Int) -> UInt8 {
        get { i < 16 ? graphics[i] : audio[i - 16] }
        set { if i < 16 { graphics[i] = newValue } else { audio[i - 16] = newValue } }
    }

    // MARK: What the settings do

    /// How far the camera sees: 150 m when Near, else the mission's own distance (0x4059d5, WRLD +0x137), 600 m in every
    /// mission. This version applies only Near; Med. and Far see everything, as before.
    public var farDistance: Float? { self[.visibility] == 0 ? 150 : nil }

    /// Each colour c of 0 to 1 becomes c to this power (0x479860: the tables for 1 to 10 use 0.8, 0.9, 1, 1.2, 1.4, 1.6,
    /// 1.8, 2, 2.2 and 2.5 as 1 / power). Outside 1 to 10 the game takes 3 (0x47980e).
    public var brightnessPower: Float {
        let gamma: [Float] = [0.8, 0.9, 1, 1.2, 1.4, 1.6, 1.8, 2, 2.2, 2.5]
        let b = self[.brightness]
        return 1 / gamma[(1...10).contains(b) ? b - 1 : 2]
    }

    /// A share of full loudness. The music is the CD's: 3276 x level of 65535 (0x424b60), half at the highest.
    public var musicVolume: Float { Float(min(level(.music) * 3276, 65535)) / 65535 }
    /// Effects and voices: the sound's own volume times level / 10 goes through the volume table (0x421816), so
    /// level 10 is the sound as it is.
    public var effectsVolume: Float { level(.effects) == 0 ? 0 : loudness(ofVolume: Float(level(.effects) * 10)) }
    public var voiceVolume: Float { level(.voices) == 0 ? 0 : loudness(ofVolume: Float(level(.voices) * 10)) }
    /// How many sounds play at once; 0 when Off (0x421a60).
    public var channels: Int { level(.channels) }

    /// 1 counts as 0, off (0x421afa).
    private func level(_ item: Item) -> Int { self[item] == 1 ? 0 : self[item] }
}
