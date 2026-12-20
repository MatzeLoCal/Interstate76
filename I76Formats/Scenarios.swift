import Foundation

/// The Nitro Pack's campaign, `addon\scenario.dat`, as `nitshell.dll` reads it (0x1001c3b0): a block per driver, each
/// with its missions in the order they are played and the cars recommended for each. The titles stay in the file; this
/// version shows the file's own words.
///
///     CHARACTER      <name>
///     MISSION_COUNT  <n>
///     <title>, <file>.msn, <won>, <number of cars>, <car>-<variant>, ...
///
/// A line starting with "#" is passed over. `won` is 0 or 1: the game writes 1 into the file when the mission is won
/// (0x1001c7e0, called from 0x10001a2b after a won scenario mission). This version keeps that in its own folder instead,
/// so the game folder is never written to (`TripStore`).
public struct Scenarios: Sendable, Equatable {
    public struct Mission: Sendable, Equatable {
        public let title: String
        /// The mission's name without ".msn", in capitals, such as "P01".
        public let mission: String
        /// The "won" column of the file.
        public let won: Bool
        /// The recommended cars, as numbers of `NitroCars` and their variants. At most five (0x10134758, 0x1013476c).
        public let cars: [(number: Int, variant: Int)]

        public static func == (a: Mission, b: Mission) -> Bool {
            a.title == b.title && a.mission == b.mission && a.won == b.won && a.cars.elementsEqual(b.cars) { $0 == $1 }
        }
    }

    public struct Driver: Sendable, Equatable {
        public let name: String
        public let missions: [Mission]
    }

    public let drivers: [Driver]

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let text = String(decoding: bytes, as: UTF8.self)
        var drivers: [Driver] = [], name: String?, missions: [Mission] = [], count = 0
        func close() {
            if let name { drivers.append(Driver(name: name, missions: missions)) }
            missions = []
        }
        // Swift reads CR LF as one character, so lines are split at any newline.
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            switch words.first {
            case "CHARACTER":
                close()
                // The shell copies the name and turns "_" into spaces (0x1001c553).
                name = words.dropFirst().joined(separator: " ").replacingOccurrences(of: "_", with: " ")
                count = 0
            case "MISSION_COUNT":
                count = words.count > 1 ? Int(words[1]) ?? 0 : 0
            default:
                guard name != nil, missions.count < count else { continue }
                let fields = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                guard fields.count >= 4, let won = Int(fields[2]), let carCount = Int(fields[3]) else {
                    throw .corrupt("scenario.dat: \(line)")
                }
                let file = fields[1].lowercased()
                guard file.hasSuffix(".msn") else { throw .corrupt("scenario.dat: \(line)") }
                var cars: [(number: Int, variant: Int)] = []
                for field in fields.dropFirst(4).prefix(min(carCount, 5)) {
                    let parts = field.split(separator: "-").compactMap { Int($0) }
                    if parts.count == 2 { cars.append((parts[0], parts[1])) }
                }
                missions.append(Mission(title: fields[0], mission: String(file.dropLast(4)).uppercased(), won: won != 0, cars: cars))
            }
        }
        close()
        guard !drivers.isEmpty else { throw .corrupt("scenario.dat has no CHARACTER") }
        self.drivers = drivers
    }

    /// True when every mission of every driver but the last is won: then the last driver can be chosen, in place of
    /// the "?" of the main menu. The shell counts the drivers it read less one (0x1001c79c).
    public func lastIsOpen(won: Set<String>) -> Bool {
        drivers.dropLast().allSatisfy { $0.missions.allSatisfy { $0.won || won.contains($0.mission) } }
    }
}

/// The cars of the Nitro Pack by the numbers `scenario.dat` gives them: the table of `nitshell.dll` at 0x10043f30, 28
/// bytes a car (a name of 12 bytes, then 0, the number and the count of variants twice). Car 20 variant 1 is the file
/// `vgoon1.vcf` ("%s%d.vcf", 0x10043550).
public enum NitroCars {
    static let names: [Int: String] = [
        0: "vxhears", 1: "vagrapl", 2: "valepre", 3: "vastryd", 4: "vazamz", 5: "vccameo", 6: "vchacnd", 7: "vcgcour",
        8: "vcmanta", 9: "vcroyal", 10: "vcpolic", 11: "vcvan", 12: "vdlight", 13: "vdrampg", 14: "vdstag", 15: "vfcoupe",
        16: "vfdclyd", 17: "vfpalmn", 18: "vfratlr", 19: "vfypony", 20: "vgoon", 21: "vjdread", 22: "vjsovrn", 23: "vleoprd",
        24: "vmcargo", 25: "vmload", 26: "vxmilk", 27: "vmxmarx", 28: "vpjrabt", 29: "vppirna", 30: "vsvan", 31: "vavikea",
        32: "vwclown", 33: "vwfwolf", 34: "vxamblc", 35: "vxbus",
    ]

    /// The numbers the table has, in order.
    public static var numbers: [Int] { names.keys.sorted() }

    /// The file of a car, such as "vgoon1.vcf"; nil for a number the table does not have. The table gives number 10
    /// twice, to vcpolic and later to vrmarsh; the shell's search finds vcpolic first.
    public static func file(_ number: Int, variant: Int) -> String? { names[number].map { "\($0)\(variant).vcf" } }
}
