/// Unpacks the LZO1X and LZO1Y streams of I76.ZFS. Written from the documented stream format.
enum LZO {
    enum Variant { case x, y }

    static func unpack(_ source: ArraySlice<UInt8>, size: Int, variant: Variant) throws(FormatError) -> [UInt8] {
        var failure: FormatError?
        let result = [UInt8](unsafeUninitializedCapacity: size) { output, written in
            do throws(FormatError) {
                try source.withUnsafeBufferPointerTyped { input throws(FormatError) in
                    var run = Run(input: input, output: output, size: size)
                    try run.unpack(variant)
                }
                written = size
            } catch {
                failure = error
                written = 0
            }
        }
        if let failure { throw failure }
        return result
    }

    private struct Run {
        let input: UnsafeBufferPointer<UInt8>
        let output: UnsafeMutableBufferPointer<UInt8>
        let size: Int
        var ip = 0
        var op = 0

        private mutating func next() throws(FormatError) -> Int {
            guard ip < input.count else { throw .corrupt("LZO stream ends early") }
            defer { ip += 1 }
            return Int(input[ip])
        }

        private mutating func word() throws(FormatError) -> Int {
            let low = try next()
            return try next() << 8 + low
        }

        /// A length that did not fit its instruction: zero bytes count 255 each, the next byte ends it.
        private mutating func longLength(_ base: Int) throws(FormatError) -> Int {
            var length = base
            while true {
                let byte = try next()
                if byte != 0 { return length + byte }
                length += 255
            }
        }

        private mutating func literals(_ count: Int) throws(FormatError) {
            guard count <= input.count - ip, count <= size - op else { throw .corrupt("LZO literal run is too long") }
            for i in 0..<count { output[op + i] = input[ip + i] }
            ip += count
            op += count
        }

        private mutating func match(distance: Int, length: Int) throws(FormatError) {
            guard distance <= op, length <= size - op else { throw .corrupt("LZO match is out of range") }
            for i in 0..<length { output[op + i] = output[op + i - distance] }  // may overlap itself on purpose
            op += length
        }

        mutating func unpack(_ variant: Variant) throws(FormatError) {
            let farLiteralMatch = variant == .y ? 0x400 : 0x800
            var state = 0  // literals copied by the previous instruction; 4 means a long run
            guard let first = input.first else { throw .corrupt("empty LZO stream") }
            if first > 17 {
                ip = 1
                let count = Int(first) - 17
                try literals(count)
                state = min(count, 4)
            }
            while true {
                let code = try next()
                let distance: Int, length: Int, trailing: Int
                switch code {
                case 0..<16 where state == 0:
                    try literals(3 + (code == 0 ? longLength(15) : code))
                    state = 4
                    continue
                case 0..<16:
                    let high = try next()
                    distance = high << 2 + code >> 2 + 1 + (state == 4 ? farLiteralMatch : 0)
                    length = state == 4 ? 3 : 2
                    trailing = code & 3
                case 16..<32:
                    length = try 2 + (code & 7 == 0 ? longLength(7) : code & 7)
                    let word = try word()
                    distance = 16384 + (code & 8) << 11 + word >> 2
                    trailing = word & 3
                    if distance == 16384 {
                        guard op == size else { throw .corrupt("LZO stream gave \(op) of \(size) bytes") }
                        return
                    }
                case 32..<64:
                    length = try 2 + (code & 31 == 0 ? longLength(31) : code & 31)
                    let word = try word()
                    distance = word >> 2 + 1
                    trailing = word & 3
                default:
                    let high = try next()
                    if variant == .y {
                        distance = high << 2 + (code >> 2) & 3 + 1
                        length = code >> 4 - 1
                    } else {
                        distance = high << 3 + (code >> 2) & 7 + 1
                        length = code >> 5 + 1
                    }
                    trailing = code & 3
                }
                try match(distance: distance, length: length)
                try literals(trailing)
                state = trailing
            }
        }
    }
}

extension ArraySlice<UInt8> {
    fileprivate func withUnsafeBufferPointerTyped(_ body: (UnsafeBufferPointer<UInt8>) throws(FormatError) -> Void) throws(FormatError) {
        var failure: FormatError?
        withUnsafeBufferPointer { buffer in
            do throws(FormatError) { try body(buffer) } catch { failure = error }
        }
        if let failure { throw failure }
    }
}
