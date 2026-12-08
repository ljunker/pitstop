import Foundation

/// Ein Stopp, wie ihn die Berechnung sieht (unabhängig von SwiftData).
nonisolated struct Waypoint: Hashable, Sendable {
    var name: String
    var coordinate: Coordinate
    /// Aufenthalt in Sekunden. Für Start und Ziel ohne Bedeutung.
    var stayDuration: TimeInterval
}

/// Alle Eingaben einer Zeitplan-Berechnung. `Hashable`, damit sich erkennen lässt,
/// ob ein berechneter Plan noch zu den aktuellen Eingaben passt.
nonisolated struct PlanRequest: Hashable, Sendable {
    var waypoints: [Waypoint]
    var mode: PlanningMode
    /// Abfahrtszeit (Vorwärts) oder Wunsch-Ankunftszeit (Rückwärts).
    var referenceDate: Date
    /// Puffer vor der Wunsch-Ankunft (nur Rückwärtsplanung).
    var buffer: TimeInterval = 0
    var preferences = RoutePreferences()
}

nonisolated struct ScheduleEntry: Identifiable, Hashable, Sendable {
    var index: Int
    var waypoint: Waypoint
    /// `nil` am Start.
    var arrival: Date?
    /// `nil` am Ziel.
    var departure: Date?

    var id: Int { index }

    /// Tatsächlich eingeplanter Aufenthalt (0 für Start und Ziel).
    var stay: TimeInterval {
        guard let arrival, let departure else { return 0 }
        return departure.timeIntervalSince(arrival)
    }
}

nonisolated struct ScheduleLeg: Identifiable, Hashable, Sendable {
    /// Index des Ausgangsstopps; die Etappe führt zu `fromIndex + 1`.
    var fromIndex: Int
    var departure: Date
    var arrival: Date
    var travelTime: TimeInterval
    var distance: Double
    var path: [Coordinate]

    var id: Int { fromIndex }
    var toIndex: Int { fromIndex + 1 }
}

nonisolated struct TripSchedule: Hashable, Sendable {
    var entries: [ScheduleEntry]
    var legs: [ScheduleLeg]
    /// Bei Rückwärtsplanung die gewünschte Ankunft (ohne Puffer abgezogen).
    var targetArrival: Date?
    var buffer: TimeInterval = 0

    var startDeparture: Date? { entries.first?.departure }
    var finalArrival: Date? { entries.last?.arrival }
    var totalDistance: Double { legs.reduce(0) { $0 + $1.distance } }
    var totalDriveTime: TimeInterval { legs.reduce(0) { $0 + $1.travelTime } }
    var totalDuration: TimeInterval? {
        guard let start = startDeparture, let end = finalArrival else { return nil }
        return end.timeIntervalSince(start)
    }

    /// Abweichung der geplanten Ankunft von der Wunsch-Ankunft (positiv = zu spät).
    /// Grundlage für die spätere Warnung „nicht mehr zu schaffen“.
    var arrivalDeviation: TimeInterval? {
        guard let targetArrival, let finalArrival else { return nil }
        return finalArrival.timeIntervalSince(targetArrival)
    }

    /// Der nächste anzufahrende Stopp: der erste Stopp nach dem Start, dessen geplante Ankunft
    /// noch in der Zukunft liegt. Ist die Reise (laut Plan) vorbei, das Ziel.
    func nextStopIndex(at now: Date) -> Int? {
        guard entries.count >= 2 else { return nil }
        return entries.dropFirst().first { ($0.arrival ?? .distantPast) > now }?.index ?? entries.count - 1
    }
}

