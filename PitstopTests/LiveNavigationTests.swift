import Foundation
import Testing
@testable import Pitstop

// MARK: - Testdaten

/// Bezugspunkt aller Teststrecken; Strecken führen von hier nach Norden.
private let origin = Coordinate(latitude: 52.0, longitude: 13.0)
private let metersPerDegreeLatitude = Geo.earthRadius * .pi / 180

/// Punkt `north` Meter nördlich und `east` Meter östlich des Bezugspunkts.
private func point(_ north: Double, east: Double = 0) -> Coordinate {
    Coordinate(
        latitude: origin.latitude + north / metersPerDegreeLatitude,
        longitude: origin.longitude + east / (metersPerDegreeLatitude * cos(origin.latitude * .pi / 180))
    )
}

private func time(_ hour: Int, _ minute: Int = 0) -> Date {
    Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 3600 + minute * 60))
}

private func isClose(_ value: Double?, _ expected: Double, within tolerance: Double = 2) -> Bool {
    guard let value else { return false }
    return abs(value - expected) <= tolerance
}

/// Gerade Linie zwischen zwei Punkten, fein unterteilt.
private func line(_ a: Coordinate, _ b: Coordinate, segments: Int = 20) -> [Coordinate] {
    (0...segments).map { index in
        let t = Double(index) / Double(segments)
        return Coordinate(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: a.longitude + (b.longitude - a.longitude) * t
        )
    }
}

