import Foundation
import Testing
@testable import Pitstop

// MARK: - Testdaten

/// Uhrzeit an einem festen Testtag (zeitzonenunabhängig).
private func time(_ hour: Int, _ minute: Int = 0) -> Date {
    Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 3600 + minute * 60))
}

/// Zeitspannen aus Date-Differenzen sind Gleitkommazahlen; auf Millisekunden genau vergleichen.
private func isClose(_ value: TimeInterval?, _ expected: TimeInterval) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 0.001
}

private let berlin = Coordinate(latitude: 52.52, longitude: 13.405)
private let leipzig = Coordinate(latitude: 51.34, longitude: 12.375)
private let munich = Coordinate(latitude: 48.137, longitude: 11.575)

/// Berlin → Leipzig (60 min) → München (90 min), 30 min Aufenthalt in Leipzig.
private func threeStops(startStay: TimeInterval = 0, destinationStay: TimeInterval = 0) -> [Waypoint] {
    [
        Waypoint(name: "Berlin", coordinate: berlin, stayDuration: startStay),
        Waypoint(name: "Leipzig", coordinate: leipzig, stayDuration: 30 * 60),
        Waypoint(name: "München", coordinate: munich, stayDuration: destinationStay),
    ]
}

private func fixedProvider() -> MockTravelTimeProvider {
    MockTravelTimeProvider(fixed: [berlin: 60, leipzig: 90])
}

private func departureTime(of anchor: TimeAnchor) -> Date {
    switch anchor {
    case let .departure(date), let .arrival(date): date
    }
}

// MARK: - Vorwärtsplanung

@Suite("Vorwärtsplanung")
struct ForwardPlanningTests {
    @Test("Ankunft, Aufenthalt und Abfahrt werden Etappe für Etappe aufaddiert")
    func chainsLegsAndStays() async throws {
        let calculator = ScheduleCalculator(provider: fixedProvider())
        let schedule = try await calculator.schedule(for: PlanRequest(
            waypoints: threeStops(), mode: .departure, referenceDate: time(8)
        ))

        #expect(schedule.entries.count == 3)
        #expect(schedule.legs.count == 2)

        #expect(schedule.entries[0].arrival == nil)
        #expect(schedule.entries[0].departure == time(8))

        #expect(schedule.entries[1].arrival == time(9))
        #expect(schedule.entries[1].departure == time(9, 30))
        #expect(isClose(schedule.entries[1].stay, 30 * 60))

        #expect(schedule.entries[2].arrival == time(11))
        #expect(schedule.entries[2].departure == nil)

        #expect(schedule.totalDriveTime == 150 * 60)
        #expect(isClose(schedule.totalDuration, 180 * 60))
        #expect(schedule.totalDistance == 150_000)
        #expect(schedule.arrivalDeviation == nil)
    }

    @Test("Jede Etappe wird mit ihrer tatsächlichen Abfahrtszeit angefragt")
    func usesDepartureAnchors() async throws {
        let provider = fixedProvider()
        _ = try await ScheduleCalculator(provider: provider).forward(threeStops(), departure: time(8))

        #expect(provider.calls == [
            .init(origin: berlin, destination: leipzig, anchor: .departure(time(8))),
            .init(origin: leipzig, destination: munich, anchor: .departure(time(9, 30))),
        ])
    }

    @Test("Aufenthalt an Start und Ziel wird ignoriert")
    func ignoresStayAtStartAndDestination() async throws {
        let calculator = ScheduleCalculator(provider: fixedProvider())
        let schedule = try await calculator.forward(
            threeStops(startStay: 45 * 60, destinationStay: 120 * 60),
            departure: time(8)
        )

        #expect(schedule.startDeparture == time(8))
        #expect(schedule.finalArrival == time(11))
        #expect(schedule.entries[2].stay == 0)
    }

    @Test("Uhrzeitabhängige Fahrzeiten (Berufsverkehr) fließen pro Etappe ein")
    func appliesTimeDependentTravelTimes() async throws {
        // Abfahrten ab 9 Uhr sind im Stau: doppelte Fahrzeit.
        let provider = MockTravelTimeProvider { origin, _, anchor in
            let base: TimeInterval = origin == berlin ? 60 : 90
            return departureTime(of: anchor) >= time(9) ? base * 2 * 60 : base * 60
        }
        let schedule = try await ScheduleCalculator(provider: provider).forward(threeStops(), departure: time(8))

        #expect(schedule.entries[1].arrival == time(9))
        #expect(schedule.legs[1].travelTime == 180 * 60)
        #expect(schedule.finalArrival == time(12, 30))
    }
}