/// Berechnet Zeitpläne Etappe für Etappe. MapKit kennt keine Wegpunkte, deshalb wird jede
/// Etappe (A→B, B→C, …) einzeln und nacheinander angefragt.
nonisolated struct ScheduleCalculator: Sendable {
    let provider: any TravelTimeProvider
    /// Maximal tolerierte Abweichung der Vorwärts-Gegenprüfung von der Zielzeit.
    var tolerance: TimeInterval = 60
    /// Maximale Anzahl an Nachjustierungen nach der Rückwärtsrechnung.
    var maxAdjustments = 3

    func schedule(for request: PlanRequest) async throws -> TripSchedule {
        guard request.waypoints.count >= 2 else { throw RoutingError.notEnoughStops }
        switch request.mode {
        case .departure:
            return try await forward(request.waypoints, departure: request.referenceDate, preferences: request.preferences)
        case .arrival:
            return try await backward(request.waypoints, arrival: request.referenceDate, buffer: request.buffer, preferences: request.preferences)
        }
    }

    /// Vorwärtsplanung: Jede Etappe wird mit ihrer tatsächlichen Abfahrtszeit angefragt.
    /// Lässt sich später für den Unterwegs-Modus mit den verbleibenden Stopps wiederverwenden.
    func forward(_ waypoints: [Waypoint], departure: Date, preferences: RoutePreferences = RoutePreferences()) async throws -> TripSchedule {
        guard waypoints.count >= 2 else { throw RoutingError.notEnoughStops }
        let lastIndex = waypoints.count - 1
        var entries = [ScheduleEntry(index: 0, waypoint: waypoints[0], arrival: nil, departure: departure)]
        var legs: [ScheduleLeg] = []
        var clock = departure

        for index in 0..<lastIndex {
            let estimate = try await estimateLeg(from: waypoints[index], to: waypoints[index + 1], anchor: .departure(clock), preferences: preferences)
            let arrival = clock.addingTimeInterval(estimate.travelTime)
            legs.append(ScheduleLeg(
                fromIndex: index, departure: clock, arrival: arrival,
                travelTime: estimate.travelTime, distance: estimate.distance, path: estimate.path
            ))
            let isDestination = index + 1 == lastIndex
            let nextDeparture = isDestination ? nil : arrival.addingTimeInterval(waypoints[index + 1].stayDuration)
            entries.append(ScheduleEntry(index: index + 1, waypoint: waypoints[index + 1], arrival: arrival, departure: nextDeparture))
            if let nextDeparture { clock = nextDeparture }
        }
        return TripSchedule(entries: entries, legs: legs)
    }

    /// Rückwärtsplanung: Von der letzten Etappe nach vorne mit `arrival`-Anker rechnen,
    /// dann mit der gefundenen Startzeit vorwärts gegenprüfen und bei Abweichung nachjustieren.
    /// Das Ergebnis ist immer eine Vorwärtsrechnung, also realistisch fahrbar.
    func backward(_ waypoints: [Waypoint], arrival: Date, buffer: TimeInterval = 0, preferences: RoutePreferences = RoutePreferences()) async throws -> TripSchedule {
        guard waypoints.count >= 2 else { throw RoutingError.notEnoughStops }
        let target = arrival.addingTimeInterval(-buffer)

        // 1. Rückwärts: Ankunft an Stopp i+1 ist bekannt, gesucht ist die Abfahrt an Stopp i.
        var clock = target
        for index in stride(from: waypoints.count - 2, through: 0, by: -1) {
            let estimate = try await estimateLeg(from: waypoints[index], to: waypoints[index + 1], anchor: .arrival(clock), preferences: preferences)
            let departure = clock.addingTimeInterval(-estimate.travelTime)
            clock = index == 0 ? departure : departure.addingTimeInterval(-waypoints[index].stayDuration)
        }

        // 2. Vorwärts gegenprüfen und Startzeit um die Abweichung verschieben.
        var start = clock
        var latest = try await forward(waypoints, departure: start, preferences: preferences)
        var latestDeviation = deviation(of: latest, from: target)
        var result = latest
        var resultDeviation = latestDeviation

        for _ in 0..<maxAdjustments where abs(latestDeviation) > tolerance {
            start = start.addingTimeInterval(-latestDeviation)
            latest = try await forward(waypoints, departure: start, preferences: preferences)
            latestDeviation = deviation(of: latest, from: target)
            if isBetter(latestDeviation, than: resultDeviation) {
                result = latest
                resultDeviation = latestDeviation
            }
        }

        result.targetArrival = arrival
        result.buffer = buffer
        return result
    }

    /// Fragt eine Etappe an und ergänzt die Fehlermeldung um die Stoppnamen.
    private func estimateLeg(from origin: Waypoint, to destination: Waypoint, anchor: TimeAnchor, preferences: RoutePreferences) async throws -> LegEstimate {
        do {
            return try await provider.estimate(from: origin.coordinate, to: destination.coordinate, anchor: anchor, preferences: preferences)
        } catch RoutingError.routeNotFound {
            throw RoutingError.noRoute(from: origin.name, to: destination.name)
        }
    }

    private func deviation(of schedule: TripSchedule, from target: Date) -> TimeInterval {
        schedule.finalArrival.map { $0.timeIntervalSince(target) } ?? 0
    }

    /// Pünktlich (innerhalb der Toleranz oder früher) schlägt zu spät;
    /// unter gleichartigen Ergebnissen gewinnt die kleinere Abweichung.
    private func isBetter(_ deviation: TimeInterval, than other: TimeInterval) -> Bool {
        let onTime = deviation <= tolerance
        let otherOnTime = other <= tolerance
        if onTime != otherOnTime { return onTime }
        return abs(deviation) < abs(other)
    }
}
