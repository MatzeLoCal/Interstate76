import I76Formats
import I76World
import ImageIO
import Metal
import UniformTypeIdentifiers

/// Renders a single picture without a window.
@MainActor
enum Snapshot {
    static func write(_ renderer: SceneRenderer, camera: Camera, drive: Drive?, seat: DriversSeat?, page: (NotepadPage, NotepadPage.Content)? = nil, pad: (EscapePadPage, EscapePad)? = nil, size: SIMD2<Int>, device: MTLDevice, to url: URL) throws {
        let result = try SceneRenderer.target(device, SceneRenderer.colorFormat, size, storage: .shared)
        let pass = MTLRenderPassDescriptor()
        try pass.draw(into: result, device: device)
        guard let commands = renderer.makeCommandBuffer() else { throw SceneRenderer.Failure.noMetal }
        renderer.draw(camera: camera, drive: drive, seat: seat, size: size, pass: pass, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }

        var pixels = [UInt8](repeating: 0, count: size.x * size.y * 4)
        result.getBytes(&pixels, bytesPerRow: size.x * 4, from: MTLRegionMake2D(0, 0, size.x, size.y), mipmapLevel: 0)
        let layout = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let image: CGImage? = pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: size.x, height: size.y, bitsPerComponent: 8, bytesPerRow: size.x * 4, space: space, bitmapInfo: layout) else { return nil }
            if let (notepad, content) = page { notepad.draw(content, in: context, size: CGSize(width: size.x, height: size.y)) }
            if let (drawing, pad) = pad { drawing.draw(pad, in: context, size: CGSize(width: size.x, height: size.y)) }
            return context.makeImage()
        }
        guard let image, let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw FormatError.corrupt("cannot write \(url.path)")
        }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw FormatError.corrupt("cannot write \(url.path)") }
    }
}
