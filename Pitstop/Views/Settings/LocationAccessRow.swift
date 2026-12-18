import CoreLocation
import SwiftUI

/// Aktueller Standortzugriff mit Sprung in die iOS-Einstellungen, wo er sich ändern lässt.
struct LocationAccessRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = CLLocationManager().authorizationStatus

    var body: some View {
        Group {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) { content }
            } else {
                content
            }
        }
        // Nach der Rückkehr aus den iOS-Einstellungen den neuen Stand zeigen.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { status = CLLocationManager().authorizationStatus }
        }
    }

    private var content: some View {
        LabeledContent {
            Text(statusText)
                .foregroundStyle(status == .denied || status == .restricted ? .red : .secondary)
        } label: {
            // Explizit `Color.primary`: Im Link würde `.primary` zur Akzentfarbe.
            Label {
                Text("Standortzugriff")
                    .foregroundStyle(Color.primary)
            } icon: {
                Image(systemName: "location")
            }
        }
    }

    private var statusText: String {
        switch status {
        case .notDetermined: "Noch nicht gefragt"
        case .restricted: "Eingeschränkt"
        case .denied: "Abgelehnt"
        case .authorizedAlways: "Immer"
        case .authorizedWhenInUse: "Beim Verwenden"
        @unknown default: "Unbekannt"
        }
    }
}
