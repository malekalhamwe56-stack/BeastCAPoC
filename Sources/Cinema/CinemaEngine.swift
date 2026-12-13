import Metal

/// Picture controls for video played inside the app.
struct PictureSettings: Codable, Equatable {
    var smooth = true
    var sharpness: Float = 0.35
    var brightness: Float = 0
    var contrast: Float = 1
    var saturation: Float = 1
    var warmth: Float = 0
    var gamma: Float = 1
}

/// Must match `InterpUniforms` in CinemaShaders.metal (16 bytes).
private struct InterpUniforms {
    var lumaSize: SIMD2<Float>
    var t: Float
    var unused: Float = 0
}

/// Must match `PresentUniforms` in CinemaShaders.metal (32 bytes).
private struct PresentUniforms {
    var texel: SIMD2<Float>
    var sharpness: Float
    var brightness: Float
    var contrast: Float
    var saturation: Float
    var warmth: Float
    var gamma: Float
}

/// Source frames -> motion estimation -> in-between picture -> sharpen and colour.
/// Uses only Metal, so the same code runs in the app and in the Mac GPU test.
final class CinemaEngine {
    private let device: any MTLDevice
    private let copyState: any MTLRenderPipelineState
    private let lumaState: any MTLRenderPipelineState
    private let coarseState: any MTLRenderPipelineState
    private let fineState: any MTLRenderPipelineState
    private let propagateState: any MTLRenderPipelineState
    private let medianState: any MTLRenderPipelineState
    private let interpolateState: any MTLRenderPipelineState
    private let presentState: any MTLRenderPipelineState

    private var frames: [any MTLTexture] = []
    private var lumaBig: [any MTLTexture] = []
    private var lumaSmall: [any MTLTexture] = []
    private var vectors: [any MTLTexture] = []   // coarse, fine, propagated, smoothed
    private var mid: (any MTLTexture)?
    private var previous = 0
    private var current = 1
    private var spare = 2
    private var history = 0
    private var motionValid = false
    private var sourceWidth = 0
    private var sourceHeight = 0

    var hasFrame: Bool { history > 0 }

    init?(device: any MTLDevice, library: any MTLLibrary) {
        func state(_ name: String, _ format: MTLPixelFormat) -> (any MTLRenderPipelineState)? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "cinema_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: name)
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let copy = state("cinema_copy", .bgra8Unorm),
              let luma = state("cinema_luma", .r8Unorm),
              let coarse = state("cinema_coarse", .rgba8Unorm),
              let fine = state("cinema_fine", .rgba8Unorm),
              let propagate = state("cinema_propagate", .rgba8Unorm),
              let median = state("cinema_median", .rgba8Unorm),
              let interpolate = state("cinema_interpolate", .bgra8Unorm),
              let present = state("cinema_present", .bgra8Unorm)
        else { return nil }
        self.device = device
        copyState = copy
        lumaState = luma
        coarseState = coarse
        fineState = fine
        propagateState = propagate
        medianState = median
        interpolateState = interpolate
        presentState = present
    }

    func reset() {
        history = 0
        motionValid = false
    }

    /// Adds the next source frame. `source` holds gamma-encoded BGRA values.
    func ingest(_ source: any MTLTexture, rotation: Int32, smooth: Bool, into buffer: any MTLCommandBuffer) {
        let turned = rotation == 1 || rotation == 3
        guard allocate(width: turned ? source.height : source.width,
                       height: turned ? source.width : source.height) else { return }

        var turn = rotation
        run(copyState, into: frames[spare], textures: [source], buffer: buffer) {
            $0.setFragmentBytes(&turn, length: MemoryLayout<Int32>.stride, index: 0)
        }
        downsample(frames[spare], into: lumaBig[spare], buffer: buffer)
        downsample(lumaBig[spare], into: lumaSmall[spare], buffer: buffer)

        (previous, current, spare) = (current, spare, previous)
        history = min(2, history + 1)
        motionValid = false
        if smooth && history == 2 {
            estimateMotion(buffer: buffer)
            motionValid = true
        }
    }

