import SwiftUI

struct NavigationSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Toggle("Maut meiden", isOn: $settings.avoidTolls)
                Toggle("Autobahnen meiden", isOn: $settings.avoidHighways)
            } header: {
                Text("Route")
            } footer: {
                Text("Gilt für Zeitpläne und die Live-Navigation, auch in CarPlay. Berechnete Zeitpläne werden danach als veraltet markiert.")
            }

            Section {
                Toggle("Sprachansagen", isOn: $settings.voiceEnabled)
                Picker("Andere Wiedergabe", selection: $settings.audioMixMode) {
                    ForEach(AudioMixMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .disabled(!settings.voiceEnabled)
            } header: {
                Text("Ansagen")
            } footer: {
                Text("Legt fest, ob Musik und Podcasts während einer Ansage leiser werden oder pausieren. Während der Fahrt lassen sich Ansagen jederzeit stumm schalten.")
            }

            Section {
                Picker("Schnellere Route", selection: $settings.fasterRoutePolicy) {
                    ForEach(FasterRoutePolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            } footer: {
                Text("Pitstop prüft unterwegs regelmäßig den Verkehr. Eine Alternative muss außerdem mindestens 10 % der Restfahrzeit sparen. Änderungen gelten ab der nächsten Fahrt.")
            }
        }
        .navigationTitle("Navigation")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        NavigationSettingsView()
    }
}
