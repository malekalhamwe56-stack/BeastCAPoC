import SwiftUI
import UIKit

final class MainSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = ControlViewController(rootView: ControlView(model: AppModel.shared))
        window.makeKeyAndVisible()
        self.window = window

        // Locking the phone would cut the picture on the glasses.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        AppModel.shared.log("App entered background")
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        AppModel.shared.log("App returning to foreground")
    }
}
