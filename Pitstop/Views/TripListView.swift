import SwiftData
import SwiftUI

struct TripListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Trip.createdAt, order: .reverse) private var trips: [Trip]
    @State private var path: [Trip] = []
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(trips) { trip in
                    NavigationLink(value: trip) {
                        TripRow(trip: trip)
                    }
                }
                .onDelete(perform: deleteTrips)
            }
            .overlay {
                if trips.isEmpty {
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
                TripDetailView(trip: trip)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Einstellungen", systemImage: "gearshape") {
                        isShowingSettings = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Neuer Trip", systemImage: "plus", action: addTrip)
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

    private func deleteTrips(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(trips[index])
        }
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
        let date = trip.referenceDate.formatted(date: .abbreviated, time: .shortened)
        return route.isEmpty ? date : "\(route) · \(date)"
    }
}

#Preview {
    TripListView()
        .modelContainer(for: [Trip.self, FavoritePlace.self], inMemory: true)
}
