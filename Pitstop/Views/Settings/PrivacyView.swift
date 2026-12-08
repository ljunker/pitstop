import SwiftUI

struct PrivacyView: View {
    var body: some View {
        Form {
            Section {
                Text("Pitstop erhebt keine personenbezogenen Daten. Es gibt kein Konto, kein Tracking und keinen eigenen Server.")
            }
            Section("Auf diesem iPhone") {
                Text("Trips, Stopps, Favoriten und Einstellungen werden ausschließlich lokal gespeichert.")
            }
            Section("Apple Maps") {
                Text("Für Ortssuche, Routen und Karten werden Suchbegriffe und Koordinaten an Apples Kartendienst (MapKit) übermittelt.")
            }
            Section("Standort") {
                Text("Dein Standort wird nur verwendet, um ihn als Startpunkt vorzuschlagen und dich während der Live-Navigation zu führen. Er verlässt das Gerät nur als Teil von Routenanfragen an Apple Maps.")
            }
        }
        .navigationTitle("Datenschutz")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        PrivacyView()
    }
}
