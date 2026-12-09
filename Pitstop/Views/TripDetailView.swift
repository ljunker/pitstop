import SwiftData
import SwiftUI

struct TripDetailView: View {
    @Bindable var trip: Trip
    /// Öffnet einen anderen Trip, etwa eine gerade angelegte Kopie.
    var open: (Trip) -> Void = { _ in }

    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoritePlace]
    @State private var search: StopSearch?
    /// Stopp, der gerade als Favorit benannt wird.
    @State private var newFavorite: Stop?
    @State private var renamingFavorite: FavoritePlace?
    @State private var planner = TripPlannerViewModel()
    @State private var isOptimizing = false
    @State private var optimization: RouteOptimization?
    @State private var optimizationError: String?
    @State private var isReminderDenied = false

    var body: some View {
        List {
            if trip.isTemplate {
                Section {
                    Button("Trip aus Vorlage erstellen", systemImage: "plus.rectangle.on.rectangle") {
                        open(trip.duplicate(named: trip.name, in: modelContext))
                    }
                } footer: {
                    Text("Vorlagen sind Ausgangspunkt für wiederkehrende Fahrten. Ein neuer Trip übernimmt Stopps, Aufenthalte und Uhrzeit.")
                }
            }

            Section("Name") {
                TextField("Name des Trips", text: $trip.name)
            }

            Section {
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

                if !trip.isTemplate {
                    Toggle("An Abfahrt erinnern", isOn: reminderBinding)
                }
            } header: {
                Text("Zeit")
            } footer: {
                if let footer = reminderFooter {
                    Text(footer)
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

                if RouteOptimizer.canOptimize(stopCount: stops.count) {
                    Button {
                        optimizeOrder()
                    } label: {
                        HStack {
                            Label("Reihenfolge optimieren", systemImage: "wand.and.stars")
                            if isOptimizing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isOptimizing)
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
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                tripMenu
            }
        }
        .task(id: ReminderInputs(trip: trip, departure: reminderDeparture)) {
            await updateReminder()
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
        .alert(optimizationTitle, isPresented: Binding(get: { optimization != nil }, set: { if !$0 { optimization = nil } }), presenting: optimization) { result in
            if result.isImprovement {
                Button("Übernehmen") {
                    trip.reorderStops(result.order)
                }
                Button("Abbrechen", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { result in
            Text(optimizationMessage(for: result))
        }
        .alert("Optimierung fehlgeschlagen", isPresented: Binding(get: { optimizationError != nil }, set: { if !$0 { optimizationError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(optimizationError ?? "")
        }
        .alert("Mitteilungen nicht erlaubt", isPresented: $isReminderDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Erlaube Mitteilungen für Pitstop in den Einstellungen, um an die Abfahrt erinnert zu werden.")
        }
    }

    // MARK: - Menü

    private var tripMenu: some View {
        Menu("Mehr", systemImage: "ellipsis.circle") {
            let request = trip.planRequest
            ShareLink(item: TripSharing.text(name: trip.name, waypoints: request.waypoints, schedule: currentSchedule(for: request))) {
                Label("Teilen", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button("Duplizieren", systemImage: "plus.square.on.square") {
                open(trip.duplicate(named: "\(trip.name) (Kopie)", in: modelContext))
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
        }
    }

    // MARK: - Abfahrtserinnerung

    private var reminderBinding: Binding<Bool> {
        Binding(
            get: { trip.remindsBeforeDeparture },
            set: { isOn in
                guard isOn else {
                    trip.remindsBeforeDeparture = false
                    return
                }
                Task {
                    if await DepartureReminder.shared.requestAuthorization() {
                        trip.remindsBeforeDeparture = true
                        // Im Ankunftsmodus braucht die Erinnerung die berechnete Abfahrt.
                        if trip.planningMode == .arrival, planner.schedule == nil, !planner.isLoading, trip.stops.count >= 2 {
                            planner.calculate(trip.planRequest)
                        }
                    } else {
                        isReminderDenied = true
                    }
                }
            }
        )
    }

    /// Abfahrt, an die erinnert wird. Im Ankunftsmodus nur aus einem aktuellen Zeitplan.
    private var reminderDeparture: Date? {
        switch trip.planningMode {
        case .departure: trip.referenceDate
        case .arrival: currentSchedule(for: trip.planRequest)?.startDeparture
        }
    }

    private var reminderFooter: String? {
        guard trip.remindsBeforeDeparture, !trip.isTemplate else { return nil }
        guard let departure = reminderDeparture else {
            return "Berechne den Zeitplan, damit die Erinnerung die Abfahrtszeit kennt."
        }
        guard departure > .now else { return "Die Abfahrt liegt in der Vergangenheit." }
        let lead = AppSettings.shared.reminderLeadMinutes
        let reminder = departure.addingTimeInterval(TimeInterval(-lead * 60))
        return "Erinnerung am \(reminder.formatted(date: .abbreviated, time: .shortened))"
            + (lead > 0 ? ", \(lead) min vor der Abfahrt." : ".")
    }

    private func updateReminder() async {
        let departure = reminderDeparture
        // Im Ankunftsmodus ohne aktuellen Plan die bisherige Erinnerung behalten, bis neu berechnet ist.
        if trip.remindsBeforeDeparture, departure == nil { return }
        await DepartureReminder.shared.update(for: trip, departure: departure)
    }

    // MARK: - Reihenfolge

    private func optimizeOrder() {
        let request = trip.planRequest
        let departure = currentSchedule(for: request)?.startDeparture ?? trip.referenceDate
        isOptimizing = true
        Task {
            defer { isOptimizing = false }
            do {
                let optimizer = RouteOptimizer(provider: MapKitTravelTimeProvider.shared)
                optimization = try await optimizer.optimize(request.waypoints, departure: departure, preferences: request.preferences)
            } catch {
                optimizationError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private var optimizationTitle: String {
        optimization?.isImprovement == true ? "Schnellere Reihenfolge gefunden" : "Reihenfolge passt"
    }

    private func optimizationMessage(for result: RouteOptimization) -> String {
        guard result.isImprovement else {
            return "Die aktuelle Reihenfolge ist bereits die schnellste."
        }
        let stops = trip.sortedStops
        let names = result.order.compactMap { stops.indices.contains($0) ? stops[$0].name : nil }
        return names.joined(separator: " → ")
            + "\n\nSpart etwa \(DurationFormatting.string(from: result.timeSaved)) Fahrzeit."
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

        if !trip.isTemplate, let nextIndex = nextStopIndex(for: request) {
            let next = request.waypoints[nextIndex]
            Section {
                Button {
                    NavigationSession.shared.start(tripName: trip.name, request: request, schedule: currentSchedule(for: request), startIndex: nextIndex)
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

/// Eingaben, bei deren Änderung die Abfahrtserinnerung neu geplant wird.
private struct ReminderInputs: Equatable {
    var isEnabled: Bool
    var isTemplate: Bool
    var name: String
    var departure: Date?

    init(trip: Trip, departure: Date?) {
        isEnabled = trip.remindsBeforeDeparture
        isTemplate = trip.isTemplate
        name = trip.name
        self.departure = departure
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
