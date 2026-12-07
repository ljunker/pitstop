import Foundation

nonisolated enum RoutingError: LocalizedError, Equatable, Sendable {
    case notEnoughStops
    /// Vom Provider geworfen; der Rechner ersetzt ihn durch `noRoute` mit Stoppnamen.
    case routeNotFound
    case noRoute(from: String, to: String)
    case throttled
    case network
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .notEnoughStops:
            "Für einen Zeitplan brauchst du mindestens Start und Ziel."
        case .routeNotFound:
            "Für eine Etappe wurde keine Autoroute gefunden."
        case let .noRoute(from, to):
            "Zwischen „\(from)“ und „\(to)“ wurde keine Autoroute gefunden."
        case .throttled:
            "Apple Maps hat zu viele Anfragen erhalten. Bitte versuche es in einer Minute erneut."
        case .network:
            "Keine Verbindung zu Apple Maps. Prüfe deine Internetverbindung."
        case let .unknown(message):
            "Die Route konnte nicht berechnet werden: \(message)"
        }
    }
}
