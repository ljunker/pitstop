import Observation

/// Die laufende Live-Navigation, geteilt zwischen iPhone und CarPlay.
///
/// Beide Oberflächen zeigen denselben `LiveNavigationViewModel`: Eine Fahrt, die im Auto
/// gestartet wird, erscheint auch auf dem iPhone und umgekehrt. Standort und Sprachansagen
/// gehören zur Session, damit sie unabhängig davon laufen, welche Oberfläche gerade sichtbar ist.
@Observable
final class NavigationSession {
    static let shared = NavigationSession()

    private(set) var navigation: LiveNavigationViewModel?
    let location = LocationService()
    let voice = VoiceGuidance()

    var isActive: Bool { navigation != nil }

    func start(tripName: String, request: PlanRequest, schedule: TripSchedule?, startIndex: Int) {
        end()
        let navigation = LiveNavigationViewModel(request: request, schedule: schedule, startIndex: startIndex)
        apply(AppSettings.shared, to: navigation)
        navigation.announcer = voice
        self.navigation = navigation
        location.onFix = { fix in
            Task { await navigation.handle(fix) }
        }
        location.start()
        // Eine bereits bekannte Position sofort nutzen, statt auf den nächsten Fix zu warten.
        if let fix = location.latestFix {
            Task { await navigation.handle(fix) }
        }
    }

    /// Überträgt die Einstellungen beim Start; Änderungen während der Fahrt gelten ab der nächsten.
    private func apply(_ settings: AppSettings, to navigation: LiveNavigationViewModel) {
        navigation.offersFasterRoutes = settings.fasterRoutePolicy != .off
        navigation.acceptsFasterRoutesAutomatically = settings.fasterRoutePolicy == .automatic
        navigation.minimumTimeSaving = settings.fasterRoutePolicy.minimumSaving
        navigation.refreshInterval = settings.refreshInterval
        navigation.rerouteSpacing = settings.rerouteSpacing
        voice.isMuted = !settings.voiceEnabled
        voice.mixMode = settings.audioMixMode
    }

    func end() {
        guard navigation != nil else { return }
        location.onFix = nil
        location.stop()
        navigation = nil
    }
}

extension LiveNavigationViewModel: Identifiable {}