    /// Draws the picture at time `t` between the last two frames, letterboxed, into a
    /// `.bgra8Unorm` target. Without motion data the newest frame is shown.
    func render(t: Float, settings: PictureSettings, into target: any MTLTexture,
                buffer: any MTLCommandBuffer) {
        guard history > 0, let smoothed = vectors.last else {
            clear(target, buffer: buffer)
            return
        }

        var width = target.width
        var height = Int((Double(width) * Double(sourceHeight) / Double(sourceWidth)).rounded())
        if height > target.height {
            height = target.height
            width = Int((Double(height) * Double(sourceWidth) / Double(sourceHeight)).rounded())
        }
        width = max(2, min(width, target.width))
        height = max(2, height)

        if mid?.width != width || mid?.height != height {
            mid = texture(width: width, height: height, format: .bgra8Unorm)
        }
        guard let mid else { return }

        var interp = InterpUniforms(
            lumaSize: SIMD2(Float(lumaBig[0].width), Float(lumaBig[0].height)),
            t: settings.smooth && motionValid ? min(max(t, 0), 1) : 1)
        run(interpolateState, into: mid,
            textures: [frames[history > 1 ? previous : current], frames[current], smoothed],
            buffer: buffer) {
            $0.setFragmentBytes(&interp, length: MemoryLayout<InterpUniforms>.stride, index: 0)
        }

        var present = PresentUniforms(
            texel: SIMD2(1 / Float(width), 1 / Float(height)),
            sharpness: settings.sharpness, brightness: settings.brightness,
            contrast: settings.contrast, saturation: settings.saturation,
            warmth: settings.warmth, gamma: settings.gamma)
        let viewport = MTLViewport(originX: Double((target.width - width) / 2),
                                   originY: Double((target.height - height) / 2),
                                   width: Double(width), height: Double(height), znear: 0, zfar: 1)
        run(presentState, into: target, textures: [mid], buffer: buffer, viewport: viewport) {
            $0.setFragmentBytes(&present, length: MemoryLayout<PresentUniforms>.stride, index: 0)
        }
    }

    private func estimateMotion(buffer: any MTLCommandBuffer) {
        run(coarseState, into: vectors[0], textures: [lumaSmall[previous], lumaSmall[current]], buffer: buffer)
        run(fineState, into: vectors[1],
            textures: [lumaBig[previous], lumaBig[current], vectors[0]], buffer: buffer)
        run(propagateState, into: vectors[2],
            textures: [lumaBig[previous], lumaBig[current], vectors[1]], buffer: buffer)
        run(medianState, into: vectors[3], textures: [vectors[2]], buffer: buffer)
    }

    private func downsample(_ from: any MTLTexture, into to: any MTLTexture, buffer: any MTLCommandBuffer) {
        var offset = SIMD2<Float>(0.25 / Float(to.width), 0.25 / Float(to.height))
        run(lumaState, into: to, textures: [from], buffer: buffer) {
            $0.setFragmentBytes(&offset, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        }
    }

    private func allocate(width: Int, height: Int) -> Bool {
        let scale = min(1, min(1920 / Double(width), 1200 / Double(height)))
        let w = max(2, Int((Double(width) * scale).rounded()))
        let h = max(2, Int((Double(height) * scale).rounded()))
        if w == sourceWidth && h == sourceHeight && !frames.isEmpty { return true }

        let bw = 320
        let bh = max(36, min(640, Int((320 * Double(h) / Double(w)).rounded())))
        let newFrames = (0..<3).compactMap { _ in texture(width: w, height: h, format: .bgra8Unorm) }
        let big = (0..<3).compactMap { _ in texture(width: bw, height: bh, format: .r8Unorm) }
        let small = (0..<3).compactMap { _ in texture(width: bw / 2, height: bh / 2, format: .r8Unorm) }
        let sizes = [(bw / 4, bh / 4), (bw / 2, bh / 2), (bw / 2, bh / 2), (bw / 2, bh / 2)]
        let motion = sizes.compactMap { texture(width: $0.0, height: $0.1, format: .rgba8Unorm) }
        guard newFrames.count == 3, big.count == 3, small.count == 3, motion.count == 4 else { return false }

        frames = newFrames
        lumaBig = big
        lumaSmall = small
        vectors = motion
        sourceWidth = w
        sourceHeight = h
        reset()
        return true
    }

    private func texture(width: Int, height: Int, format: MTLPixelFormat) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    private func clear(_ target: any MTLTexture, buffer: any MTLCommandBuffer) {
        buffer.makeRenderCommandEncoder(descriptor: pass(target, clear: true))?.endEncoding()
    }

    private func pass(_ target: any MTLTexture, clear: Bool) -> MTLRenderPassDescriptor {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = clear ? .clear : .dontCare
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        descriptor.colorAttachments[0].storeAction = .store
        return descriptor
    }

    private func run(_ state: any MTLRenderPipelineState, into target: any MTLTexture,
                     textures: [any MTLTexture], buffer: any MTLCommandBuffer,
                     viewport: MTLViewport? = nil,
                     configure: (any MTLRenderCommandEncoder) -> Void = { _ in }) {
        let descriptor = pass(target, clear: viewport != nil)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.setRenderPipelineState(state)
        if let viewport { encoder.setViewport(viewport) }
        for (index, texture) in textures.enumerated() {
            encoder.setFragmentTexture(texture, index: index)
        }
        configure(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
