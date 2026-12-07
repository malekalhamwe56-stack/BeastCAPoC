import UIKit

/// What iOS reports about the connected display. Nothing here is assumed or hardcoded.
struct DisplayInfo: Equatable {
    let drawable: CGSize
    let points: CGSize
    let nativeScale: CGFloat
    let nativeBounds: CGSize
    let currentMode: CGSize?
    let preferredMode: CGSize?
    let availableModes: [CGSize]
    let maximumFPS: Int

    @MainActor
    init(screen: UIScreen, drawable: CGSize) {
        self.drawable = drawable
        points = screen.bounds.size
        nativeScale = screen.nativeScale
        nativeBounds = screen.nativeBounds.size
        currentMode = screen.currentMode?.size
        preferredMode = screen.preferredMode?.size
        availableModes = screen.availableModes.map(\.size)
        maximumFPS = screen.maximumFramesPerSecond
    }

    var matchesOutputMode: Bool {
        guard let currentMode else { return false }
        return currentMode == drawable
    }

    /// A very wide picture usually means the glasses are in side-by-side 3D (or ultrawide).
    var isVeryWide: Bool { drawable.height > 0 && drawable.width / drawable.height > 3 }

    var headline: String {
        "\(Int(drawable.width)) x \(Int(drawable.height)) px, up to \(maximumFPS) Hz"
    }

    var report: String {
        func text(_ size: CGSize?) -> String {
            guard let size else { return "n/a" }
            return "\(Int(size.width))x\(Int(size.height))"
        }
        return """
        Rendered drawable: \(text(drawable))
        Points: \(text(points)), nativeScale: \(nativeScale)
        nativeBounds: \(text(nativeBounds))
        Current mode: \(text(currentMode)), preferred: \(text(preferredMode))
        Available modes: \(availableModes.map { text($0) }.joined(separator: ", "))
        Maximum FPS: \(maximumFPS)
        Drawable equals output mode: \(matchesOutputMode)
        """
    }
}
