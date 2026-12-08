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
}

#Preview {
    NavigationStack {
        DeveloperSettingsView()
    }
}
#endif