// MARK: - Rückwärtsplanung

@Suite("Rückwärtsplanung")
struct BackwardPlanningTests {
    @Test("Startzeit wird von der Wunsch-Ankunft zurückgerechnet")
    func computesStartFromDesiredArrival() async throws {
        let calculator = ScheduleCalculator(provider: fixedProvider())
        let schedule = try await calculator.schedule(for: PlanRequest(
            waypoints: threeStops(), mode: .arrival, referenceDate: time(18)
        ))

        #expect(schedule.startDeparture == time(15))
        #expect(schedule.entries[1].arrival == time(16))
        #expect(schedule.entries[1].departure == time(16, 30))
        #expect(schedule.finalArrival == time(18))
        #expect(schedule.targetArrival == time(18))
        #expect(isClose(schedule.arrivalDeviation, 0))
    }

    @Test("Erst Arrival-Anker von hinten, dann genau eine Vorwärts-Gegenprüfung")
    func usesArrivalAnchorsThenVerifiesForward() async throws {
        let provider = fixedProvider()
        _ = try await ScheduleCalculator(provider: provider).backward(threeStops(), arrival: time(18))

        #expect(provider.calls == [
            .init(origin: leipzig, destination: munich, anchor: .arrival(time(18))),
            .init(origin: berlin, destination: leipzig, anchor: .arrival(time(16))),
            .init(origin: berlin, destination: leipzig, anchor: .departure(time(15))),
            .init(origin: leipzig, destination: munich, anchor: .departure(time(16, 30))),
        ])
    }

    @Test("Puffer verschiebt die geplante Ankunft vor die Wunschzeit")
    func appliesBuffer() async throws {
        let calculator = ScheduleCalculator(provider: fixedProvider())
        let schedule = try await calculator.schedule(for: PlanRequest(
            waypoints: threeStops(), mode: .arrival, referenceDate: time(18), buffer: 15 * 60
        ))

        #expect(schedule.finalArrival == time(17, 45))
        #expect(schedule.startDeparture == time(14, 45))
        #expect(schedule.targetArrival == time(18))
        #expect(schedule.buffer == 15 * 60)
        #expect(isClose(schedule.arrivalDeviation, -15 * 60))
    }

    @Test("Abweichung in der Gegenprüfung wird durch frühere Abfahrt nachjustiert")
    func adjustsWhenForwardCheckDeviates() async throws {
        // Abfahrten zwischen 16 und 18 Uhr dauern 2 h statt 1 h. Die Arrival-Abfrage
        // schätzt (wie eine ungenaue API) immer 1 h, die Gegenprüfung deckt den Stau auf.
        let provider = MockTravelTimeProvider { _, _, anchor in
            switch anchor {
            case .arrival:
                return 60 * 60
            case let .departure(date):
                return (time(16)..<time(18)).contains(date) ? 120 * 60 : 60 * 60
            }
        }
        let waypoints = Array(threeStops().prefix(1)) + [Waypoint(name: "Ziel", coordinate: munich, stayDuration: 0)]

        let schedule = try await ScheduleCalculator(provider: provider).backward(waypoints, arrival: time(18, 30))

        // Erste Schätzung: 17:30 → tatsächlich 19:30 (+60 min) → nachjustiert auf 16:30 → 18:30.
        #expect(schedule.startDeparture == time(16, 30))
        #expect(schedule.finalArrival == time(18, 30))
        #expect(provider.calls.map(\.anchor) == [
            .arrival(time(18, 30)),
            .departure(time(17, 30)),
            .departure(time(16, 30)),
        ])
    }

    @Test("Ohne Konvergenz: begrenzte Iterationen, pünktlicher Plan wird bevorzugt")
    func prefersOnTimePlanWhenNotConverging() async throws {
        // Ab 16 Uhr Abfahrt: 3 h, davor 1 h. Die Startzeit pendelt zwischen 15 und 17 Uhr.
        let provider = MockTravelTimeProvider { _, _, anchor in
            switch anchor {
            case .arrival:
                return 60 * 60
            case let .departure(date):
                return date >= time(16) ? 180 * 60 : 60 * 60
            }
        }
        let waypoints = [
            Waypoint(name: "A", coordinate: berlin, stayDuration: 0),
            Waypoint(name: "B", coordinate: munich, stayDuration: 0),
        ]
        let calculator = ScheduleCalculator(provider: provider, tolerance: 60, maxAdjustments: 3)

        let schedule = try await calculator.backward(waypoints, arrival: time(18))

        let forwardChecks = provider.calls.filter { if case .departure = $0.anchor { true } else { false } }
        #expect(forwardChecks.count == 1 + 3)
        #expect(schedule.finalArrival == time(16))
        #expect((schedule.arrivalDeviation ?? 0) <= 0)
    }

    @Test("Kleine Abweichungen innerhalb der Toleranz lösen keine Nachjustierung aus")
    func acceptsDeviationWithinTolerance() async throws {
        let provider = MockTravelTimeProvider { _, _, anchor in
            if case .arrival = anchor { 60 * 60 } else { 60 * 60 + 30 }
        }
        let waypoints = [
            Waypoint(name: "A", coordinate: berlin, stayDuration: 0),
            Waypoint(name: "B", coordinate: munich, stayDuration: 0),
        ]

        let schedule = try await ScheduleCalculator(provider: provider).backward(waypoints, arrival: time(12))

        #expect(provider.calls.count == 2)
        #expect(isClose(schedule.arrivalDeviation, 30))
    }
}

