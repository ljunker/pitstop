import SwiftData
import SwiftUI

struct TripListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<Trip> { !$0.isTemplate }, sort: \Trip.createdAt, order: .reverse) private var trips: [Trip]
    @Query(filter: #Predicate<Trip> { $0.isTemplate }, sort: \Trip.name) private var templates: [Trip]
    @State private var path: [Trip] = []
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(trips) { trip in
                        NavigationLink(value: trip) {
                            TripRow(trip: trip)
                        }
                        .contextMenu { tripActions(for: trip) }
                    }
                    .onDelete { delete(trips, at: $0) }
                }

                if !templates.isEmpty {
                    Section("Vorlagen") {
                        ForEach(templates) { template in
                            NavigationLink(value: template) {
                                TripRow(trip: template)
                            }
                            .swipeActions(edge: .leading) {
                                Button("Trip erstellen", systemImage: "plus") {
                                    open(template.duplicate(named: template.name, in: modelContext))
                                }
                                .tint(.accentColor)
                            }
                            .contextMenu { tripActions(for: template) }
                        }
                        .onDelete { delete(templates, at: $0) }
                    }
                }
            }
            .overlay {
                if trips.isEmpty && templates.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Trips", systemImage: "car.rear.road.lane")
                    } description: {
                        Text("Lege einen Roadtrip an und füge Start, Ziel und Zwischenstopps hinzu.")
                    } actions: {
                        Button("Neuer Trip", action: addTrip)
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Roadtrips")
            .navigationDestination(for: Trip.self) { trip in
                TripDetailView(trip: trip, open: open)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Einstellungen", systemImage: "gearshape") {
                        isShowingSettings = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if templates.isEmpty {
                        Button("Neuer Trip", systemImage: "plus", action: addTrip)
                    } else {
                        Menu("Neuer Trip", systemImage: "plus") {
                            Button("Leerer Trip", systemImage: "doc", action: addTrip)
                            Section("Aus Vorlage") {
                                ForEach(templates) { template in
                                    Button(template.name.isEmpty ? "Ohne Namen" : template.name) {
                                        open(template.duplicate(named: template.name, in: modelContext))
                                    }
                                }
                            }
                        } primaryAction: {
                            addTrip()
                        }
                    }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
        }
    }

    private func addTrip() {
        let settings = AppSettings.shared
        let trip = Trip(name: "Neuer Trip", planningMode: settings.defaultPlanningMode, bufferMinutes: settings.defaultBufferMinutes)
        modelContext.insert(trip)
        path.append(trip)
    }

    @ViewBuilder
    private func tripActions(for trip: Trip) -> some View {
        if trip.isTemplate {
            Button("Trip erstellen", systemImage: "plus") {
                open(trip.duplicate(named: trip.name, in: modelContext))
            }
        }
        ShareLink(item: TripSharing.text(name: trip.name, waypoints: trip.planRequest.waypoints, schedule: nil)) {
            Label("Teilen", systemImage: "square.and.arrow.up")
        }
        Button("Duplizieren", systemImage: "plus.square.on.square") {
            open(trip.duplicate(named: "\(trip.name) (Kopie)", asTemplate: trip.isTemplate, in: modelContext))
        }
        if trip.stops.count >= 2 {
            Button("Rückfahrt erstellen", systemImage: "arrow.uturn.backward") {
                open(trip.duplicate(named: "\(trip.name) – Rückfahrt", reversed: true, in: modelContext))
            }
        }
        if !trip.isTemplate {
            Button("Als Vorlage sichern", systemImage: "square.and.arrow.down.on.square") {
                trip.duplicate(named: trip.name, asTemplate: true, in: modelContext)
            }
        }
        Button("Löschen", systemImage: "trash", role: .destructive) {
            delete(trip)
        }
    }

    /// Ersetzt den Navigationspfad, damit eine neue Kopie nicht über dem Original liegt.
    private func open(_ trip: Trip) {
        path = [trip]
    }

    private func delete(_ list: [Trip], at offsets: IndexSet) {
        offsets.map { list[$0] }.forEach(delete)
    }

    private func delete(_ trip: Trip) {
        DepartureReminder.shared.cancel(for: trip)
        modelContext.delete(trip)
        DepartureReminder.shared.scheduleRefresh()
    }
}

private struct TripRow: View {
    let trip: Trip

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(trip.name.isEmpty ? "Ohne Namen" : trip.name)
                .font(.headline)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var subtitle: String {
        let stops = trip.sortedStops
        let route = [stops.first?.name, stops.count > 1 ? stops.last?.name : nil]
            .compactMap { $0 }
            .joined(separator: " → ")
        // Bei Vorlagen zählt nur die Uhrzeit.
        let date = trip.isTemplate
            ? trip.referenceDate.formatted(date: .omitted, time: .shortened)
            : trip.referenceDate.formatted(date: .abbreviated, time: .shortened)
        return route.isEmpty ? date : "\(route) · \(date)"
    }
}

#Preview {
    TripListView()
        .modelContainer(for: [Trip.self, FavoritePlace.self], inMemory: true)
}
