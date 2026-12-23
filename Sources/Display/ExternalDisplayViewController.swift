import MetalKit
import UIKit

/// Full-screen Metal view on the connected display, one drawable pixel per output pixel.
final class ExternalDisplayViewController: UIViewController {
    private let model: AppModel
    private var metalView: MTKView?
    private var renderer: CorrectionRenderer?

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let core = MetalCore.shared else {
            model.log("Metal pipeline unavailable")
            return
        }
        // The web view sits underneath; the Metal view covers it except in direct mode.
        view.addSubview(model.browser.rootView())

        let metalView = MTKView(frame: view.bounds, device: core.device)
        metalView.colorPixelFormat = MetalCore.pixelFormat
        metalView.autoResizeDrawable = false
        metalView.framebufferOnly = true

        let renderer = CorrectionRenderer(role: .glasses, core: core, model: model)
        metalView.delegate = renderer
        view.addSubview(metalView)

        self.metalView = metalView
        self.renderer = renderer

        // The pointer is its own layer on top, so it moves at full frame rate.
        let pointer = CursorView(frame: .zero)
        view.addSubview(pointer)
        model.browser.cursorChanged = { [weak pointer] point, shape, onDark in
            pointer?.update(point: point, shape: shape, onDark: onDark)
        }
        model.browser.clicked = { [weak pointer] in pointer?.pulse() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let metalView, let screen = view.window?.windowScene?.screen else { return }

        metalView.frame = view.bounds
        let scale = screen.nativeScale
        metalView.contentScaleFactor = scale
        let size = CGSize(width: (view.bounds.width * scale).rounded(),
                          height: (view.bounds.height * scale).rounded())
        metalView.drawableSize = size
        metalView.preferredFramesPerSecond = screen.maximumFramesPerSecond

        model.browser.layout(size: view.bounds.size, pixelsPerPoint: scale)

        let info = DisplayInfo(screen: screen, drawable: size)
        if info != model.display {
            model.display = info
            model.stats.reset(refreshRate: info.maximumFPS)
            model.log("Display: \(info.headline)")
        }
    }
}
