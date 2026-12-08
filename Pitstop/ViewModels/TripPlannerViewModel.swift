import Foundation
import Observation

/// Berechnet und hält den Zeitplan eines Trips samt Lade- und Fehlerzustand.
@Observable
final class TripPlannerViewModel {
    private(set) var schedule: TripSchedule?
    private(set) var errorMessage: String?
    private(set) var isLoading = false
    /// Die Eingaben, zu denen `schedule` berechnet wurde.
    private(set) var calculatedRequest: PlanRequest?

    @ObservationIgnored private let calculator: ScheduleCalculator
    @ObservationIgnored private var calculation: Task<Void, Never>?

    init(provider: any TravelTimeProvider = MapKitTravelTimeProvider.shared) {
        calculator = ScheduleCalculator(provider: provider)
    }

    /// `true`, wenn sich Stopps, Zeiten oder Modus seit der letzten Berechnung geändert haben.
    func isOutdated(for request: PlanRequest) -> Bool {
        schedule != nil && calculatedRequest != request
    }

    func calculate(_ request: PlanRequest) {
        // Immer nur eine Berechnung gleichzeitig, damit Anfragen nacheinander laufen.
        calculation?.cancel()
        isLoading = true
        errorMessage = nil

        calculation = Task {
            do {
                let result = try await calculator.schedule(for: request)
                try Task.checkCancellation()
                schedule = result
                calculatedRequest = request
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            isLoading = false
        }
    }
}

extension Trip {
    /// Übersetzt das SwiftData-Modell in die Eingaben der Zeitplan-Berechnung.
    var planRequest: PlanRequest {
        PlanRequest(
            waypoints: sortedStops.map {
                Waypoint(
                    name: $0.name,
                    coordinate: Coordinate(latitude: $0.latitude, longitude: $0.longitude),
                    stayDuration: $0.stayDuration
                )
            },
            mode: planningMode,
            referenceDate: referenceDate,
            buffer: planningMode == .arrival ? TimeInterval(bufferMinutes * 60) : 0,
            // Teil der Eingaben, damit geänderte Vorlieben den Zeitplan als veraltet markieren.
            preferences: AppSettings.shared.routePreferences
        )
    }
}
