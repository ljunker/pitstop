import CarPlay
import UIKit

/// Einstieg der CarPlay-Szene (in der Info.plist als Delegate der CarPlay-Rolle eingetragen).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var coordinator: CarPlayNavigationCoordinator?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController,
        to window: CPWindow
    ) {
        let mapViewController = CarPlayMapViewController()
        window.rootViewController = mapViewController
        coordinator = CarPlayNavigationCoordinator(interfaceController: interfaceController, mapViewController: mapViewController)
        CarPlayConnection.shared.isConnected = true
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController,
        from window: CPWindow
    ) {
        // Die Fahrt selbst läuft auf dem iPhone weiter.
        coordinator?.disconnect()
        coordinator = nil
        CarPlayConnection.shared.isConnected = false
    }
}