/// Route aus einem einzigen Fahrabschnitt; optional über einen Umweg-Punkt.
private func route(from start: Coordinate, to end: Coordinate, minutes: Double, name: String = "B1", via detour: Coordinate? = nil) -> RouteOption {
    let path = detour.map { line(start, $0) + line($0, end).dropFirst() } ?? line(start, end)
    let distance = zip(path, path.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
    return RouteOption(
        name: name,
        travelTime: minutes * 60,
        distance: distance,
        path: path,
        steps: [
            RouteStep(instructions: "", distance: 0, path: [start]),
            RouteStep(instructions: "Der Straße folgen", distance: distance, path: path),
        ]
    )
}

private func fix(_ coordinate: Coordinate, accuracy: Double = 5, speed: Double = 0) -> LocationFix {
    LocationFix(coordinate: coordinate, horizontalAccuracy: accuracy, speed: speed, timestamp: .now)
}

/// Uhr, die Tests von Hand weiterstellen.
private final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(by seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

// MARK: - RouteTracker

@Suite("Fortschritt auf der Route")
struct RouteTrackerTests {
    /// 1 km nach Norden: 500 m geradeaus, dann rechts abbiegen. Wie bei MapKit gilt jede Anweisung am Ende ihres Abschnitts.
    private let route = RouteOption(
        name: "Teststraße",
        travelTime: 10 * 60,
        distance: 1000,
        path: line(point(0), point(1000), segments: 10),
        steps: [
            RouteStep(instructions: "", distance: 0, path: [point(0)]),
            RouteStep(instructions: "Rechts abbiegen", distance: 500, path: [point(0), point(500)]),
            RouteStep(instructions: "Das Ziel befindet sich rechts", distance: 500, path: [point(500), point(1000)]),
        ]
    )

    @Test("Position wird auf die Linie projiziert und das nächste Manöver bestimmt")
    func projectsOntoRoute() {
        var tracker = RouteTracker(route: route)
        let progress = tracker.update(with: point(300, east: 10))

        #expect(isClose(progress.distanceFromRoute, 10))
        #expect(isClose(progress.traveledDistance, 300))
        #expect(isClose(progress.remainingDistance, 700))
        #expect(isClose(progress.remainingTime, 7 * 60, within: 3))
        #expect(progress.maneuverStepIndex == 1)
        #expect(isClose(progress.distanceToManeuver, 200))
        #expect(!progress.isOffRoute)
        #expect(!progress.hasArrived)
    }

    @Test("Nach dem Manöver gilt die Zielanweisung des letzten Abschnitts")
    func lastStepPointsToDestination() {
        var tracker = RouteTracker(route: route)
        let progress = tracker.update(with: point(800))

        #expect(progress.maneuverStepIndex == 2)
        #expect(isClose(progress.distanceToManeuver, 200))
    }

    @Test("Erst mehrere Fixes neben der Route lösen eine Abweichung aus")
    func offRouteNeedsConsecutiveFixes() {
        var tracker = RouteTracker(route: route)
        let away = point(300, east: 150)

        #expect(!tracker.update(with: away).isOffRoute)
        #expect(!tracker.update(with: away).isOffRoute)
        #expect(tracker.update(with: away).isOffRoute)
        // Ein Fix zurück auf der Route setzt den Zähler zurück.
        #expect(!tracker.update(with: point(320)).isOffRoute)
        #expect(!tracker.update(with: away).isOffRoute)
    }

    @Test("Ungenaue Fixes zählen nicht als Abweichung")
    func inaccurateFixesAreTolerated() {
        var tracker = RouteTracker(route: route)
        let away = point(300, east: 120)
        for _ in 0..<5 {
            #expect(!tracker.update(with: away, accuracy: 100).isOffRoute)
        }
    }

    @Test("Am Ende der Route ist das Ziel erreicht")
    func detectsArrival() {
        var tracker = RouteTracker(route: route)
        #expect(!tracker.update(with: point(900)).hasArrived)
        #expect(tracker.update(with: point(985, east: 5)).hasArrived)
    }

    @Test("Manöverposition folgt der Geometrie der Steps, nicht ihrer gemeldeten Distanz")
    func maneuverUsesStepGeometry() {
        var skewed = route
        // Gemeldete Distanzen verschieben das Manöver um 100 m nach vorn, die Linien nicht.
        skewed.steps[1].distance = 400
        skewed.steps[2].distance = 600
        var tracker = RouteTracker(route: skewed)
        let progress = tracker.update(with: point(300))

        #expect(progress.maneuverStepIndex == 1)
        #expect(isClose(progress.distanceToManeuver, 200))
    }

    @Test("Auf Straße A kommt die Anweisung für A→B, nicht schon die für B→C")
    func announcesUpcomingTurnNotTheOneAfter() {
        let turns = RouteOption(
            name: "Teststraße",
            travelTime: 10 * 60,
            distance: 1000,
            path: line(point(0), point(1000), segments: 10),
            steps: [
                RouteStep(instructions: "", distance: 0, path: [point(0)]),
                RouteStep(instructions: "Links abbiegen auf B", distance: 300, path: [point(0), point(300)]),
                RouteStep(instructions: "Rechts abbiegen auf C", distance: 300, path: [point(300), point(600)]),
                RouteStep(instructions: "Das Ziel befindet sich rechts", distance: 400, path: [point(600), point(1000)]),
            ]
        )
        var tracker = RouteTracker(route: turns)

        let onA = tracker.update(with: point(100))
        #expect(onA.maneuverStepIndex.map { turns.steps[$0].instructions } == "Links abbiegen auf B")
        #expect(isClose(onA.distanceToManeuver, 200))

        let onB = tracker.update(with: point(400))
        #expect(onB.maneuverStepIndex.map { turns.steps[$0].instructions } == "Rechts abbiegen auf C")
        #expect(isClose(onB.distanceToManeuver, 200))
    }

    @Test("Angesagte Distanz wird auf sprechbare Werte gerundet")
    func spokenDistanceIsRounded() {
        #expect(LiveNavigationViewModel.spokenDistance(1000) == "einem Kilometer")
        #expect(LiveNavigationViewModel.spokenDistance(870) == "850 Metern")
        #expect(LiveNavigationViewModel.spokenDistance(130) == "150 Metern")
        #expect(LiveNavigationViewModel.spokenDistance(20) == "50 Metern")
    }
}

// MARK: - Live-Navigation

@MainActor
@Suite("Live-Navigation")
struct LiveNavigationViewModelTests {
    private let destination = point(5000)

    private func twoStopRequest() -> PlanRequest {
        PlanRequest(
            waypoints: [
                Waypoint(name: "Start", coordinate: origin, stayDuration: 0),
                Waypoint(name: "Ziel", coordinate: destination, stayDuration: 0),
            ],
            mode: .departure,
            referenceDate: time(8)
        )
    }

    private func makeNavigation(
        request: PlanRequest? = nil,
        schedule: TripSchedule? = nil,
        startIndex: Int = 1,
        provider: MockRouteProvider,
        travelTimes: MockTravelTimeProvider = MockTravelTimeProvider { _, _, _ in 0 },
        clock: TestClock
    ) -> LiveNavigationViewModel {
        LiveNavigationViewModel(
            request: request ?? twoStopRequest(),
            schedule: schedule,
            startIndex: startIndex,
            routeProvider: provider,
            travelTimeProvider: travelTimes,
            now: { clock.now }
        )
    }

    /// Navigation, die bereits auf der direkten Route (20 min) führt.
    private func guidingNavigation(provider: MockRouteProvider, clock: TestClock) async -> LiveNavigationViewModel {
        let navigation = makeNavigation(provider: provider, clock: clock)
        await navigation.handle(fix(origin))
        await navigation.startGuidance()
        return navigation
    }

    private static func directAndDetour(directMinutes: Double, detourMinutes: Double) -> MockRouteProvider {
        MockRouteProvider { start, end, _ in
            [
                route(from: start, to: end, minutes: detourMinutes, name: "Umweg", via: point(2500, east: 1500)),
                route(from: start, to: end, minutes: directMinutes, name: "Direkt"),
            ]
        }
    }

    @Test("Routenvorschläge werden nach Fahrzeit sortiert, die schnellste ist vorausgewählt")
    func sortsAndPreselectsFastestRoute() async {
        let clock = TestClock(time(8))
        let navigation = makeNavigation(provider: Self.directAndDetour(directMinutes: 20, detourMinutes: 25), clock: clock)

        await navigation.handle(fix(origin))

        #expect(navigation.phase == .choosingRoute)
        #expect(navigation.routeOptions.map(\.name) == ["Direkt", "Umweg"])
        #expect(navigation.selectedRoute?.name == "Direkt")
    }

    @Test("Ungenaue Startposition wird abgewartet")
    func waitsForAccurateStartFix() async {
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let navigation = makeNavigation(provider: provider, clock: TestClock(time(8)))

        await navigation.handle(fix(origin, accuracy: 800))

        #expect(navigation.phase == .locating)
        #expect(provider.calls.isEmpty)
    }

    @Test("Eine deutlich schnellere Alternative wird beim Refresh angeboten")
    func offersFasterRoute() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let navigation = await guidingNavigation(provider: provider, clock: clock)
        #expect(navigation.activeRoute?.name == "Direkt")

        // Stau auf der direkten Route: jetzt 30 min, der Umweg 15 min.
        provider.respond { start, end, _ in
            [
                route(from: start, to: end, minutes: 30, name: "Direkt"),
                route(from: start, to: end, minutes: 15, name: "Umweg", via: point(2500, east: 1500)),
            ]
        }
        clock.advance(by: 121)
        await navigation.handle(fix(point(200)))

        #expect(provider.calls.count == 2)
        #expect(navigation.activeRoute?.name == "Direkt")
        #expect(isClose(navigation.activeRoute?.travelTime, 30 * 60))
        #expect(navigation.fasterRouteOffer?.route.name == "Umweg")
        #expect(isClose(navigation.fasterRouteOffer?.timeSaved, 15 * 60))

        await navigation.acceptFasterRoute()
        #expect(navigation.activeRoute?.name == "Umweg")
        #expect(navigation.fasterRouteOffer == nil)
    }

    @Test("Geringe Zeitersparnis führt zu keinem Angebot")
    func ignoresSmallSavings() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let navigation = await guidingNavigation(provider: provider, clock: clock)

        provider.respond { start, end, _ in
            [
                route(from: start, to: end, minutes: 20, name: "Direkt"),
                route(from: start, to: end, minutes: 18, name: "Umweg", via: point(2500, east: 1500)),
            ]
        }
        clock.advance(by: 121)
        await navigation.handle(fix(point(200)))

        #expect(provider.calls.count == 2)
        #expect(navigation.fasterRouteOffer == nil)
    }

    @Test("Vor Ablauf des Intervalls wird nicht neu abgefragt")
    func respectsRefreshInterval() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let navigation = await guidingNavigation(provider: provider, clock: clock)

        clock.advance(by: 60)
        await navigation.handle(fix(point(200)))

        #expect(provider.calls.count == 1)
    }

    @Test("Neuberechnung nach Verlassen der Route, aber höchstens alle 20 Sekunden")
    func reroutesWithSpacing() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let recorder = AnnouncementRecorder()
        let navigation = await guidingNavigation(provider: provider, clock: clock)
        navigation.announcer = recorder
        let away = point(500, east: 300)

        clock.advance(by: 5)
        for _ in 0..<3 { await navigation.handle(fix(away)) }
        #expect(navigation.progress?.isOffRoute == true)
        #expect(provider.calls.count == 1)

        clock.advance(by: 20)
        await navigation.handle(fix(away))
        #expect(provider.calls.count == 2)
        #expect(provider.calls.last?.origin == away)
        #expect(recorder.texts.contains("Route wird neu berechnet."))
        // Die neue Route beginnt an der aktuellen Position, die Abweichung ist damit behoben.
        #expect(navigation.progress?.isOffRoute == false)
    }

    @Test("Ansagen kommen je Manöver einmal: 1 km vorher, 300 m vorher und jetzt")
    func announcesManeuverStages() async {
        let clock = TestClock(time(8))
        let path = line(origin, point(2000), segments: 20)
        let provider = MockRouteProvider { _, _, _ in
            [RouteOption(
                name: "Teststraße", travelTime: 20 * 60, distance: 2000, path: path,
                steps: [
                    RouteStep(instructions: "", distance: 0, path: [origin]),
                    RouteStep(instructions: "Rechts abbiegen", distance: 1500, path: Array(path[...15])),
                    RouteStep(instructions: "Das Ziel befindet sich rechts", distance: 500, path: Array(path[15...])),
                ]
            )]
        }
        let recorder = AnnouncementRecorder()
        let navigation = makeNavigation(provider: provider, clock: clock)
        navigation.announcer = recorder
        await navigation.handle(fix(origin))
        await navigation.startGuidance()

        for meters in [400.0, 520, 650, 1200, 1300, 1480, 1490] {
            await navigation.handle(fix(point(meters)))
        }

        #expect(recorder.texts == [
            "Route zu Ziel gestartet.",
            "In einem Kilometer: Rechts abbiegen",
            "In 300 Metern: Rechts abbiegen",
            "Rechts abbiegen",
        ])
    }

    @Test("Bei jedem neuen Manöver werden die Ansagen des aktuellen und nächsten Manövers vorab gerendert")
    func prefetchesUpcomingAnnouncements() async {
        let clock = TestClock(time(8))
        let path = line(origin, point(2000), segments: 20)
        let provider = MockRouteProvider { _, _, _ in
            [RouteOption(
                name: "Teststraße", travelTime: 20 * 60, distance: 2000, path: path,
                steps: [
                    RouteStep(instructions: "", distance: 0, path: [origin]),
                    RouteStep(instructions: "Rechts abbiegen", distance: 1500, path: Array(path[...15])),
                    RouteStep(instructions: "Das Ziel befindet sich rechts", distance: 500, path: Array(path[15...])),
                ]
            )]
        }
        let recorder = AnnouncementRecorder()
        let navigation = makeNavigation(provider: provider, clock: clock)
        navigation.announcer = recorder
        await navigation.handle(fix(origin))
        await navigation.startGuidance()

        // Schon während der Routenwahl: Startsatz und erste Manöver.
        let maneuvers = [
            "In einem Kilometer: Rechts abbiegen",
            "In 300 Metern: Rechts abbiegen",
            "Rechts abbiegen",
            "In einem Kilometer: Das Ziel befindet sich rechts",
            "In 300 Metern: Das Ziel befindet sich rechts",
            "Das Ziel befindet sich rechts",
        ]
        #expect(recorder.prefetches.first == ["Route zu Ziel gestartet."] + maneuvers)

        for meters in [400.0, 520, 650, 1200, 1480, 1490] {
            await navigation.handle(fix(point(meters)))
        }
        // Erstes Update auf der Route: alle Stufen, in zeitlicher Reihenfolge. Danach gleiches
        // Manöver, also kein erneuter Prefetch.
        #expect(recorder.prefetches.count == 2)
        #expect(recorder.prefetches.last == maneuvers + LiveNavigationViewModel.standingAnnouncements)
        // Alle gesprochenen Texte lagen vorab gerendert bereit.
        let prefetched = Set(recorder.prefetches.flatMap { $0 })
        #expect(Set(recorder.texts).isSubset(of: prefetched))
        // Nur „jetzt abbiegen“ ist dringend.
        #expect(recorder.urgencies.last == .immediate)
        #expect(recorder.urgencies.dropLast().allSatisfy { $0 == .normal })

        // Neues Manöver 400 m vor dem Ziel: Stufe 1 wird sofort angesagt, vorab gerendert
        // werden nur noch die folgenden Stufen.
        await navigation.handle(fix(point(1600)))
        #expect(recorder.texts.last == "In 400 Metern: Das Ziel befindet sich rechts")
        #expect(recorder.prefetches.count == 3)
        #expect(recorder.prefetches.last == [
            "In 300 Metern: Das Ziel befindet sich rechts",
            "Das Ziel befindet sich rechts",
        ] + LiveNavigationViewModel.standingAnnouncements)
    }

    @Test("Ankunft an einem Zwischenstopp, Weiterfahrt und Ziel")
    func arrivesAndContinues() async {
        let clock = TestClock(time(8))
        let middle = point(2000)
        let request = PlanRequest(
            waypoints: [
                Waypoint(name: "Start", coordinate: origin, stayDuration: 0),
                Waypoint(name: "Mitte", coordinate: middle, stayDuration: 15 * 60),
                Waypoint(name: "Ziel", coordinate: destination, stayDuration: 0),
            ],
            mode: .departure,
            referenceDate: time(8)
        )
        let provider = MockRouteProvider { start, end, _ in [route(from: start, to: end, minutes: 10)] }
        let navigation = makeNavigation(request: request, provider: provider, clock: clock)

        await navigation.handle(fix(origin))
        await navigation.startGuidance()
        await navigation.handle(fix(middle))
        #expect(navigation.phase == .arrived(stopIndex: 1))

        await navigation.continueToNextStop()
        #expect(navigation.phase == .choosingRoute)
        #expect(navigation.targetWaypoint.name == "Ziel")
        #expect(provider.calls.last?.destination == destination)

        await navigation.startGuidance()
        await navigation.handle(fix(destination))
        #expect(navigation.phase == .finished)
    }

    // MARK: Abgleich mit dem Zeitplan

    private let berlin = Coordinate(latitude: 52.52, longitude: 13.405)
    private let leipzig = Coordinate(latitude: 51.34, longitude: 12.375)
    private let munich = Coordinate(latitude: 48.137, longitude: 11.575)

    private func threeCities() -> [Waypoint] {
        [
            Waypoint(name: "Berlin", coordinate: berlin, stayDuration: 0),
            Waypoint(name: "Leipzig", coordinate: leipzig, stayDuration: 30 * 60),
            Waypoint(name: "München", coordinate: munich, stayDuration: 0),
        ]
    }

    /// Plan: 8:00 ab Berlin, 60 min nach Leipzig, 30 min Pause, 90 min nach München → 11:00.
    /// Live: Stau, nach Leipzig dauert es 80 min.
    private func delayedNavigation(schedule: TripSchedule) async -> LiveNavigationViewModel {
        let travelTimes = MockTravelTimeProvider(fixed: [berlin: 60, leipzig: 90])
        let provider = MockRouteProvider { start, end, _ in [route(from: start, to: end, minutes: 80)] }
        let navigation = makeNavigation(
            request: PlanRequest(waypoints: threeCities(), mode: .departure, referenceDate: time(8)),
            schedule: schedule,
            provider: provider,
            travelTimes: travelTimes,
            clock: TestClock(time(8))
        )
        await navigation.handle(fix(berlin))
        await navigation.startGuidance()
        return navigation
    }

    private func plannedSchedule() async throws -> TripSchedule {
        let calculator = ScheduleCalculator(provider: MockTravelTimeProvider(fixed: [berlin: 60, leipzig: 90]))
        return try await calculator.forward(threeCities(), departure: time(8))
    }

    @Test("Verspätung auf der aktuellen Etappe verschiebt die Endankunft")
    func projectsDelayAgainstPlan() async throws {
        let schedule = try await plannedSchedule()
        #expect(schedule.finalArrival == time(11))

        let navigation = await delayedNavigation(schedule: schedule)

        #expect(isClose(navigation.targetArrival?.timeIntervalSince(time(9, 20)), 0, within: 1))
        #expect(isClose(navigation.projectedFinalArrival?.timeIntervalSince(time(11, 20)), 0, within: 1))
        #expect(isClose(navigation.delay, 20 * 60, within: 1))
    }

    @Test("Im Ankunftsmodus zählt die Wunschankunft, der Puffer fängt Verspätung auf")
    func comparesAgainstTargetArrival() async throws {
        var schedule = try await plannedSchedule()
        schedule.targetArrival = time(11, 30)

        let navigation = await delayedNavigation(schedule: schedule)

        #expect(isClose(navigation.delay, -10 * 60, within: 1))
    }
}

