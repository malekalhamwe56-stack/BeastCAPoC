import MetalKit
import QuartzCore
import UIKit

/// Renders a pattern through the correction shader into an MTKView.
@MainActor
final class CorrectionRenderer: NSObject, @preconcurrency MTKViewDelegate {
    enum Role {
        case glasses
        case loupe
    }

    private let role: Role
    private let core: MetalCore
    private let model: AppModel
    private var source: (any MTLTexture)?
    private var sourceKey = ""

    init(role: Role, core: MetalCore, model: AppModel) {
        self.role = role
        self.core = core
        self.model = model
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        // iOS does not allow this app to submit GPU work from the background.
        guard UIApplication.shared.applicationState != .background else { return }

        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        guard width > 0, height > 0 else { return }

        let key = "\(role == .loupe ? "loupe" : model.pattern.rawValue) \(width)x\(height)"
        if key != sourceKey {
            source = role == .loupe
                ? PatternRenderer.loupeTexture(width: width, height: height, core: core)
                : PatternRenderer.texture(for: model.pattern, width: width, height: height, core: core)
            sourceKey = key
        }

        guard let source,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = core.queue.makeCommandBuffer()
        else { return }

        let encodeStart = CACurrentMediaTime()
        var uniforms = model.uniforms()
        if role == .loupe {
            // The loupe only illustrates X/Y shifts; it is not a view of the glasses.
            uniforms.redRadial = 0
            uniforms.blueRadial = 0
            if uniforms.compareMode == CompareMode.split.rawValue {
                uniforms.compareMode = CompareMode.corrected.rawValue
            }
        }
        core.encode(source: source, uniforms: uniforms, pass: pass, into: buffer)

        if role == .glasses {
            let stats = model.stats
            #if !targetEnvironment(simulator)
            drawable.addPresentedHandler { @Sendable presented in
                stats.recordPresent(time: presented.presentedTime, encodeStart: encodeStart)
            }
            #endif
            buffer.addCompletedHandler { @Sendable finished in
                stats.recordGPU(seconds: finished.gpuEndTime - finished.gpuStartTime,
                                error: finished.error?.localizedDescription)
            }
        }

        buffer.present(drawable)
        buffer.commit()
    }
}
