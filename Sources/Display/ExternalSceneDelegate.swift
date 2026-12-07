import UIKit

/// Owns the window on the connected display.
final class ExternalSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        // The default compensation rescales the picture, which would ruin per-pixel correction.
        windowScene.screen.overscanCompensation = UIScreen.OverscanCompensation.none

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = ExternalDisplayViewController(model: AppModel.shared)
        window.isHidden = false
        self.window = window
        AppModel.shared.log("External scene connected")
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        AppModel.shared.display = nil
        AppModel.shared.log("External scene disconnected")
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        AppModel.shared.log("External scene entered background")
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        AppModel.shared.log("External scene will enter foreground")
    }
}
