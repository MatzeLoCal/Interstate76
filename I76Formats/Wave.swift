/// A .WAV file of plain samples, as the game's sounds are: 8 or 16 bits, one or two channels.
public struct Wave: Sendable {
    /// Samples per second.
    public let rate: Double
    /// -1 to 1, both channels mixed into one.
    public let samples: [Float]

    public var seconds: Double { Double(samples.count) / rate }

    public init(_ bytes: [UInt8]) throws(FormatError) {
        func u32(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << ($1 * 8) } }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        guard bytes.count >= 12, bytes.starts(with: Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WAVE".utf8) else { throw .corrupt("not a WAV file") }
        var at = 12, format: (channels: Int, rate: Int, bits: Int)?, data: Range<Int>?
        while at + 8 <= bytes.count {
            let tag = String(decoding: bytes[at..<at + 4], as: UTF8.self), size = u32(at + 4), body = at + 8
            switch tag {
            case "fmt " where size >= 16 && body + 16 <= bytes.count:
                guard u16(body) == 1 else { throw .corrupt("a WAV file that is not plain samples") }
                format = (u16(body + 2), u32(body + 4), u16(body + 14))
            case "data": data = body..<min(body + size, bytes.count)
            default: break
            }
            at = body + size + size % 2
        }
        guard let format, let data, format.channels > 0, format.rate > 0, format.bits == 8 || format.bits == 16 else { throw .corrupt("a WAV file without samples") }
        let width = format.bits / 8 * format.channels, count = data.count / width
        var samples = [Float](repeating: 0, count: count)
        for i in 0..<count {
            var sum: Float = 0
            for channel in 0..<format.channels {
                let at = data.lowerBound + i * width + channel * format.bits / 8
                sum += format.bits == 8 ? (Float(bytes[at]) - 128) / 128 : Float(Int16(bitPattern: UInt16(u16(at)))) / 32768
            }
            samples[i] = sum / Float(format.channels)
        }
        rate = Double(format.rate)
        self.samples = samples
    }
}
