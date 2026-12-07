import SwiftUI
import UIKit

/// Hosts the phone controls and asks iOS for the external display.
final class ControlViewController: UIHostingController<ControlView> {
    /// `UISceneAccessoryRegistration` on iOS 27; typed as Any so older systems can load the class.
    private var displayRegistration: Any?

    override func viewDidLoad() {
        super.viewDidLoad()

        // iOS 27 only connects an external-display scene after this registration.
        // iOS 18-26 connect it automatically from the Info.plist entry.
        if #available(iOS 27.0, *) {
            let configuration = UISceneConfiguration()
            configuration.delegateClass = ExternalSceneDelegate.self
            let accessory = UISceneAccessory.externalNonInteractive(sceneConfiguration: configuration)
            displayRegistration = registerSceneAccessory(accessory)
            AppModel.shared.log("Registered external display accessory")
        }
    }
}
