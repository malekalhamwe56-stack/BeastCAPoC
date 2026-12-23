import MetalKit
import QuartzCore
import UIKit

/// Renders a pattern through the correction shader into an MTKView.
@MainActor
final class CorrectionRenderer: NSObject, MTKViewDelegate {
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

        let onGlasses = role == .glasses
        if onGlasses {
            // No pointer over the calibration crosses or the test patterns.
            view.superview?.subviews.last?.isHidden = model.calibration.active || model.screenMode == .patterns
            // Direct mode: hide the Metal picture and let the web view underneath show.
            let video = model.screenMode == .browser && model.browser.videoActive
            let direct = (model.screenMode == .direct || video) && !model.calibration.active
            view.alpha = direct ? 0 : 1
            if direct { return }
        }

        var key = "\(role == .loupe ? "loupe" : model.pattern.rawValue) \(width)x\(height)"
        if onGlasses && model.calibration.active {
            let c = model.calibration
            let offset = c.editingBlue ? c.blue[c.point] : c.red[c.point]
            key = "calibration \(c.point) \(c.editingBlue) \(offset.x) \(offset.y) \(width)x\(height)"
        }
        if onGlasses && model.screenMode == .browser && !model.calibration.active {
            source = model.browser.frame(width: width, height: height, core: core)
            sourceKey = ""
        } else if key != sourceKey {
            source = role == .loupe
                ? PatternRenderer.loupeTexture(width: width, height: height, core: core)
                : onGlasses && model.calibration.active
                    ? PatternRenderer.calibrationTexture(model.calibration, width: width, height: height, core: core)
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
