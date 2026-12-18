import Foundation
import SwiftData
import Testing
@testable import Pitstop

// MARK: - Reihenfolge optimieren

/// Orte auf einer Linie; eine Längengrad-Einheit entspricht einer Fahrminute.
private func point(_ x: Double) -> Coordinate {
    Coordinate(latitude: 50, longitude: x)
}

private func linearProvider() -> MockTravelTimeProvider {
    MockTravelTimeProvider { origin, destination, _ in
        abs(origin.longitude - destination.longitude) * 60
    }
}

private func waypoints(_ positions: [Double]) -> [Waypoint] {
    positions.enumerated().map { index, x in
        Waypoint(name: "P\(index)", coordinate: point(x), stayDuration: 0)
    }
}

@Suite("Reihenfolge optimieren")
struct RouteOptimizerTests {
    @Test("Zwischenstopps werden in die schnellste Reihenfolge gebracht, Start und Ziel bleiben")
    func findsFastestOrder() async throws {
        let optimizer = RouteOptimizer(provider: linearProvider())
        let result = try await optimizer.optimize(waypoints([0, 8, 2, 5, 10]), departure: .now)

        #expect(result.order == [0, 2, 3, 1, 4])
        #expect(result.originalTravelTime == 22 * 60)
        #expect(result.optimizedTravelTime == 10 * 60)
        #expect(result.timeSaved == 12 * 60)
        #expect(result.isImprovement)
    }

    @Test("Eine bereits optimale Reihenfolge bleibt unverändert")
    func keepsOptimalOrder() async throws {
        let optimizer = RouteOptimizer(provider: linearProvider())
        let result = try await optimizer.optimize(waypoints([0, 2, 5, 8, 10]), departure: .now)

        #expect(result.order == [0, 1, 2, 3, 4])
        #expect(!result.isImprovement)
        #expect(result.timeSaved == 0)
    }

    @Test("Kleine Ersparnisse unter der Mindestersparnis werden ignoriert")
    func ignoresTinySavings() async throws {
        var optimizer = RouteOptimizer(provider: linearProvider())
        optimizer.minimumSaving = 5 * 60
        // Vertauschen von 2 und 3 spart nur 2 Minuten.
        let result = try await optimizer.optimize(waypoints([0, 3, 2, 10]), departure: .now)
        #expect(!result.isImprovement)
    }

    @Test("Fragt jede nötige Etappe genau einmal ab")
    func requestsEachLegOnce() async throws {
        let provider = linearProvider()
        _ = try await RouteOptimizer(provider: provider).optimize(waypoints([0, 8, 2, 5, 10]), departure: .now)

        // k = 3 Zwischenstopps → k² + k Etappen, ohne Start → Ziel und ohne Rückwege zum Start.
        #expect(provider.calls.count == 12)
        #expect(Set(provider.calls.map { [$0.origin, $0.destination] }).count == 12)
        #expect(!provider.calls.contains { $0.destination == point(0) || $0.origin == point(10) })
    }

    @Test("Nur mit zwei bis sechs Zwischenstopps möglich")
    func limits() {
        #expect(!RouteOptimizer.canOptimize(stopCount: 3))
        #expect(RouteOptimizer.canOptimize(stopCount: 4))
        #expect(RouteOptimizer.canOptimize(stopCount: 8))
        #expect(!RouteOptimizer.canOptimize(stopCount: 9))
    }

    @Test("Permutationen sind vollständig und eindeutig")
    func permutations() {
        var all: [[Int]] = []
        RouteOptimizer.permutations(of: [1, 2, 3, 4]) { all.append($0) }
        #expect(all.count == 24)
        #expect(Set(all).count == 24)
    }
}

// MARK: - Duplizieren, Rückfahrt, Vorlagen

@Suite("Trips kopieren")
@MainActor
struct TripCopyTests {
    private let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Trip.self, FavoritePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func makeTrip() -> Trip {
        let trip = Trip(name: "Ausflug", planningMode: .arrival, referenceDate: .now.addingTimeInterval(3600), bufferMinutes: 10)
        trip.remindsBeforeDeparture = true
        context.insert(trip)
        trip.addStop(Stop(name: "Berlin", latitude: 52.52, longitude: 13.4))
        trip.addStop(Stop(name: "München", latitude: 48.1, longitude: 11.6))
        trip.addStop(Stop(name: "Leipzig", latitude: 51.3, longitude: 12.4, stayDuration: 1800))
        return trip
    }

