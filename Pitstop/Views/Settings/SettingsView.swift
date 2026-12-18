import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// App-Einstellungen. Die Build-Infos stehen bewusst ganz unten.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var isConfirmingDeletion = false
    @State private var exportDocument: TripArchiveDocument?
    @State private var isImporting = false
    @State private var transferMessage: TransferMessage?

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

                Section {
                    NavigationLink {
                        FavoritesView()
                    } label: {
                        Label("Favoriten", systemImage: "star")
                    }
                    LocationAccessRow()
                    Button("Daten exportieren", systemImage: "square.and.arrow.up", action: exportData)
                    Button("Daten importieren", systemImage: "square.and.arrow.down") {
                        isImporting = true
                    }
                    Button("Alle Trips löschen", systemImage: "trash", role: .destructive) {
                        isConfirmingDeletion = true
                    }
                    .foregroundStyle(.red)
                } header: {
                    Text("Daten")
                } footer: {
                    Text("Export und Import umfassen Trips, Vorlagen und Favoriten. Bereits vorhandene Einträge werden beim Import übersprungen.")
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
            .fileExporter(
                isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                document: exportDocument,
                contentType: .json,
                defaultFilename: TripArchiveDocument.defaultFilename()
            ) { result in
                if case let .failure(error) = result {
                    transferMessage = TransferMessage(title: "Export fehlgeschlagen", message: error.localizedDescription)
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                importData(from: result)
            }
            .alert(
                transferMessage?.title ?? "",
                isPresented: Binding(get: { transferMessage != nil }, set: { if !$0 { transferMessage = nil } }),
                presenting: transferMessage
            ) { _ in
                Button("OK") {}
            } message: { message in
                Text(message.message)
            }
        }
    }

    private func exportData() {
        let trips = (try? modelContext.fetch(FetchDescriptor<Trip>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let favorites = (try? modelContext.fetch(FetchDescriptor<FavoritePlace>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        guard !trips.isEmpty || !favorites.isEmpty else {
            transferMessage = TransferMessage(title: "Nichts zu exportieren", message: "Es gibt noch keine Trips, Vorlagen oder Favoriten.")
            return
        }
        exportDocument = TripArchiveDocument(archive: TripArchive(trips: trips, favorites: favorites))
    }

    private func importData(from result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            // Dateien aus „Dateien“ oder iCloud Drive liegen außerhalb der Sandbox.
            let isAccessing = url.startAccessingSecurityScopedResource()
            defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
            let archive = try TripArchive.decode(Data(contentsOf: url))
            let imported = try archive.insert(into: modelContext)
            try modelContext.save()
            scheduleReminders(for: imported.trips)

            let skipped = archive.trips.count - imported.trips.count + archive.favorites.count - imported.favoriteCount
            var message = """
                \(imported.trips.count == 1 ? "1 Trip" : "\(imported.trips.count) Trips") und \
                \(imported.favoriteCount == 1 ? "1 Favorit" : "\(imported.favoriteCount) Favoriten") importiert.
                """
            if skipped > 0 {
                message += skipped == 1 ? " 1 Eintrag war bereits vorhanden." : " \(skipped) Einträge waren bereits vorhanden."
            }
            transferMessage = TransferMessage(title: "Import abgeschlossen", message: message)
        } catch {
            transferMessage = TransferMessage(title: "Import fehlgeschlagen", message: error.localizedDescription)
        }
    }

    /// Plant die Abfahrtserinnerungen importierter Trips; ohne Netz holt das die Detailansicht später nach.
    private func scheduleReminders(for trips: [Trip]) {
        let reminded = trips.filter(\.remindsBeforeDeparture)
        guard !reminded.isEmpty else { return }
        Task {
            for trip in reminded {
                guard let departure = try? await DepartureReminder.shared.plannedDeparture(for: trip) else { continue }
                await DepartureReminder.shared.update(for: trip, departure: departure)
            }
            DepartureReminder.shared.scheduleRefresh()
        }
    }

    private func deleteAllTrips() {
        // Einzeln löschen, damit die Cascade-Regel auch die Stopps entfernt.
        let trips = (try? modelContext.fetch(FetchDescriptor<Trip>())) ?? []
        trips.forEach(modelContext.delete)
    }
}

/// Rückmeldung nach Export oder Import.
private struct TransferMessage: Identifiable {
    let id = UUID()
    var title: String
    var message: String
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
