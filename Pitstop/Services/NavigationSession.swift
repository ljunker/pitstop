import AVFoundation
import Observation
import os

/// Die laufende Live-Navigation, geteilt zwischen iPhone und CarPlay.
///
/// Beide Oberflächen zeigen denselben `LiveNavigationViewModel`: Eine Fahrt, die im Auto
/// gestartet wird, erscheint auch auf dem iPhone und umgekehrt. Standort und Sprachansagen
/// gehören zur Session, damit sie unabhängig davon laufen, welche Oberfläche gerade sichtbar ist.
@Observable
final class NavigationSession {
    static let shared = NavigationSession()
    private static let log = Logger(subsystem: "de.kryptikk.Pitstop", category: "NavigationSession")

    private(set) var navigation: LiveNavigationViewModel?
    let location = LocationService()
    let voice = VoiceGuidance()
    /// Lebt so lange wie die App, damit sich Sätze nicht bei jeder Fahrt wiederholen.
    let backseatDriver = BackseatDriver()

    var isActive: Bool { navigation != nil }

    func start(tripName: String, request: PlanRequest, schedule: TripSchedule?, startIndex: Int) {
        finish(cancelling: false)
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
        prepareNeuralVoice(settings)
        applyBackseatDriver(settings, to: navigation)
    }

    /// Ohne aktivierten Modus bekommt die Navigation keinen Beifahrer und verhält sich wie bisher.
    private func applyBackseatDriver(_ settings: AppSettings, to navigation: LiveNavigationViewModel) {
        // Erst nach `isMuted`, sonst meldete schon die Übernahme der Einstellung ein Aufheben.
        guard settings.backseatDriverEnabled else {
            voice.onUnmute = nil
            return
        }
        #if DEBUG
        backseatDriver.tuning = settings.backseatDriverChatty ? .chatty : .standard
        #else
        backseatDriver.tuning = .standard
        #endif
        backseatDriver.startTrip()
        navigation.backseatDriver = backseatDriver
        voice.onUnmute = { [weak navigation] in navigation?.handleUnmute() }
    }

    /// Lädt die Neural-Stimme im Hintergrund, falls gewünscht, installiert und die Gerätesprache
    /// Deutsch ist (MapKit liefert Anweisungen in der Gerätesprache). Ansagen warten nicht darauf.
    private func prepareNeuralVoice(_ settings: AppSettings) {
        let neural = settings.neuralVoice
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        guard settings.prefersNeuralVoice else {
            Self.log.debug("Neural-Stimme aus: in den Einstellungen deaktiviert")
            return
        }
        guard language.hasPrefix("de") else {
            Self.log.debug("Neural-Stimme aus: Gerätesprache \(language, privacy: .public) ist nicht Deutsch")
            return
        }
        guard let directory = NeuralVoiceStore.shared.installedDirectory(for: neural) else {
            Self.log.debug("Neural-Stimme aus: \(neural.rawValue, privacy: .public) ist nicht installiert")
            return
        }
        Task { await voice.prepare(voice: neural, directory: directory) }
    }

    func end() {
        finish(cancelling: true)
    }

    /// - Parameter cancelling: Die Fahrt endet auf Wunsch, nicht durch den Start einer neuen.
    private func finish(cancelling: Bool) {
        guard let navigation else { return }
        location.onFix = nil
        location.stop()
        if navigation.backseatDriver != nil {
            // Vor `release()`: Eine angenommene Bemerkung spielt danach noch zu Ende.
            if cancelling { navigation.handleCancellation() }
            backseatDriver.finishTrip()
        }
        voice.onUnmute = nil
        voice.release()
        self.navigation = nil
    }
}

extension LiveNavigationViewModel: Identifiable {}
