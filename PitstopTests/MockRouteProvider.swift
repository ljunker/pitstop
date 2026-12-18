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
    enum Entry: Equatable {
        case announcement(String)
        case remark(String)
    }

    private(set) var texts: [String] = []
    private(set) var prefetches: [[String]] = []

    private(set) var urgencies: [AnnouncementUrgency] = []
    /// Angenommene Bemerkungen.
    private(set) var remarks: [String] = []
    /// Ansagen und Bemerkungen in der Reihenfolge ihres Eingangs.
    private(set) var log: [Entry] = []
    private(set) var remarkPrefetches: [(texts: [String], reserved: String?)] = []
    /// Simuliert, ob Bemerkungen gerade spielbar sind (Cache-Treffer, Neural-Stimme bereit).
    var acceptsRemarks = true
    /// Abgelehnte Zustellversuche.
    private(set) var rejectedRemarks: [String] = []

    func announce(_ text: String, urgency: AnnouncementUrgency) {
        texts.append(text)
        urgencies.append(urgency)
        log.append(.announcement(text))
    }

    func prefetch(_ texts: [String]) {
        prefetches.append(texts)
    }

    @discardableResult
    func remark(_ text: String) -> Bool {
        guard acceptsRemarks else {
            rejectedRemarks.append(text)
            return false
        }
        remarks.append(text)
        log.append(.remark(text))
        return true
    }

    func prefetchRemarks(_ texts: [String], reserved: String?) {
        remarkPrefetches.append((texts, reserved))
    }
}
