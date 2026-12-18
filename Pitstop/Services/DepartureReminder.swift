import BackgroundTasks
import Foundation
import SwiftData
import UserNotifications

/// Erinnert per Mitteilung rechtzeitig vor der geplanten Abfahrt eines Trips.
///
/// Die Mitteilung wird geplant, sobald ein Zeitplan vorliegt. Bei Rückwärtsplanung hängt die
/// Abfahrt vom Verkehr ab; deshalb rechnet eine Hintergrundaktualisierung die Abfahrt für Trips
/// der nächsten 24 Stunden neu und verschiebt die Mitteilung bei Bedarf.
final class DepartureReminder: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DepartureReminder()
    static let refreshTaskIdentifier = "de.kryptikk.Pitstop.departureRefresh"

    /// Zeitraum vor der Ankunft, in dem die Hintergrundaktualisierung Trips neu berechnet.
    private let refreshHorizon: TimeInterval = 24 * 3600

    private var center: UNUserNotificationCenter { .current() }

    /// Beim App-Start aufrufen, damit Erinnerungen auch im Vordergrund als Banner erscheinen.
    func activate() {
        center.delegate = self
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Plant die Erinnerung für einen Trip neu oder entfernt sie, wenn sie nicht (mehr) gebraucht wird.
    func update(for trip: Trip, departure: Date?) async {
        cancel(for: trip)
        guard trip.remindsBeforeDeparture, !trip.isTemplate, let departure, departure > .now else { return }

        let lead = TimeInterval(AppSettings.shared.reminderLeadMinutes * 60)
        let content = Self.content(for: trip, departure: departure, lead: lead)
        // Liegt der Erinnerungszeitpunkt schon zurück, die Abfahrt aber noch nicht: sofort erinnern.
        let delay = max(departure.addingTimeInterval(-lead).timeIntervalSinceNow, 1)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: Self.identifier(for: trip), content: content, trigger: trigger))
        scheduleRefresh()
    }

    func cancel(for trip: Trip) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier(for: trip)])
    }

    /// Geplante Abfahrt; bei Rückwärtsplanung mit aktuellem Verkehr berechnet.
    func plannedDeparture(for trip: Trip, provider: any TravelTimeProvider = MapKitTravelTimeProvider.shared) async throws -> Date? {
        switch trip.planningMode {
        case .departure:
            return trip.referenceDate
        case .arrival:
            guard trip.stops.count >= 2 else { return nil }
            return try await ScheduleCalculator(provider: provider).schedule(for: trip.planRequest).startDeparture
        }
    }

    // MARK: - Hintergrund

    /// Rechnet anstehende Trips mit Erinnerung neu. Läuft als Hintergrundaktualisierung.
    func refreshUpcomingTrips() async {
        let now = Date.now
        for trip in remindedTrips() where trip.planningMode == .arrival
            && trip.referenceDate > now && trip.referenceDate.timeIntervalSince(now) < refreshHorizon {
            // Schlägt die Berechnung fehl (z. B. ohne Netz), bleibt die bisherige Erinnerung bestehen.
            guard let departure = try? await plannedDeparture(for: trip) else { continue }
            await update(for: trip, departure: departure)
        }
        scheduleRefresh()
    }

    /// Meldet die nächste Hintergrundaktualisierung an, solange ein Trip im Ankunftsmodus ansteht.
    func scheduleRefresh() {
        let now = Date.now
        let upcoming = remindedTrips()
            .filter { $0.planningMode == .arrival && $0.referenceDate > now }
            .map(\.referenceDate)
            .min()
        guard let upcoming else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        // Frühestens 15 Minuten nach jetzt, sonst sobald der Trip in den Aktualisierungszeitraum rückt.
        request.earliestBeginDate = max(now.addingTimeInterval(15 * 60), upcoming.addingTimeInterval(-refreshHorizon))
        try? BGTaskScheduler.shared.submit(request)
    }

    private func remindedTrips() -> [Trip] {
        let context = AppStore.container.mainContext
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.remindsBeforeDeparture && !$0.isTemplate })
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: - Mitteilung

    private static func identifier(for trip: Trip) -> String {
        "departure-\(trip.uuid.uuidString)"
    }

    private static func content(for trip: Trip, departure: Date, lead: TimeInterval) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let destination = trip.sortedStops.last?.name ?? "dein Ziel"
        let departureTime = departure.formatted(date: .omitted, time: .shortened)
        content.title = trip.name.isEmpty ? "Zeit zum Losfahren" : trip.name
        switch trip.planningMode {
        case .departure:
            content.body = "Abfahrt nach \(destination) um \(departureTime)."
        case .arrival:
            let arrivalTime = trip.referenceDate.formatted(date: .omitted, time: .shortened)
            content.body = "Fahr um \(departureTime) los, um \(arrivalTime) in \(destination) zu sein."
        }
        if lead > 0 {
            content.subtitle = "Abfahrt in \(DurationFormatting.string(from: lead))"
        }
        content.sound = .default
        content.userInfo = ["tripID": trip.uuid.uuidString]
        return content
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
