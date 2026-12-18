import Foundation

/// Ein Abschnitt einer Route mit genau einer Fahranweisung (z. B. „Rechts abbiegen auf …“).
/// Die Anweisung gilt am Ende des Abschnitts: Die Linie führt bis zum Manöver (beim letzten Step bis zum Ziel).
nonisolated struct RouteStep: Hashable, Sendable {
    var instructions: String
    var notice: String?
    var distance: Double
    var path: [Coordinate]
}

/// Eine von mehreren möglichen Routen für die aktuelle Etappe, mit Fahrzeit inklusive Verkehr.
nonisolated struct RouteOption: Identifiable, Hashable, Sendable {
    var id = UUID()
    /// Hauptstraße der Route, z. B. „A9“.
    var name: String
    var travelTime: TimeInterval
    var distance: Double
    var path: [Coordinate]
    var steps: [RouteStep]
    var hasTolls = false
    var hasHighways = false
    var advisoryNotices: [String] = []
}

/// Liefert Routen inklusive Alternativen für die Live-Navigation.
/// Produktiv über MapKit, in Tests über einen Mock.
nonisolated protocol RouteProvider: Sendable {
    func routes(from origin: Coordinate, to destination: Coordinate, departure: Date, preferences: RoutePreferences) async throws -> [RouteOption]
}

/// Geometrie auf der Erdkugel; für die kurzen Abstände der Navigation genügen lokale Näherungen.
nonisolated enum Geo {
    static let earthRadius = 6_371_000.0

    /// Großkreis-Abstand in Metern.
    static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Projiziert `point` auf die Strecke `a`–`b` (lokale ebene Näherung um `point`).
    /// - Returns: Anteil entlang der Strecke (0…1) und Abstand des Punkts zur Strecke in Metern.
    static func projection(of point: Coordinate, onSegmentFrom a: Coordinate, to b: Coordinate) -> (fraction: Double, distance: Double) {
        let metersPerDegreeLatitude = earthRadius * .pi / 180
        let metersPerDegreeLongitude = metersPerDegreeLatitude * cos(point.latitude * .pi / 180)
        let ax = (a.longitude - point.longitude) * metersPerDegreeLongitude
        let ay = (a.latitude - point.latitude) * metersPerDegreeLatitude
        let dx = (b.longitude - point.longitude) * metersPerDegreeLongitude - ax
        let dy = (b.latitude - point.latitude) * metersPerDegreeLatitude - ay
        let lengthSquared = dx * dx + dy * dy
        let fraction = lengthSquared > 0 ? min(1, max(0, -(ax * dx + ay * dy) / lengthSquared)) : 0
        let cx = ax + fraction * dx
        let cy = ay + fraction * dy
        return (fraction, sqrt(cx * cx + cy * cy))
    }

    /// Kürzester Abstand eines Punkts zu einer Linie aus Koordinaten.
    static func distance(from point: Coordinate, toPath path: [Coordinate]) -> Double {
        guard path.count >= 2 else { return path.first.map { distance(point, $0) } ?? .infinity }
        var best = Double.infinity
        for index in 0..<(path.count - 1) {
            best = min(best, projection(of: point, onSegmentFrom: path[index], to: path[index + 1]).distance)
        }
        return best
    }
}
