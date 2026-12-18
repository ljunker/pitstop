import Foundation
import Observation

/// Was bei der Routenberechnung gemieden werden soll. Gilt für Zeitplan und Live-Navigation.
nonisolated struct RoutePreferences: Hashable, Sendable {
    var avoidTolls = false
    var avoidHighways = false
}

/// Umgang mit schnelleren Routen während der Fahrt.
nonisolated enum FasterRoutePolicy: String, CaseIterable, Identifiable, Sendable {
    case off
    case threeMinutes
    case fiveMinutes
    case tenMinutes
    /// Ab 3 Minuten ohne Rückfrage übernehmen.
    case automatic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Aus"
        case .threeMinutes: "Ab 3 min Ersparnis"
        case .fiveMinutes: "Ab 5 min Ersparnis"
        case .tenMinutes: "Ab 10 min Ersparnis"
        case .automatic: "Automatisch übernehmen"
        }
    }

    var minimumSaving: TimeInterval {
        switch self {
        case .off, .threeMinutes, .automatic: 3 * 60
        case .fiveMinutes: 5 * 60
        case .tenMinutes: 10 * 60
        }
    }
}

/// Wie Ansagen mit anderer Audiowiedergabe (Musik, Podcasts) umgehen.
nonisolated enum AudioMixMode: String, CaseIterable, Identifiable, Sendable {
    /// Andere Wiedergabe wird während der Ansage leiser.
    case duck
    /// Andere Wiedergabe pausiert während der Ansage.
    case interrupt

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duck: "Leiser stellen"
        case .interrupt: "Unterbrechen"
        }
    }
}

