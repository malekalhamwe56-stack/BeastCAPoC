import MetalKit
import UIKit

/// Full-screen Metal view on the connected display, one drawable pixel per output pixel.
final class ExternalDisplayViewController: UIViewController {
    private let model: AppModel
    private var metalView: MTKView?
    private var renderer: CorrectionRenderer?
    private var cursor: UIImageView?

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
        let arrow = UIImageView(image: UIImage(systemName: "cursorarrow",
                                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)))
        arrow.tintColor = .white
        arrow.layer.shadowColor = UIColor.black.cgColor
        arrow.layer.shadowOpacity = 1
        arrow.layer.shadowRadius = 2
        arrow.layer.shadowOffset = .zero
        view.addSubview(arrow)
        cursor = arrow
        model.browser.cursorMoved = { [weak self] point in self?.moveCursor(to: point) }
    }

    private func moveCursor(to point: CGPoint) {
        guard let cursor else { return }
        // The arrow's tip is near the top left of the symbol.
        cursor.frame.origin = CGPoint(x: point.x - 4, y: point.y - 2)
        cursor.isHidden = model.screenMode == .patterns || model.calibration.active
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
