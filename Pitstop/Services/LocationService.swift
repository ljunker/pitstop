import CoreLocation
import Observation

/// Eine GPS-Position, entkoppelt von `CLLocation`, damit die Navigationslogik testbar bleibt.
nonisolated struct LocationFix: Equatable, Sendable {
    var coordinate: Coordinate
    /// Horizontale Genauigkeit in Metern; negativ bedeutet ungültig.
    var horizontalAccuracy: Double
    /// Geschwindigkeit in m/s; negativ bedeutet unbekannt.
    var speed: Double
    var timestamp: Date
}

/// Liefert fortlaufend Positionen für die Navigation, auch bei gesperrtem Bildschirm.
@Observable
final class LocationService {
    private(set) var latestFix: LocationFix?
    private(set) var isAuthorizationDenied = false
    /// Wird bei jedem neuen Fix aufgerufen, unabhängig davon, ob gerade eine View beobachtet.
    @ObservationIgnored var onFix: ((LocationFix) -> Void)?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var updates: Task<Void, Never>?
    /// `CLServiceSession` gibt es erst ab iOS 18; deshalb typlos gehalten.
    @ObservationIgnored private var serviceSession: AnyObject?
    @ObservationIgnored private var backgroundSession: CLBackgroundActivitySession?

    func start() {
        guard updates == nil else { return }
        if #available(iOS 18.0, *) {
            serviceSession = CLServiceSession(authorization: .whenInUse)
        } else if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        // Hält die Updates im Hintergrund am Leben (blauer Standort-Hinweis in der Statusleiste).
        backgroundSession = CLBackgroundActivitySession()

        updates = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates(.automotiveNavigation) {
                    guard let self, !Task.isCancelled else { return }
                    if #available(iOS 18.0, *) {
                        isAuthorizationDenied = update.authorizationDenied || update.authorizationDeniedGlobally
                    }
                    guard let location = update.location else { continue }
                    let fix = LocationFix(
                        coordinate: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
                        horizontalAccuracy: location.horizontalAccuracy,
                        speed: location.speed,
                        timestamp: location.timestamp
                    )
                    latestFix = fix
                    onFix?(fix)
                }
            } catch {
                // Die Updates enden nur bei Abbruch; dann gibt es nichts weiter zu tun.
            }
        }
    }

    func stop() {
        updates?.cancel()
        updates = nil
        backgroundSession?.invalidate()
        backgroundSession = nil
        if #available(iOS 18.0, *) {
            (serviceSession as? CLServiceSession)?.invalidate()
        }
        serviceSession = nil
    }
}
