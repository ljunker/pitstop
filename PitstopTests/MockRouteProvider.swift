import Foundation
@testable import Pitstop

/// Liefert Routenvorschläge ohne Netzwerk. Die Closure bekommt Start, Ziel und Abfahrt,
/// damit Tests unterwegs andere Verkehrslagen simulieren können.
final class MockRouteProvider: RouteProvider, @unchecked Sendable {
    struct Call: Equatable {
        var origin: Coordinate
        var destination: Coordinate
        var departure: Date
        var preferences = RoutePreferences()
    }

    private let lock = NSLock()
    private var recordedCalls: [Call] = []
    private var handler: @Sendable (Coordinate, Coordinate, Date) throws -> [RouteOption]

    init(handler: @escaping @Sendable (Coordinate, Coordinate, Date) throws -> [RouteOption]) {
        self.handler = handler
    }

    var calls: [Call] {
        lock.withLock { recordedCalls }
    }

    /// Ändert die Antworten für alle folgenden Abfragen, z. B. nach einem Stau.
    func respond(with handler: @escaping @Sendable (Coordinate, Coordinate, Date) throws -> [RouteOption]) {
        lock.withLock { self.handler = handler }
    }

    func routes(from origin: Coordinate, to destination: Coordinate, departure: Date, preferences: RoutePreferences) async throws -> [RouteOption] {
        let handler = lock.withLock {
            recordedCalls.append(Call(origin: origin, destination: destination, departure: departure, preferences: preferences))
            return self.handler
        }
        return try handler(origin, destination, departure)
    }
}

/// Nimmt Ansagen auf, statt sie zu sprechen.
final class AnnouncementRecorder: SpeechAnnouncing {
    private(set) var texts: [String] = []
    private(set) var prefetches: [[String]] = []

    private(set) var urgencies: [AnnouncementUrgency] = []

    func announce(_ text: String, urgency: AnnouncementUrgency) {
        texts.append(text)
        urgencies.append(urgency)
    }

    func prefetch(_ texts: [String]) {
        prefetches.append(texts)
    }
}
