import CoreLocation
import Foundation
import Testing
@testable import Pitstop

@Suite("Einstellungen")
struct AppSettingsTests {
    /// Eigene Defaults je Test, damit nichts in die echten Einstellungen schreibt.
    private func makeDefaults() -> UserDefaults {
        let name = "PitstopTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("Ohne gespeicherte Werte gelten die bisherigen Vorgaben")
    func defaultsMatchPreviousBehavior() {
        let settings = AppSettings(defaults: makeDefaults())
        #expect(settings.routePreferences == RoutePreferences())
        #expect(settings.voiceEnabled)
        #expect(settings.audioMixMode == .duck)
        #expect(settings.prefersNeuralVoice)
        #expect(settings.neuralVoice == .martin)
        #expect(settings.fasterRoutePolicy == .threeMinutes)
        #expect(settings.defaultPlanningMode == .departure)
        #expect(settings.defaultBufferMinutes == 0)
        #expect(settings.defaultStayMinutes == 0)
        #expect(settings.reminderLeadMinutes == 15)
        #expect(settings.showsTraffic)
        #expect(settings.showsRealisticElevation)
        #expect(settings.refreshInterval == 120)
        #expect(settings.rerouteSpacing == 20)
        #expect(!settings.backseatDriverEnabled)
        #expect(!settings.backseatDriverChatty)
    }

    @Test("Geänderte Werte überstehen einen Neustart")
    func persistsChanges() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.avoidTolls = true
        settings.voiceEnabled = false
        settings.audioMixMode = .interrupt
        settings.prefersNeuralVoice = false
        settings.neuralVoice = .victoria
        settings.fasterRoutePolicy = .automatic
        settings.defaultPlanningMode = .arrival
        settings.defaultBufferMinutes = 15
        settings.defaultStayMinutes = 30
        settings.reminderLeadMinutes = 30
        settings.showsTraffic = false
        settings.refreshInterval = 60
        settings.backseatDriverEnabled = true
        settings.backseatDriverChatty = true

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.backseatDriverEnabled)
        #expect(reloaded.backseatDriverChatty)
        #expect(reloaded.routePreferences == RoutePreferences(avoidTolls: true, avoidHighways: false))
        #expect(!reloaded.voiceEnabled)
        #expect(reloaded.audioMixMode == .interrupt)
        #expect(!reloaded.prefersNeuralVoice)
        #expect(reloaded.neuralVoice == .victoria)
        #expect(reloaded.fasterRoutePolicy == .automatic)
        #expect(reloaded.defaultPlanningMode == .arrival)
        #expect(reloaded.defaultBufferMinutes == 15)
        #expect(reloaded.defaultStayMinutes == 30)
        #expect(reloaded.reminderLeadMinutes == 30)
        #expect(!reloaded.showsTraffic)
        #expect(reloaded.refreshInterval == 60)
    }

    @Test("Mindestersparnis je Stufe")
    func minimumSavings() {
        #expect(FasterRoutePolicy.threeMinutes.minimumSaving == 3 * 60)
        #expect(FasterRoutePolicy.fiveMinutes.minimumSaving == 5 * 60)
        #expect(FasterRoutePolicy.tenMinutes.minimumSaving == 10 * 60)
        #expect(FasterRoutePolicy.automatic.minimumSaving == 3 * 60)
    }
}

@Suite("Stopps und Zeitplan")
struct StopEditingTests {
    @Test("Ersetzter Stopp behält Reihenfolge und Aufenthalt")
    func replaceKeepsOrderAndStay() {
        let stop = Stop(name: "Alt", subtitle: "Altstadt", latitude: 1, longitude: 2, sortIndex: 3, stayDuration: 900)
        stop.replace(with: SearchedPlace(name: "Neu", subtitle: "Neustadt", coordinate: .init(latitude: 5, longitude: 6)))

        #expect(stop.name == "Neu")
        #expect(stop.subtitle == "Neustadt")
        #expect(stop.latitude == 5)
        #expect(stop.longitude == 6)
        #expect(stop.sortIndex == 3)
        #expect(stop.stayDuration == 900)
    }

    @Test("Zeitplan fragt jede Etappe mit den Routenvorlieben an")
    func calculatorPassesPreferences() async throws {
        let provider = MockTravelTimeProvider { _, _, _ in 600 }
        let preferences = RoutePreferences(avoidTolls: false, avoidHighways: true)
        let waypoints = [
            Waypoint(name: "A", coordinate: Coordinate(latitude: 0, longitude: 0), stayDuration: 0),
            Waypoint(name: "B", coordinate: Coordinate(latitude: 0, longitude: 1), stayDuration: 0),
            Waypoint(name: "C", coordinate: Coordinate(latitude: 0, longitude: 2), stayDuration: 0),
        ]
        _ = try await ScheduleCalculator(provider: provider).schedule(for: PlanRequest(
            waypoints: waypoints, mode: .arrival, referenceDate: .now, preferences: preferences
        ))

        #expect(!provider.calls.isEmpty)
        #expect(provider.calls.allSatisfy { $0.preferences == preferences })
    }
}
