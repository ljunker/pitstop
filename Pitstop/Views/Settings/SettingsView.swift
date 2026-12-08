import SwiftData
import SwiftUI

/// App-Einstellungen. Die Build-Infos stehen bewusst ganz unten.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var isConfirmingDeletion = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        NavigationSettingsView()
                    } label: {
                        Label("Navigation", systemImage: "location.north.line.fill")
                    }
                    NavigationLink {
                        PlanningSettingsView()
                    } label: {
                        Label("Planung", systemImage: "calendar.badge.clock")
                    }
                    NavigationLink {
                        MapSettingsView()
                    } label: {
                        Label("Karte", systemImage: "map")
                    }
                }

                Section("Daten") {
                    NavigationLink {
                        FavoritesView()
                    } label: {
                        Label("Favoriten", systemImage: "star")
                    }
                    LocationAccessRow()
                    Button("Alle Trips löschen", systemImage: "trash", role: .destructive) {
                        isConfirmingDeletion = true
                    }
                    .foregroundStyle(.red)
                }

                Section("Info") {
                    NavigationLink {
                        PrivacyView()
                    } label: {
                        Label("Datenschutz", systemImage: "hand.raised")
                    }
                    if let url = BuildInfo.feedbackURL {
                        Link(destination: url) {
                            Label("Feedback senden", systemImage: "envelope")
                        }
                    }
                }

                #if DEBUG
                Section {
                    NavigationLink {
                        DeveloperSettingsView()
                    } label: {
                        Label("Entwicklung", systemImage: "hammer")
                    }
                } footer: {
                    Text("Nur in Debug-Builds sichtbar.")
                }
                #endif

                Section("Build") {
                    LabeledContent("Version", value: BuildInfo.version)
                    LabeledContent("Build", value: BuildInfo.build)
                    LabeledContent("Konfiguration", value: BuildInfo.configuration)
                    LabeledContent("Bundle-ID", value: BuildInfo.bundleIdentifier)
                    LabeledContent("CarPlay") {
                        HStack(spacing: 6) {
                            Image(systemName: BuildInfo.supportsCarPlay ? "checkmark.circle.fill" : "xmark.circle")
                            Text(BuildInfo.supportsCarPlay ? "Aktiv" : "Nicht enthalten")
                        }
                        .foregroundStyle(BuildInfo.supportsCarPlay ? .green : .secondary)
                    }
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .confirmationDialog("Alle Trips löschen?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                Button("Alle Trips löschen", role: .destructive, action: deleteAllTrips)
            } message: {
                Text("Alle Trips mit ihren Stopps werden von diesem iPhone gelöscht. Favoriten bleiben erhalten.")
            }
        }
    }

    private func deleteAllTrips() {
        // Einzeln löschen, damit die Cascade-Regel auch die Stopps entfernt.
        let trips = (try? modelContext.fetch(FetchDescriptor<Trip>())) ?? []
        trips.forEach(modelContext.delete)
    }
}

/// Angaben aus der Info.plist des laufenden Builds.
nonisolated enum BuildInfo {
    static var version: String { value(for: "CFBundleShortVersionString") }
    static var build: String { value(for: "CFBundleVersion") }
    static var bundleIdentifier: String { Bundle.main.bundleIdentifier ?? "–" }

    /// `true`, wenn der Build eine CarPlay-Szene anmeldet. Ohne diesen Eintrag im Szenenmanifest
    /// zeigt CarPlay die App nicht an; das Entitlement selbst lässt sich auf iOS nicht zur Laufzeit lesen.
    static var supportsCarPlay: Bool {
        guard let manifest = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any],
              let configurations = manifest["UISceneConfigurations"] as? [String: Any],
              let carPlay = configurations["CPTemplateApplicationSceneSessionRoleApplication"] as? [Any] else { return false }
        return !carPlay.isEmpty
    }

    static var configuration: String {
        #if DEBUG
        "Debug"
        #else
        "Release"
        #endif
    }

    /// Empfänger für Feedback-Mails. Solange keine Adresse eingetragen ist, fehlt der Eintrag in den Einstellungen.
    static let feedbackAddress: String? = nil

    static var feedbackURL: URL? {
        guard let feedbackAddress else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = feedbackAddress
        components.queryItems = [URLQueryItem(name: "subject", value: "Pitstop-Feedback (Version \(version), Build \(build))")]
        return components.url
    }

    private static func value(for key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "–"
    }
}

#Preview {
    SettingsView()
        .modelContainer(for: [Trip.self, FavoritePlace.self], inMemory: true)
}
