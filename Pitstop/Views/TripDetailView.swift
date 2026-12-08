import SwiftData
import SwiftUI

struct TripDetailView: View {
    @Bindable var trip: Trip

    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoritePlace]
    @State private var search: StopSearch?
    /// Stopp, der gerade als Favorit benannt wird.
    @State private var newFavorite: Stop?
    @State private var renamingFavorite: FavoritePlace?
    @State private var planner = TripPlannerViewModel()

    var body: some View {
        List {
            Section("Name") {
                TextField("Name des Trips", text: $trip.name)
            }

            Section("Zeit") {
                Picker("Modus", selection: $trip.planningMode) {
                    ForEach(PlanningMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                DatePicker(
                    trip.planningMode == .departure ? "Abfahrt" : "Ankunft am Ziel",
                    selection: $trip.referenceDate
                )

                if trip.planningMode == .arrival {
                    Stepper(value: $trip.bufferMinutes, in: 0...240, step: 5) {
                        LabeledContent("Puffer", value: "\(trip.bufferMinutes) min")
                    }
                }
            }

            Section {
                let stops = trip.sortedStops
                ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                    let favorite = favorites.favorite(for: stop)
                    StopRowView(
                        stop: stop,
                        role: StopRole(index: index, count: stops.count),
                        isFavorite: favorite != nil,
                        onSelect: { search = .replace(stop) }
                    )
                    .swipeActions(edge: .leading) {
                        favoriteButton(for: stop, favorite: favorite)
                            .tint(.yellow)
                    }
                    .contextMenu {
                        Button("Ort ändern", systemImage: "magnifyingglass") {
                            search = .replace(stop)
                        }
                        favoriteButton(for: stop, favorite: favorite)
                        if let favorite {
                            Button("Favorit umbenennen", systemImage: "pencil") {
                                renamingFavorite = favorite
                            }
                        }
                    }
                }
                .onMove { source, destination in
                    trip.moveStops(fromOffsets: source, toOffset: destination)
                }
                .onDelete { offsets in
                    trip.removeStops(atOffsets: offsets, in: modelContext)
                }

                Button("Stopp hinzufügen", systemImage: "plus.circle.fill") {
                    search = .add
                }
            } header: {
                Text("Stopps")
            } footer: {
                Text(stopsFooter)
            }

            scheduleSection
        }
        .navigationTitle(trip.name.isEmpty ? "Trip" : trip.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditButton()
        }
        .task {
            // Beim Öffnen einmal berechnen; danach nur auf Wunsch, um MapKit-Drosselung zu vermeiden.
            if planner.schedule == nil, trip.stops.count >= 2 {
                planner.calculate(trip.planRequest)
            }
        }
        .sheet(item: $search) { search in
            LocationSearchView(title: search.title) { place in
                switch search {
                case .add:
                    addStop(place)
                case let .replace(stop):
                    stop.replace(with: place)
                }
            }
        }
        .nameAlert("Favorit benennen", for: $newFavorite, initialName: \.name) { stop, name in
            let favorite = FavoritePlace(stop: stop)
            favorite.name = name
            modelContext.insert(favorite)
        }
        .nameAlert("Favorit umbenennen", for: $renamingFavorite, initialName: \.name) { favorite, name in
            favorite.name = name
        }
    }

    private func addStop(_ place: SearchedPlace) {
        // Ab zwei Stopps landet der neue Stopp vor dem Ziel und wird damit Zwischenstopp.
        let stay = trip.stops.count >= 2 ? TimeInterval(AppSettings.shared.defaultStayMinutes * 60) : 0
        trip.addStop(Stop(
            name: place.name,
            subtitle: place.subtitle,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            stayDuration: stay
        ))
    }

    private func favoriteButton(for stop: Stop, favorite: FavoritePlace?) -> some View {
        Button {
            if let favorite {
                modelContext.delete(favorite)
            } else {
                newFavorite = stop
            }
        } label: {
            if favorite != nil {
                Label("Aus Favoriten entfernen", systemImage: "star.slash")
            } else {
                Label("Als Favorit merken", systemImage: "star")
            }
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        let request = trip.planRequest
        Section("Zeitplan") {
            if request.waypoints.count < 2 {
                Text("Füge mindestens Start und Ziel hinzu, um einen Zeitplan zu berechnen.")
                    .foregroundStyle(.secondary)
            } else {
                if let message = planner.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }

                if planner.isLoading {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Route wird berechnet …")
                            .foregroundStyle(.secondary)
                    }
                } else if planner.schedule == nil || planner.isOutdated(for: request) || planner.errorMessage != nil {
                    if planner.isOutdated(for: request) {
                        Label("Eingaben geändert – Zeitplan ist nicht mehr aktuell.", systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.orange)
                    }
                    Button(planner.schedule == nil ? "Zeitplan berechnen" : "Neu berechnen", systemImage: "clock.arrow.circlepath") {
                        planner.calculate(request)
                    }
                }

                if let schedule = planner.schedule {
                    ScheduleSummaryView(schedule: schedule)
                    NavigationLink {
                        ScheduleTimelineView(schedule: schedule)
                    } label: {
                        Label("Zeitplan anzeigen", systemImage: "list.bullet.rectangle")
                    }
                }
            }
        }

        if !request.waypoints.isEmpty {
            Section("Karte") {
                TripMapView(waypoints: request.waypoints, legs: currentLegs(for: request))
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                NavigationLink {
                    TripMapView(waypoints: request.waypoints, legs: currentLegs(for: request))
                        .navigationTitle("Karte")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("Karte im Vollbild", systemImage: "map")
                }
            }
        }

        if let nextIndex = nextStopIndex(for: request) {
            let next = request.waypoints[nextIndex]
            Section {
                Button {
                    NavigationSession.shared.start(request: request, schedule: currentSchedule(for: request), startIndex: nextIndex)
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Live-Navigation starten")
                            Text("Nächster Stopp: \(next.name)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "location.north.line.fill")
                    }
                }

                Button {
                    NavigationService.openDrivingDirections(to: next)
                } label: {
                    Label("In Apple Maps öffnen", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
            } header: {
                Text("Navigation")
            } footer: {
                Text("Die Live-Navigation führt mit aktuellem Verkehr über alle verbleibenden Stopps. Apple Maps erhält nur den nächsten Stopp.")
            }
        }
    }

    /// Zeitplan nur, wenn er zu den aktuellen Stopps passt.
    private func currentSchedule(for request: PlanRequest) -> TripSchedule? {
        planner.isOutdated(for: request) ? nil : planner.schedule
    }

    /// Routenlinien nur zeigen, wenn der Zeitplan zu den aktuellen Stopps passt.
    private func currentLegs(for request: PlanRequest) -> [ScheduleLeg]? {
        currentSchedule(for: request)?.legs
    }

    /// Nächster Stopp laut aktuellem Zeitplan; ohne (aktuellen) Plan der erste Stopp nach dem Start.
    private func nextStopIndex(for request: PlanRequest) -> Int? {
        guard request.waypoints.count >= 2 else { return nil }
        return currentSchedule(for: request)?.nextStopIndex(at: .now) ?? 1
    }

    private var stopsFooter: String {
        switch trip.stops.count {
        case 0: "Füge zuerst deinen Startpunkt hinzu."
        case 1: "Füge jetzt dein Ziel hinzu."
        default: "Neue Stopps werden vor dem Ziel eingefügt. Zum Umsortieren gedrückt halten und ziehen, nach rechts wischen für Favoriten."
        }
    }
}

/// Wofür die Ortssuche geöffnet wurde.
private enum StopSearch: Identifiable {
    case add
    /// Ort eines bestehenden Stopps ersetzen; Reihenfolge und Aufenthalt bleiben.
    case replace(Stop)

    var id: String {
        switch self {
        case .add: "add"
        case let .replace(stop): "replace-\(ObjectIdentifier(stop))"
        }
    }

    var title: String {
        switch self {
        case .add: "Stopp hinzufügen"
        case .replace: "Stopp ersetzen"
        }
    }
}
