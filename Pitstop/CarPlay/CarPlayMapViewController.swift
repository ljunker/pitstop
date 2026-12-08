import MapKit
import UIKit

/// Basiskarte der CarPlay-Szene: eigene Position, Routenlinien und das aktuelle Ziel.
/// Die Bedienelemente darüber liefert die `CPMapTemplate`.
final class CarPlayMapViewController: UIViewController, MKMapViewDelegate {
    struct Route {
        var path: [Coordinate]
        var isPrimary: Bool
    }

    private let mapView = MKMapView()
    private var destination: MKPointAnnotation?
    /// Kennung der angezeigten Routen, damit die Karte nur bei echten Änderungen neu zeichnet.
    private var routesKey: [String]?

    override func viewDidLoad() {
        super.viewDidLoad()
        mapView.frame = view.bounds
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapView.delegate = self
        mapView.showsUserLocation = true
        mapView.showsCompass = false
        view.addSubview(mapView)
        followUser()
    }

    func followUser() {
        mapView.setUserTrackingMode(.followWithHeading, animated: true)
    }

    /// Ändert den Kartenabstand; `factor` < 1 zoomt hinein.
    func zoom(by factor: Double) {
        let camera = mapView.camera.copy() as? MKMapCamera ?? MKMapCamera()
        camera.centerCoordinateDistance = min(max(camera.centerCoordinateDistance * factor, 150), 2_000_000)
        mapView.setCamera(camera, animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applySettings()
    }

    /// Zeigt die Routen der laufenden Navigation; ohne Navigation nur die eigene Position.
    func update(for navigation: LiveNavigationViewModel?) {
        guard let navigation else {
            guard routesKey != [] else { return }
            routesKey = []
            show(routes: [], destination: nil)
            followUser()
            return
        }
        var routes: [Route] = []
        var key: [String] = []
        switch navigation.phase {
        case .choosingRoute:
            for option in navigation.routeOptions {
                let isPrimary = option.id == navigation.selectedRouteID
                routes.append(Route(path: option.path, isPrimary: isPrimary))
                key.append("\(option.id)-\(isPrimary)")
            }
        case .guiding:
            if let route = navigation.activeRoute {
                routes = [Route(path: route.path, isPrimary: true)]
                key = ["\(route.id)-true"]
            }
        default:
            break
        }
        key.append("target-\(navigation.targetIndex)")
        guard key != routesKey else { return }
        routesKey = key
        show(routes: routes, destination: navigation.targetWaypoint)
    }

    private func show(routes: [Route], destination waypoint: Waypoint?) {
        applySettings()
        mapView.removeOverlays(mapView.overlays)
        // Nicht gewählte Routen zuerst, damit die gewählte obenauf liegt.
        for route in routes.sorted(by: { !$0.isPrimary && $1.isPrimary }) where route.path.count >= 2 {
            let polyline = MKPolyline(coordinates: route.path.map(\.clLocationCoordinate), count: route.path.count)
            polyline.title = route.isPrimary ? Self.primaryTitle : nil
            mapView.addOverlay(polyline, level: .aboveRoads)
        }

        if let destination { mapView.removeAnnotation(destination) }
        destination = waypoint.map { waypoint in
            let annotation = MKPointAnnotation()
            annotation.coordinate = waypoint.coordinate.clLocationCoordinate
            annotation.title = waypoint.name
            return annotation
        }
        if let destination { mapView.addAnnotation(destination) }
    }

    private func applySettings() {
        let settings = AppSettings.shared
        mapView.showsTraffic = settings.showsTraffic
        mapView.preferredConfiguration = MKStandardMapConfiguration(
            elevationStyle: settings.showsRealisticElevation ? .realistic : .flat
        )
    }

    /// Zeigt alle Routenlinien vollständig, z. B. während der Routenwahl.
    func showOverview() {
        let rect = mapView.overlays.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        guard !rect.isNull else { return }
        mapView.setUserTrackingMode(.none, animated: false)
        let insets = view.safeAreaInsets
        let padding = UIEdgeInsets(top: insets.top + 40, left: insets.left + 40, bottom: insets.bottom + 40, right: insets.right + 40)
        mapView.setVisibleMapRect(rect, edgePadding: padding, animated: true)
    }

    // MARK: - MKMapViewDelegate

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        guard let polyline = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: polyline)
        let isPrimary = polyline.title == Self.primaryTitle
        renderer.strokeColor = isPrimary ? .systemBlue : .systemGray.withAlphaComponent(0.7)
        renderer.lineWidth = isPrimary ? 8 : 6
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }

    private static let primaryTitle = "primary"
}