    @Test("Kopie übernimmt Stopps, Aufenthalte und Einstellungen")
    func duplicates() {
        let trip = makeTrip()
        let copy = trip.duplicate(named: "Kopie", in: context)

        #expect(copy.name == "Kopie")
        #expect(copy.sortedStops.map(\.name) == ["Berlin", "Leipzig", "München"])
        #expect(copy.sortedStops.map(\.stayDuration) == [0, 1800, 0])
        #expect(copy.planningMode == .arrival)
        #expect(copy.bufferMinutes == 10)
        #expect(copy.referenceDate == trip.referenceDate)
        #expect(copy.remindsBeforeDeparture)
        #expect(copy.uuid != trip.uuid)
        #expect(!copy.isTemplate)
        // Eigene Stopps, nicht dieselben Objekte.
        #expect(!copy.stops.contains { stop in trip.stops.contains { $0 === stop } })
    }

    @Test("Rückfahrt dreht die Stopps um")
    func reverses() {
        let copy = makeTrip().duplicate(named: "Zurück", reversed: true, in: context)
        #expect(copy.sortedStops.map(\.name) == ["München", "Leipzig", "Berlin"])
        #expect(copy.sortedStops.map(\.stayDuration) == [0, 1800, 0])
    }

    @Test("Vorlagen erinnern nicht und behalten ihre Uhrzeit")
    func templates() {
        let trip = makeTrip()
        let template = trip.duplicate(named: "Vorlage", asTemplate: true, in: context)
        #expect(template.isTemplate)
        #expect(!template.remindsBeforeDeparture)
        #expect(template.referenceDate == trip.referenceDate)
    }

    @Test("Eine Kopie eines vergangenen Trips liegt in der Zukunft, zur selben Uhrzeit")
    func movesPastDatesToFuture() {
        let trip = makeTrip()
        trip.referenceDate = .now.addingTimeInterval(-3 * 86_400)
        let copy = trip.duplicate(named: "Wieder", in: context)

        let calendar = Calendar.current
        #expect(copy.referenceDate > .now)
        #expect(copy.referenceDate.timeIntervalSinceNow <= 86_400)
        #expect(calendar.component(.hour, from: copy.referenceDate) == calendar.component(.hour, from: trip.referenceDate))
        #expect(calendar.component(.minute, from: copy.referenceDate) == calendar.component(.minute, from: trip.referenceDate))
    }

    @Test("Neu sortieren übernimmt die Reihenfolge des Optimierers")
    func reorders() {
        let trip = makeTrip()
        trip.addStop(Stop(name: "Nürnberg", latitude: 49.45, longitude: 11.08))
        // Berlin, Leipzig, Nürnberg, München → Berlin, Nürnberg, Leipzig, München
        trip.reorderStops([0, 2, 1, 3])
        #expect(trip.sortedStops.map(\.name) == ["Berlin", "Nürnberg", "Leipzig", "München"])

        // Ungültige Reihenfolgen werden ignoriert.
        trip.reorderStops([0, 0, 1, 3])
        #expect(trip.sortedStops.map(\.name) == ["Berlin", "Nürnberg", "Leipzig", "München"])
    }
}

// MARK: - Teilen

@Suite("Teilen")
struct TripSharingTests {
    private let locale = Locale(identifier: "de_DE")
    private let timeZone = TimeZone(identifier: "Europe/Berlin")!

    private func date(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: hour, minute: minute))!
    }

    @Test("Ankunftsnachricht für unterwegs")
    func arrivalMessage() {
        let text = TripSharing.arrivalMessage(destination: "München", arrival: date(14, 32), locale: locale, timeZone: timeZone)
        #expect(text == "Ich bin voraussichtlich um 14:32 in München.")
    }

    @Test("Ohne Zeitplan: Stopps und Kartenlink")
    func textWithoutSchedule() {
        let text = TripSharing.text(name: "Ausflug", waypoints: waypoints([0, 5, 10]), schedule: nil, locale: locale, timeZone: timeZone)
        let lines = text.components(separatedBy: "\n")
        #expect(lines[0] == "Ausflug")
        #expect(lines[1] == "P0 → P1 → P2")
        #expect(lines.last?.hasPrefix("https://maps.apple.com/?daddr=50.0,10.0") == true)
    }

    @Test("Mit Zeitplan: Zeiten je Stopp")
    func textWithSchedule() async throws {
        var stops = waypoints([0, 60, 150])
        stops[1].stayDuration = 30 * 60
        let schedule = try await ScheduleCalculator(provider: linearProvider()).forward(stops, departure: date(8))
        let text = TripSharing.text(name: "", waypoints: stops, schedule: schedule, locale: locale, timeZone: timeZone)

        #expect(text.contains("Roadtrip"))
        #expect(text.contains("8:00  ab P0"))
        #expect(text.contains("9:00  P1 (bis 9:30)"))
        #expect(text.contains("11:00  an P2"))
    }
}

