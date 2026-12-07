import Metal

/// Runs the real shader on the iPhone GPU into an offscreen texture and reads pixels back.
/// This checks the engine only. It says nothing about the glasses.
@MainActor
enum GPUSelfTest {
    private static let width = 32
    private static let height = 16

    private enum Channel: Int {
        case blue = 0
        case green = 1
        case red = 2
    }

    static func run() -> [String] {
        guard let core = MetalCore.shared else { return ["FAIL: Metal pipeline could not be created"] }

        // Vertical white line at x = 10, mid-grey block from x = 20.
        let vertical = image { x, _ in x == 10 ? 255 : (x >= 20 ? 128 : 0) }
        // Horizontal white line at y = 6.
        let horizontal = image { _, y in y == 6 ? 255 : 0 }

        var results: [String] = []
        func check(_ name: String, _ passed: Bool) {
            results.append("\(passed ? "PASS" : "FAIL"): \(name)")
        }

        if let out = render(vertical, uniforms(red: [2, 0], blue: [-3, 0]), core) {
            check("red moves 2 px right", value(out, 12, 8, .red) == 255 && value(out, 10, 8, .red) == 0)
            check("blue moves 3 px left", value(out, 7, 8, .blue) == 255 && value(out, 10, 8, .blue) == 0)
            check("green is untouched", value(out, 10, 8, .green) == 255 && value(out, 12, 8, .green) == 0)
            let grey = [Channel.red, .green, .blue].map { value(out, 26, 8, $0) }
            check("mid-grey level survives", grey.allSatisfy { abs($0 - 128) <= 1 })
        } else {
            check("horizontal render", false)
        }

        if let out = render(horizontal, uniforms(red: [0, 2], blue: [0, -3]), core) {
            check("red moves 2 px down", value(out, 16, 8, .red) == 255)
            check("blue moves 3 px up", value(out, 16, 3, .blue) == 255)
        } else {
            check("vertical render", false)
        }

        if let out = render(vertical, uniforms(red: [0.5, 0], blue: [0, 0]), core) {
            let left = value(out, 10, 8, .red)
            let right = value(out, 11, 8, .red)
            check("half-pixel shift splits evenly (\(left), \(right))", left > 100 && abs(left - right) <= 1)
        } else {
            check("subpixel render", false)
        }

        var original = uniforms(red: [2, 0], blue: [-3, 0])
        original.compareMode = CompareMode.original.rawValue
        if let out = render(vertical, original, core) {
            check("'Original' bypasses correction",
                  value(out, 10, 8, .red) == 255 && value(out, 10, 8, .blue) == 255)
        } else {
            check("bypass render", false)
        }

        return results
    }

    private static func uniforms(red: SIMD2<Float>, blue: SIMD2<Float>) -> ChromaUniforms {
        ChromaUniforms(redOffset: red, blueOffset: blue, redRadial: 0, blueRadial: 0,
                       filterMode: ResampleFilter.catmullRom.rawValue,
                       compareMode: CompareMode.corrected.rawValue)
    }

    private static func image(_ level: (Int, Int) -> UInt8) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                let v = level(x, y)
                bytes[index] = v
                bytes[index + 1] = v
                bytes[index + 2] = v
            }
        }
        return bytes
    }

    private static func value(_ bytes: [UInt8], _ x: Int, _ y: Int, _ channel: Channel) -> Int {
        Int(bytes[(y * width + x) * 4 + channel.rawValue])
    }

    private static func render(_ bytes: [UInt8], _ uniforms: ChromaUniforms, _ core: MetalCore) -> [UInt8]? {
        let source = bytes.withUnsafeBytes { raw -> (any MTLTexture)? in
            guard let base = raw.baseAddress else { return nil }
            return core.makeTexture(width: width, height: height, bytes: base, bytesPerRow: width * 4)
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: MetalCore.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared

        guard let source,
              let target = core.device.makeTexture(descriptor: descriptor),
              let buffer = core.queue.makeCommandBuffer()
        else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        core.encode(source: source, uniforms: uniforms, pass: pass, into: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }

        var output = [UInt8](repeating: 0, count: bytes.count)
        output.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                target.getBytes(base, bytesPerRow: width * 4,
                                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        return output
    }
}