// MARK: - Einstellungen in der Live-Navigation

extension LiveNavigationViewModelTests {
    /// Stau auf der direkten Route (30 min), der Umweg spart 15 min.
    private static func congestDirectRoute(_ provider: MockRouteProvider) {
        provider.respond { start, end, _ in
            [
                route(from: start, to: end, minutes: 30, name: "Direkt"),
                route(from: start, to: end, minutes: 15, name: "Umweg", via: point(2500, east: 1500)),
            ]
        }
    }

    @Test("Automatisch übernommene Route ersetzt die aktive ohne Angebot")
    func acceptsFasterRouteAutomatically() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let recorder = AnnouncementRecorder()
        let navigation = makeNavigation(provider: provider, clock: clock)
        navigation.acceptsFasterRoutesAutomatically = true
        navigation.announcer = recorder
        await navigation.handle(fix(origin))
        await navigation.startGuidance()

        Self.congestDirectRoute(provider)
        clock.advance(by: 121)
        await navigation.handle(fix(point(200)))

        #expect(navigation.activeRoute?.name == "Umweg")
        #expect(navigation.fasterRouteOffer == nil)
        #expect(recorder.texts.last == "Schnellere Route übernommen, 15 Minuten gespart.")
    }

    @Test("Ohne Angebote bleibt die gefahrene Route, ihre Fahrzeit wird trotzdem aufgefrischt")
    func offersNothingWhenDisabled() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        let navigation = makeNavigation(provider: provider, clock: clock)
        navigation.offersFasterRoutes = false
        await navigation.handle(fix(origin))
        await navigation.startGuidance()

        Self.congestDirectRoute(provider)
        clock.advance(by: 121)
        await navigation.handle(fix(point(200)))

        #expect(navigation.activeRoute?.name == "Direkt")
        #expect(isClose(navigation.activeRoute?.travelTime, 30 * 60))
        #expect(navigation.fasterRouteOffer == nil)
    }

    @Test("Routenvorlieben des Trips gehen an jede Routenabfrage")
    func passesRoutePreferences() async {
        let clock = TestClock(time(8))
        let provider = Self.directAndDetour(directMinutes: 20, detourMinutes: 25)
        var request = twoStopRequest()
        request.preferences = RoutePreferences(avoidTolls: true, avoidHighways: true)
        let navigation = makeNavigation(request: request, provider: provider, clock: clock)
        await navigation.handle(fix(origin))

        #expect(provider.calls.map(\.preferences) == [RoutePreferences(avoidTolls: true, avoidHighways: true)])
    }
}