// MARK: - Export und Import

@Suite("Export und Import")
@MainActor
struct TripArchiveTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(for: Trip.self, FavoritePlace.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    private func makeTrips(in context: ModelContext) -> [Trip] {
        // Auf ganze Sekunden, weil ISO 8601 keine Sekundenbruchteile speichert.
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let trip = Trip(name: "Ausflug", planningMode: .arrival, referenceDate: date, bufferMinutes: 10)
        trip.remindsBeforeDeparture = true
        context.insert(trip)
        trip.addStop(Stop(name: "Berlin", subtitle: "Hauptstadt", latitude: 52.52, longitude: 13.4))
        trip.addStop(Stop(name: "München", latitude: 48.1, longitude: 11.6))
        trip.addStop(Stop(name: "Leipzig", latitude: 51.3, longitude: 12.4, stayDuration: 1800))

        let template = Trip(name: "Pendeln", referenceDate: date)
        template.isTemplate = true
        context.insert(template)
        template.addStop(Stop(name: "Zuhause", latitude: 50, longitude: 8))
        template.addStop(Stop(name: "Büro", latitude: 50.1, longitude: 8.1))
        for item in [trip, template] { item.createdAt = date }
        return [trip, template]
    }

    private func makeFavorites(in context: ModelContext) -> [FavoritePlace] {
        let favorites = [
            FavoritePlace(name: "Büro", subtitle: "Frankfurt", latitude: 50.1, longitude: 8.68),
            FavoritePlace(name: "Zuhause", latitude: 50.0, longitude: 8.0),
        ]
        for favorite in favorites {
            favorite.createdAt = Date(timeIntervalSince1970: 1_800_000_000)
            context.insert(favorite)
        }
        return favorites
    }

    @Test("Trips, Vorlagen und Favoriten überstehen Export und Import unverändert")
    func roundTrip() throws {
        let source = try makeContext()
        let archive = TripArchive(trips: makeTrips(in: source), favorites: makeFavorites(in: source),
                                  exportedAt: Date(timeIntervalSince1970: 1_800_000_000))

        let target = try makeContext()
        let result = try TripArchive.decode(archive.encoded()).insert(into: target)
        let inserted = result.trips
        let favorites = try target.fetch(FetchDescriptor<FavoritePlace>(sortBy: [SortDescriptor(\.name)]))

        #expect(inserted.count == 2)
        #expect(result.favoriteCount == 2)
        #expect(TripArchive(trips: inserted, favorites: favorites, exportedAt: archive.exportedAt) == archive)
        let trip = try #require(inserted.first { !$0.isTemplate })
        #expect(trip.sortedStops.map(\.name) == ["Berlin", "Leipzig", "München"])
        #expect(trip.sortedStops.map(\.stayDuration) == [0, 1800, 0])
        #expect(trip.planningMode == .arrival)
        #expect(trip.remindsBeforeDeparture)
        #expect(inserted.contains { $0.isTemplate && $0.name == "Pendeln" })
    }

    @Test("Bereits vorhandene Trips und Favoriten werden beim Import übersprungen")
    func skipsExisting() throws {
        let context = try makeContext()
        let archive = TripArchive(trips: makeTrips(in: context), favorites: makeFavorites(in: context))

        let result = try archive.insert(into: context)
        #expect(result.trips.isEmpty)
        #expect(result.favoriteCount == 0)
        #expect(try context.fetchCount(FetchDescriptor<Trip>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<FavoritePlace>()) == 2)
    }

    @Test("Ältere Dateien ohne Favoriten lassen sich weiter lesen")
    func readsFilesWithoutFavorites() throws {
        let json = #"{"exportedAt":"2027-01-15T08:00:00Z","formatVersion":1,"trips":[]}"#
        let archive = try TripArchive.decode(Data(json.utf8))
        #expect(archive.favorites.isEmpty)
    }

    @Test("Dateien aus einer neueren Formatversion werden abgelehnt")
    func rejectsNewerFormat() throws {
        var archive = TripArchive(exportedAt: .now, trips: [])
        archive.formatVersion = TripArchive.currentFormatVersion + 1
        let data = try archive.encoded()
        #expect(throws: TripArchive.ImportError.self) { try TripArchive.decode(data) }
    }
}
