import Observation

/// Ob gerade ein CarPlay-Display verbunden ist; für die Entwickler-Einstellungen.
@Observable
final class CarPlayConnection {
    static let shared = CarPlayConnection()

    var isConnected = false
}
