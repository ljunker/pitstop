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
            Section("Natürliche Stimme") {
                Text("Nur wenn du eine natürliche Stimme lädst, verbindet sich Pitstop mit Hugging Face (huggingface.co), um die Modelldateien herunterzuladen. Die Ansagen selbst werden vollständig auf dem iPhone erzeugt; keine Texte verlassen das Gerät.")
            }
            Section("Danksagung") {
                Text("Die natürlichen Stimmen basieren auf Kokoro-82M von hexgrad und den deutschen Fine-Tunes Martin und Victoria von kikiri-tts in der Core-ML-Fassung von aufklarer. Laut Modellbeschreibung wurden sie mit synthetischen, TTS-generierten Sprachdaten trainiert. Die Sprachausgabe nutzt speech-swift von soniqo. Alle stehen unter der Apache-Lizenz 2.0.")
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
