import AVFoundation
import CoreVideo
import MetalKit
import UIKit

/// Draws the playing video into an MTKView: interpolation, colour, then the
/// chromatic-aberration shader with the values from the calibration tab.
@MainActor
final class CinemaRenderer: NSObject, MTKViewDelegate {
    private let core: MetalCore
    private let model: AppModel
    private let engine: CinemaEngine
    private var cache: CVMetalTextureCache?
    private var held: [CVMetalTexture] = []          // keeps pixel buffers alive while the GPU reads
    private var stage: (any MTLTexture)?             // sRGB, read by the chroma shader
    private var stageRaw: (any MTLTexture)?          // same memory, written as plain values
    private var generation = -1
    private var previousTime: Double?
    private var nextTime: Double?
    private var drawn = 0
    private var received = 0
    private var statsStart = 0.0

    init?(core: MetalCore, model: AppModel) {
        guard let library = core.device.makeDefaultLibrary(),
              let engine = CinemaEngine(device: core.device, library: library)
        else { return nil }
        self.core = core
        self.model = model
        self.engine = engine
        super.init()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, core.device, nil, &cache)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard UIApplication.shared.applicationState != .background else { return }
        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        guard width > 0, height > 0,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = core.queue.makeCommandBuffer(),
              prepareStage(width: width, height: height),
              let stage, let stageRaw
        else { return }

        let cinema = model.cinema
        let settings = model.picture
        if cinema.generation != generation {
            generation = cinema.generation
            engine.reset()
            previousTime = nil
            nextTime = nil
        }

        var t: Float = 1
        if let output = cinema.output {
            let refresh = Double(max(view.preferredFramesPerSecond, 30))
            let now = output.itemTime(forHostTime: CACurrentMediaTime() + 1 / refresh).seconds
            // With smoothing, fetch one frame ahead and blend towards it, so sound stays in sync.
            let wanted = CMTime(seconds: now + (settings.smooth ? cinema.frameDuration : 0),
                                preferredTimescale: 90_000)
            if now.isFinite, output.hasNewPixelBuffer(forItemTime: wanted) {
                var shown = CMTime.invalid
                if let pixels = output.copyPixelBuffer(forItemTime: wanted, itemTimeForDisplay: &shown) {
                    take(pixels, time: shown.seconds, settings: settings, buffer: buffer)
                }
            }
            if let from = previousTime, let to = nextTime, to > from, now.isFinite {
                t = Float((now - from) / (to - from))
            }
        }

        engine.render(t: t, settings: settings, into: stageRaw, buffer: buffer)

        var uniforms = model.uniforms()
        uniforms.compareMode = CompareMode.corrected.rawValue
        if !model.correctVideoFringes {
            uniforms.compareMode = CompareMode.original.rawValue
        }
        core.encode(source: stage, uniforms: uniforms, pass: pass, into: buffer)
        buffer.present(drawable)
        buffer.commit()
        report()
    }

    private func take(_ pixels: CVPixelBuffer, time: Double, settings: PictureSettings,
                      buffer: any MTLCommandBuffer) {
        guard let cache else { return }
        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, pixels, nil, .bgra8Unorm,
            CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), 0, &wrapped)
        guard let wrapped, let texture = CVMetalTextureGetTexture(wrapped) else { return }
        held.append(wrapped)
        if held.count > 4 { held.removeFirst() }

        // A seek or a long gap: there is nothing sensible to interpolate from.
        if let last = nextTime, time <= last || time - last > 0.25 {
            engine.reset()
            nextTime = nil
        }
        previousTime = nextTime
        nextTime = time
        engine.ingest(texture, rotation: model.cinema.rotation, smooth: settings.smooth, into: buffer)
        received += 1
    }

    private func prepareStage(width: Int, height: Int) -> Bool {
        if stage?.width == width && stage?.height == height { return true }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: MetalCore.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .pixelFormatView]
        descriptor.storageMode = .private
        stage = core.device.makeTexture(descriptor: descriptor)
        stageRaw = stage?.makeTextureView(pixelFormat: .bgra8Unorm)
        return stage != nil && stageRaw != nil
    }

    private func report() {
        drawn += 1
        let time = CACurrentMediaTime()
        if statsStart == 0 { statsStart = time }
        let elapsed = time - statsStart
        guard elapsed >= 1 else { return }
        model.cinema.outputRate = Double(drawn) / elapsed
        model.cinema.sourceRate = Double(received) / elapsed
        drawn = 0
        received = 0
        statsStart = time
    }
}

/// One view on the glasses, two things to draw: calibration patterns or the video.
@MainActor
final class ScreenRouter: NSObject, MTKViewDelegate {
    private let model: AppModel
    private let patterns: CorrectionRenderer
    private let cinema: CinemaRenderer?

    init(core: MetalCore, model: AppModel) {
        self.model = model
        patterns = CorrectionRenderer(role: .glasses, core: core, model: model)
        cinema = CinemaRenderer(core: core, model: model)
        super.init()
        if cinema == nil { model.log("Cinema pipeline unavailable") }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        switch model.screenContent {
        case .patterns: patterns.draw(in: view)
        case .cinema: cinema?.draw(in: view)
        case .mirror: break
        }
    }
}
