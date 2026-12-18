#if DEBUG
import SwiftUI

/// Werkzeuge zum Testen; nur in Debug-Builds erreichbar.
struct DeveloperSettingsView: View {
    @Bindable private var settings = AppSettings.shared
    private var carPlay: CarPlayConnection { .shared }
    @State private var cacheMessage: String?

    var body: some View {
        Form {
            Section("CarPlay") {
                LabeledContent("Verbindung", value: carPlay.isConnected ? "Verbunden" : "Nicht verbunden")
            }

            Section {
                Stepper(value: $settings.refreshInterval, in: 30...600, step: 30) {
                    LabeledContent("Verkehrs-Refresh", value: "\(Int(settings.refreshInterval)) s")
                }
                Stepper(value: $settings.rerouteSpacing, in: 5...120, step: 5) {
                    LabeledContent("Abstand Neuberechnung", value: "\(Int(settings.rerouteSpacing)) s")
                }
                Button("Standardwerte") {
                    settings.refreshInterval = 120
                    settings.rerouteSpacing = 20
                }
            } header: {
                Text("Navigation")
            } footer: {
                Text("Gilt ab der nächsten Fahrt. Zu kurze Abstände führen schnell zur Drosselung durch Apple Maps.")
            }

            backseatDriverSection

            Section {
                Button("Fahrzeit-Cache leeren", systemImage: "arrow.counterclockwise") {
                    Task {
                        let count = await MapKitTravelTimeProvider.shared.clearCache()
                        cacheMessage = count == 1 ? "1 Eintrag verworfen" : "\(count) Einträge verworfen"
                    }
                }
            } footer: {
                if let cacheMessage {
                    Text(cacheMessage)
                }
            }
        }
        .navigationTitle("Entwicklung")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Bissiger Beifahrer

    private var statistics: BackseatDriver.Statistics { NavigationSession.shared.backseatDriver.statistics }

    private var backseatDriverSection: some View {
        Section {
            Toggle("Immer kommentieren", isOn: $settings.backseatDriverChatty)
            LabeledContent("Zugestellt", value: "\(statistics.delivered)")
            LabeledContent("Abgelaufen", value: "\(statistics.expired)")
            ForEach(BackseatDriver.DropReason.allCases, id: \.self) { reason in
                LabeledContent("Verworfen: \(reason.title)", value: "\(statistics.dropped(reason))")
            }
            DisclosureGroup("Je Kategorie") {
                ForEach(RemarkCategory.allCases.filter { statistics.categories[$0] != nil }, id: \.self) { category in
                    if let stats = statistics.categories[category] {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.title)
                            Text("zugestellt \(stats.delivered), abgelaufen \(stats.expired), verworfen \(stats.droppedTotal), Manöver zu nah \(stats.gateClosed)×, nicht im Cache \(stats.notReady)×")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Bissiger Beifahrer")
        } footer: {
            Text("„Immer kommentieren“ hebt Zufall und Mindestabstand auf, gilt ab der nächsten Fahrt und braucht den aktivierten Modus. Sicherheitsabstand zum Manöver und Cache-Pflicht bleiben. Die Statistik zeigt die laufende bzw. letzte Fahrt.")
        }
    }
}

#Preview {
    NavigationStack {
        DeveloperSettingsView()
    }
}
#endif
