import CoreLocation
import Foundation

/// Eigene, `Sendable`/`Hashable` Koordinate, damit die Routing-Logik unabhängig von
/// MapKit-Typen testbar ist und als Cache-Schlüssel dienen kann.
nonisolated struct Coordinate: Hashable, Codable, Sendable {
    var latitude: Double
    var longitude: Double
}

nonisolated extension Coordinate {
    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Zeitlicher Anker für eine Etappe: Fahrzeiten hängen vom Verkehr und damit von der Uhrzeit ab.
nonisolated enum TimeAnchor: Hashable, Sendable {
    /// Losfahren zu diesem Zeitpunkt (Vorwärtsplanung).
    case departure(Date)
    /// Ankommen zu diesem Zeitpunkt (Rückwärtsplanung).
    case arrival(Date)
}

/// Ergebnis einer Routenabfrage für genau eine Etappe.
nonisolated struct LegEstimate: Hashable, Sendable {
    var travelTime: TimeInterval
    var distance: Double
    var path: [Coordinate]
}

/// Liefert Fahrzeit und Strecke für eine einzelne Etappe.
/// Produktiv über MapKit, in Tests über einen Mock.
nonisolated protocol TravelTimeProvider: Sendable {
    func estimate(from origin: Coordinate, to destination: Coordinate, anchor: TimeAnchor, preferences: RoutePreferences) async throws -> LegEstimate
}
