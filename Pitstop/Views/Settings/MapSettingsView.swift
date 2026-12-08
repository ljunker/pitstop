import SwiftUI

struct MapSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Toggle("Verkehr anzeigen", isOn: $settings.showsTraffic)
                Toggle("3D-Gelände", isOn: $settings.showsRealisticElevation)
            } footer: {
                Text("Gilt für alle Karten, auch in CarPlay.")
            }
        }
        .navigationTitle("Karte")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        MapSettingsView()
    }
}
