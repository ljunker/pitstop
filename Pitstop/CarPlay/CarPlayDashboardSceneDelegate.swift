import CarPlay
import UIKit

/// Kachel im CarPlay-Dashboard (geteilte Ansicht neben z. B. Musik).
/// Zeigt nur die Karte; Abbiegehinweise blendet CarPlay selbst aus der laufenden `CPNavigationSession` ein.
final class CarPlayDashboardSceneDelegate: UIResponder, CPTemplateApplicationDashboardSceneDelegate {
    private var mapViewController: CarPlayMapViewController?

    func templateApplicationDashboardScene(
        _ templateApplicationDashboardScene: CPTemplateApplicationDashboardScene,
        didConnect dashboardController: CPDashboardController,
        to window: UIWindow
    ) {
        let mapViewController = CarPlayMapViewController()
        window.rootViewController = mapViewController
        self.mapViewController = mapViewController
        observe()
    }

    func templateApplicationDashboardScene(
        _ templateApplicationDashboardScene: CPTemplateApplicationDashboardScene,
        didDisconnect dashboardController: CPDashboardController,
        from window: UIWindow
    ) {
        mapViewController = nil
    }

    /// `withObservationTracking` meldet nur die nächste Änderung, daher nach jedem Durchlauf neu registrieren.
    private func observe() {
        guard let mapViewController else { return }
        withObservationTracking {
            mapViewController.update(for: NavigationSession.shared.navigation)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
    }
}