// MARK: - Fehler und Hilfsfunktionen

@Suite("Fehler und nächster Stopp")
struct ScheduleMiscTests {
    @Test("Weniger als zwei Stopps ergibt einen Fehler", arguments: [PlanningMode.departure, .arrival])
    func requiresTwoStops(mode: PlanningMode) async {
        let calculator = ScheduleCalculator(provider: fixedProvider())
        await #expect(throws: RoutingError.notEnoughStops) {
            try await calculator.schedule(for: PlanRequest(
                waypoints: Array(threeStops().prefix(1)), mode: mode, referenceDate: time(8)
            ))
        }
    }

    @Test("Fehler des Providers werden durchgereicht")
    func propagatesProviderErrors() async {
        let provider = MockTravelTimeProvider { _, _, _ in throw RoutingError.throttled }
        await #expect(throws: RoutingError.throttled) {
            try await ScheduleCalculator(provider: provider).forward(threeStops(), departure: time(8))
        }
    }

    @Test("Fehlende Route wird mit den Namen der Etappe gemeldet")
    func namesStopsWhenRouteIsMissing() async {
        let provider = MockTravelTimeProvider { origin, _, _ in
            if origin == leipzig { throw RoutingError.routeNotFound }
            return 60 * 60
        }
        await #expect(throws: RoutingError.noRoute(from: "Leipzig", to: "München")) {
            try await ScheduleCalculator(provider: provider).forward(threeStops(), departure: time(8))
        }
    }

    @Test("Nächster Stopp ist der erste mit Ankunft in der Zukunft")
    func nextStopIndex() async throws {
        let schedule = try await ScheduleCalculator(provider: fixedProvider()).forward(threeStops(), departure: time(8))

        #expect(schedule.nextStopIndex(at: time(7)) == 1)
        #expect(schedule.nextStopIndex(at: time(9, 15)) == 2)
        #expect(schedule.nextStopIndex(at: time(23)) == 2)
    }
}
