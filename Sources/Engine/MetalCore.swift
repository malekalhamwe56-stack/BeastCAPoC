import Metal

/// Device, queue and pipeline shared by the glasses output, the loupe and the self-test.
@MainActor
final class MetalCore {
    static let shared: MetalCore? = MetalCore()

    /// sRGB formats make the GPU filter in linear light and re-encode on output.
    static let pixelFormat: MTLPixelFormat = .bgra8Unorm_srgb

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState

    private init?() {
        precondition(MemoryLayout<ChromaUniforms>.stride == 32, "Uniform layout differs from the shader")

        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "chroma_vertex"),
              let fragment = library.makeFunction(name: "chroma_fragment")
        else { return nil }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat

        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }

        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    /// Creates a source texture from BGRA bytes.
    func makeTexture(width: Int, height: Int, bytes: UnsafeRawPointer, bytesPerRow: Int) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height),
                        mipmapLevel: 0, withBytes: bytes, bytesPerRow: bytesPerRow)
        return texture
    }

    func encode(source: any MTLTexture,
                uniforms: ChromaUniforms,
                pass: MTLRenderPassDescriptor,
                into buffer: any MTLCommandBuffer) {
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ChromaUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
