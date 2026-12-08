import Foundation
import MapKit

/// Fragt Fahrzeiten bei Apple Maps (MKDirections) ab.
///
/// Apple drosselt MKDirections. Deshalb:
/// - Ergebnisse werden pro Etappe und 15-Minuten-Zeitfenster gecacht,
/// - zwischen zwei Anfragen liegt ein Mindestabstand,
/// - bei Drosselung wird einmal mit Wartezeit wiederholt, danach ein klarer Fehler geworfen.
actor MapKitTravelTimeProvider: TravelTimeProvider {
    static let shared = MapKitTravelTimeProvider()

    private struct CacheKey: Hashable {
        enum Kind: Hashable { case departure, arrival }
        var origin: Coordinate
        var destination: Coordinate
        var kind: Kind
        var timeSlot: Int
        var preferences: RoutePreferences
    }

    private let slotLength: TimeInterval = 15 * 60
    private let minimumSpacing: Duration = .milliseconds(300)
    private let throttleRetryDelay: Duration = .seconds(3)

    private var cache: [CacheKey: LegEstimate] = [:]
    private var lastRequestStart: ContinuousClock.Instant?

    func estimate(from origin: Coordinate, to destination: Coordinate, anchor: TimeAnchor, preferences: RoutePreferences) async throws -> LegEstimate {
        let key = cacheKey(origin, destination, anchor, preferences)
        if let cached = cache[key] {
            return cached
        }

        let estimate = try await requestWithRetry(from: origin, to: destination, anchor: anchor, preferences: preferences)
        cache[key] = estimate
        // Eine Ankunfts-Abfrage liefert implizit auch die passende Abfahrtszeit. So trifft die
        // Vorwärts-Gegenprüfung der Rückwärtsplanung meist den Cache statt erneut MapKit.
        if case let .arrival(date) = anchor {
            let departure = date.addingTimeInterval(-estimate.travelTime)
            cache[cacheKey(origin, destination, .departure(departure), preferences)] = estimate
        }
        return estimate
    }

    /// Verwirft alle gecachten Fahrzeiten, z. B. zum Testen geänderter Verkehrslagen.
    /// - Returns: Anzahl der verworfenen Einträge.
    @discardableResult
    func clearCache() -> Int {
        let count = cache.count
        cache.removeAll()
        return count
    }

    // MARK: - Anfragen

    private func requestWithRetry(from origin: Coordinate, to destination: Coordinate, anchor: TimeAnchor, preferences: RoutePreferences) async throws -> LegEstimate {
        let routes = try await routesWithRetry(from: origin, to: destination, anchor: anchor, preferences: preferences, alternatives: false)
        guard let route = routes.first else {
            throw RoutingError.routeNotFound
        }
        return LegEstimate(
            travelTime: route.expectedTravelTime,
            distance: route.distance,
            path: route.polyline.coordinates
        )
    }

    private func routesWithRetry(from origin: Coordinate, to destination: Coordinate, anchor: TimeAnchor, preferences: RoutePreferences, alternatives: Bool) async throws -> [MKRoute] {
        do {
            return try await request(from: origin, to: destination, anchor: anchor, preferences: preferences, alternatives: alternatives)
        } catch RoutingError.throttled {
            try await Task.sleep(for: throttleRetryDelay)
            return try await request(from: origin, to: destination, anchor: anchor, preferences: preferences, alternatives: alternatives)
        }
    }

    private func request(from origin: Coordinate, to destination: Coordinate, anchor: TimeAnchor, preferences: RoutePreferences, alternatives: Bool) async throws -> [MKRoute] {
        try Task.checkCancellation()
        await keepMinimumSpacing()

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.clLocationCoordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.clLocationCoordinate))
        request.transportType = .automobile
        request.requestsAlternateRoutes = alternatives
        request.tollPreference = preferences.avoidTolls ? .avoid : .any
        request.highwayPreference = preferences.avoidHighways ? .avoid : .any
        switch anchor {
        case let .departure(date): request.departureDate = date
        case let .arrival(date): request.arrivalDate = date
        }

        let response: MKDirections.Response
        do {
            response = try await MKDirections(request: request).calculate()
        } catch {
            throw Self.routingError(from: error)
        }
        guard !response.routes.isEmpty else {
            throw RoutingError.routeNotFound
        }
        return response.routes
    }

    private func keepMinimumSpacing() async {
        let clock = ContinuousClock()
        if let lastRequestStart {
            let elapsed = clock.now - lastRequestStart
            if elapsed < minimumSpacing {
                try? await Task.sleep(for: minimumSpacing - elapsed)
            }
        }
        lastRequestStart = clock.now
    }

    // MARK: - Hilfsfunktionen

    private func cacheKey(_ origin: Coordinate, _ destination: Coordinate, _ anchor: TimeAnchor, _ preferences: RoutePreferences) -> CacheKey {
        let (kind, date): (CacheKey.Kind, Date) = switch anchor {
        case let .departure(date): (.departure, date)
        case let .arrival(date): (.arrival, date)
        }
        let slot = Int((date.timeIntervalSinceReferenceDate / slotLength).rounded())
        return CacheKey(origin: origin, destination: destination, kind: kind, timeSlot: slot, preferences: preferences)
    }

    private static func routingError(from error: any Error) -> RoutingError {
        if let error = error as? MKError {
            switch error.code {
            case .loadingThrottled:
                return .throttled
            case .directionsNotFound, .placemarkNotFound:
                return .routeNotFound
            case .serverFailure:
                return isNetworkError(error) ? .network : .unknown(error.localizedDescription)
            default:
                return .unknown(error.localizedDescription)
            }
        }
        return isNetworkError(error) ? .network : .unknown(error.localizedDescription)
    }

    private static func isNetworkError(_ error: any Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return underlying.domain == NSURLErrorDomain
        }
        return false
    }
}

extension MapKitTravelTimeProvider: RouteProvider {
    /// Routen für die Live-Navigation: mit Alternativen und bewusst ohne Cache,
    /// damit die Fahrzeiten den aktuellen Verkehr widerspiegeln.
    func routes(from origin: Coordinate, to destination: Coordinate, departure: Date, preferences: RoutePreferences) async throws -> [RouteOption] {
        let routes = try await routesWithRetry(from: origin, to: destination, anchor: .departure(departure), preferences: preferences, alternatives: true)
        return routes.map { route in
            RouteOption(
                name: route.name,
                travelTime: route.expectedTravelTime,
                distance: route.distance,
                path: route.polyline.coordinates,
                steps: route.steps.map {
                    RouteStep(instructions: $0.instructions, notice: $0.notice, distance: $0.distance, path: $0.polyline.coordinates)
                },
                hasTolls: route.hasTolls,
                hasHighways: route.hasHighways,
                advisoryNotices: route.advisoryNotices
            )
        }
    }
}

nonisolated private extension MKPolyline {
    var coordinates: [Coordinate] {
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&points, range: NSRange(location: 0, length: pointCount))
        return points.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }
}