/// Einstellungen der App, gespeichert in `UserDefaults`.
///
/// Die Navigationslogik liest sie nicht selbst: `NavigationSession` überträgt die Werte beim
/// Start einer Fahrt ins Modell, und `Trip.planRequest` übernimmt die Routenvorlieben.
/// So bleiben Modell und Rechner ohne `UserDefaults` testbar.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    // MARK: Navigation
    var avoidTolls: Bool { didSet { defaults.set(avoidTolls, forKey: Key.avoidTolls) } }
    var avoidHighways: Bool { didSet { defaults.set(avoidHighways, forKey: Key.avoidHighways) } }
    var voiceEnabled: Bool { didSet { defaults.set(voiceEnabled, forKey: Key.voiceEnabled) } }
    var audioMixMode: AudioMixMode { didSet { defaults.set(audioMixMode.rawValue, forKey: Key.audioMixMode) } }
    /// Natürliche Neural-Stimme verwenden, sofern geladen. Sonst spricht die Systemstimme.
    var prefersNeuralVoice: Bool { didSet { defaults.set(prefersNeuralVoice, forKey: Key.prefersNeuralVoice) } }
    var neuralVoice: NeuralVoice { didSet { defaults.set(neuralVoice.rawValue, forKey: Key.neuralVoice) } }
    var fasterRoutePolicy: FasterRoutePolicy { didSet { defaults.set(fasterRoutePolicy.rawValue, forKey: Key.fasterRoutePolicy) } }
    /// „Bissiger Beifahrer“: gelegentliche freche Bemerkungen nach Ansagen.
    var backseatDriverEnabled: Bool { didSet { defaults.set(backseatDriverEnabled, forKey: Key.backseatDriverEnabled) } }

    // MARK: Planung
    var defaultPlanningMode: PlanningMode { didSet { defaults.set(defaultPlanningMode.rawValue, forKey: Key.defaultPlanningMode) } }
    var defaultBufferMinutes: Int { didSet { defaults.set(defaultBufferMinutes, forKey: Key.defaultBufferMinutes) } }
    var defaultStayMinutes: Int { didSet { defaults.set(defaultStayMinutes, forKey: Key.defaultStayMinutes) } }
    /// So viele Minuten vor der Abfahrt erinnert die Abfahrtserinnerung.
    var reminderLeadMinutes: Int { didSet { defaults.set(reminderLeadMinutes, forKey: Key.reminderLeadMinutes) } }

    // MARK: Karte
    var showsTraffic: Bool { didSet { defaults.set(showsTraffic, forKey: Key.showsTraffic) } }
    var showsRealisticElevation: Bool { didSet { defaults.set(showsRealisticElevation, forKey: Key.showsRealisticElevation) } }

    // MARK: Entwicklung
    /// Abstand der Verkehrs-Refreshs während der Fahrt in Sekunden.
    var refreshInterval: TimeInterval { didSet { defaults.set(refreshInterval, forKey: Key.refreshInterval) } }
    /// Mindestabstand zwischen zwei Neuberechnungen in Sekunden.
    var rerouteSpacing: TimeInterval { didSet { defaults.set(rerouteSpacing, forKey: Key.rerouteSpacing) } }
    /// Beifahrer kommentiert jedes Ereignis ohne Mindestabstand. Wirkt nur in Debug-Builds.
    var backseatDriverChatty: Bool { didSet { defaults.set(backseatDriverChatty, forKey: Key.backseatDriverChatty) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        avoidTolls = defaults.bool(forKey: Key.avoidTolls)
        avoidHighways = defaults.bool(forKey: Key.avoidHighways)
        voiceEnabled = defaults.object(forKey: Key.voiceEnabled) as? Bool ?? true
        audioMixMode = defaults.string(forKey: Key.audioMixMode).flatMap(AudioMixMode.init) ?? .duck
        prefersNeuralVoice = defaults.object(forKey: Key.prefersNeuralVoice) as? Bool ?? true
        neuralVoice = defaults.string(forKey: Key.neuralVoice).flatMap(NeuralVoice.init) ?? .martin
        fasterRoutePolicy = defaults.string(forKey: Key.fasterRoutePolicy).flatMap(FasterRoutePolicy.init) ?? .threeMinutes
        backseatDriverEnabled = defaults.bool(forKey: Key.backseatDriverEnabled)
        defaultPlanningMode = defaults.string(forKey: Key.defaultPlanningMode).flatMap(PlanningMode.init) ?? .departure
        defaultBufferMinutes = defaults.object(forKey: Key.defaultBufferMinutes) as? Int ?? 0
        defaultStayMinutes = defaults.object(forKey: Key.defaultStayMinutes) as? Int ?? 0
        reminderLeadMinutes = defaults.object(forKey: Key.reminderLeadMinutes) as? Int ?? 15
        showsTraffic = defaults.object(forKey: Key.showsTraffic) as? Bool ?? true
        showsRealisticElevation = defaults.object(forKey: Key.showsRealisticElevation) as? Bool ?? true
        refreshInterval = defaults.object(forKey: Key.refreshInterval) as? TimeInterval ?? 120
        rerouteSpacing = defaults.object(forKey: Key.rerouteSpacing) as? TimeInterval ?? 20
        backseatDriverChatty = defaults.bool(forKey: Key.backseatDriverChatty)
    }

    var routePreferences: RoutePreferences {
        RoutePreferences(avoidTolls: avoidTolls, avoidHighways: avoidHighways)
    }

    private enum Key {
        static let avoidTolls = "avoidTolls"
        static let avoidHighways = "avoidHighways"
        static let voiceEnabled = "voiceEnabled"
        static let audioMixMode = "audioMixMode"
        static let prefersNeuralVoice = "prefersNeuralVoice"
        static let neuralVoice = "neuralVoice"
        static let fasterRoutePolicy = "fasterRoutePolicy"
        static let backseatDriverEnabled = "backseatDriverEnabled"
        static let backseatDriverChatty = "backseatDriverChatty"
        static let defaultPlanningMode = "defaultPlanningMode"
        static let defaultBufferMinutes = "defaultBufferMinutes"
        static let defaultStayMinutes = "defaultStayMinutes"
        static let reminderLeadMinutes = "reminderLeadMinutes"
        static let showsTraffic = "showsTraffic"
        static let showsRealisticElevation = "showsRealisticElevation"
        static let refreshInterval = "refreshInterval"
        static let rerouteSpacing = "rerouteSpacing"
    }
}
