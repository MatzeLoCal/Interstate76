/// An .XDF file: an explosion or a cloud. It is a picture that stands upright, always faces the viewer and changes ten
/// times per second.
public struct EffectDefinition: Sendable {
    /// Number of pictures.
    public let frames: Int
    /// Seconds.
    public let duration: Float
    /// What everything within `radius` metres takes, at any distance.
    public let damage: Int
    public let radius: Float
    /// Kinds of damage. Without any the effect is harmless.
    public let kinds: UInt32
    public let parts: PartSets

    public init(_ bytes: [UInt8]) throws(FormatError) {
        let chunks = try Chunk.file(bytes)
        guard var head = chunks.first("XDFC"), let geometry = chunks.first("XGEO") else { throw .corrupt("XDF without XDFC or XGEO") }
        frames = Int(try head.u32())
        try head.skip(20)  // distances for simpler versions, which no file has
        duration = try head.f32()
        let damage = try head.f32()
        radius = try head.f32()
        kinds = try head.u32()
        guard (1...256).contains(frames), duration > 0, duration < 60, (0...100_000).contains(damage), radius >= 0 else { throw .corrupt("XDF with odd values") }
        self.damage = Int(damage)
        parts = try PartSets(geometry, recordSize: 100)
    }
}
