import Foundation
@testable import Pitstop

/// Liefert Fahrzeiten ohne Netzwerk. Die Fahrzeit wird über eine Closure bestimmt,
/// die Start, Ziel und Zeitanker kennt, damit sich Verkehr (uhrzeitabhängig) simulieren lässt.
final class MockTravelTimeProvider: TravelTimeProvider, @unchecked Sendable {
    struct Call: Equatable {
        var origin: Coordinate
        var destination: Coordinate
        var anchor: TimeAnchor
        var preferences = RoutePreferences()
    }

    private let travelTime: @Sendable (Coordinate, Coordinate, TimeAnchor) throws -> TimeInterval
    private let lock = NSLock()
    private var recordedCalls: [Call] = []

    init(travelTime: @escaping @Sendable (Coordinate, Coordinate, TimeAnchor) throws -> TimeInterval) {
        self.travelTime = travelTime
    }

    /// Feste Fahrzeit pro Etappe, unabhängig von der Uhrzeit.
    convenience init(fixed minutesByLeg: [Coordinate: TimeInterval]) {
        self.init { origin, _, _ in
            (minutesByLeg[origin] ?? 0) * 60
        }
    }

    var calls: [Call] {
        lock.withLock { recordedCalls }
    }

    func estimate(from origin: Coordinate, to destination: Coordinate, anchor: TimeAnchor, preferences: RoutePreferences) async throws -> LegEstimate {
        lock.withLock { recordedCalls.append(Call(origin: origin, destination: destination, anchor: anchor, preferences: preferences)) }
        let time = try travelTime(origin, destination, anchor)
        // 1 km pro Fahrminute – genug, um Distanzsummen zu prüfen.
        return LegEstimate(travelTime: time, distance: time / 60 * 1000, path: [origin, destination])
    }
}
