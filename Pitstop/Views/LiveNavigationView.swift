import MapKit
import SwiftUI

/// Vollbild-Navigation: Routenwahl, Führung mit Live-Verkehr, Ankunft und Weiterfahrt über alle Stopps.
/// Zeigt die geteilte `NavigationSession`; Beenden beendet die Fahrt auch in CarPlay.
struct LiveNavigationView: View {
    @Bindable var navigation: LiveNavigationViewModel
    @State private var camera: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)

    private var session: NavigationSession { .shared }
    private var location: LocationService { session.location }
    private var voice: VoiceGuidance { session.voice }
    private var settings: AppSettings { .shared }

    var body: some View {
        map
            .safeAreaInset(edge: .top) {
                topBanner
                    .padding(.horizontal)
            }
            .safeAreaInset(edge: .bottom) {
                bottomPanel
                    .padding(16)
                    .background(.regularMaterial, in: .rect(cornerRadius: 20))
                    .padding(.horizontal)
            }
            .task {
                UIApplication.shared.isIdleTimerDisabled = true
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .onChange(of: navigation.phase) { _, phase in
                withAnimation {
                    // Bei der Routenwahl alle Vorschläge zeigen, beim Fahren dem Auto folgen.
                    camera = phase == .choosingRoute ? .automatic : .userLocation(followsHeading: true, fallback: .automatic)
                }
            }
    }

    // MARK: - Karte

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()

            if navigation.phase == .choosingRoute {
                // Nicht gewählte Routen zuerst zeichnen, damit die gewählte obenauf liegt.
                ForEach(navigation.routeOptions.filter { $0.id != navigation.selectedRouteID }) { option in
                    MapPolyline(coordinates: option.path.map(\.clLocationCoordinate))
                        .stroke(.gray.opacity(0.7), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
                if let selected = navigation.selectedRoute {
                    MapPolyline(coordinates: selected.path.map(\.clLocationCoordinate))
                        .stroke(.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
            } else if let route = navigation.activeRoute {
                MapPolyline(coordinates: route.path.map(\.clLocationCoordinate))
                    .stroke(.blue, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            }

            Marker(navigation.targetWaypoint.name,
                   systemImage: navigation.isFinalTarget ? "flag.checkered" : "mappin",
                   coordinate: navigation.targetWaypoint.coordinate.clLocationCoordinate)
                .tint(navigation.isFinalTarget ? .red : .orange)
        }
        .mapStyle(.standard(elevation: settings.showsRealisticElevation ? .realistic : .flat, showsTraffic: settings.showsTraffic))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .overlay(alignment: .trailing) {
            if navigation.phase == .guiding, !camera.followsUserLocation {
                Button("Zentrieren", systemImage: "location.fill") {
                    withAnimation { camera = .userLocation(followsHeading: true, fallback: .automatic) }
                }
                .labelStyle(.iconOnly)
                .font(.title2)
                .padding(12)
                .background(.regularMaterial, in: .circle)
                .padding()
            }
        }
    }

    // MARK: - Oben: Manöver und Hinweise

    @ViewBuilder
    private var topBanner: some View {
        if navigation.phase == .guiding {
            VStack(spacing: 8) {
                maneuverBanner
                if let offer = navigation.fasterRouteOffer {
                    fasterRouteBanner(offer)
                }
            }
        }
    }

    private var maneuverBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: navigation.isRerouting ? "arrow.triangle.2.circlepath" : "arrow.turn.up.right")
                .font(.title.bold())
                .symbolEffect(.pulse, isActive: navigation.isRerouting)
            VStack(alignment: .leading, spacing: 2) {
                if navigation.isRerouting {
                    Text("Route wird neu berechnet …")
                        .font(.headline)
                } else if let progress = navigation.progress {
                    Text(DistanceFormatting.string(fromMeters: progress.distanceToManeuver))
                        .font(.title2.bold().monospacedDigit())
                    Text(navigation.maneuverStep?.instructions ?? "Der Route folgen")
                        .font(.headline)
                        .lineLimit(2)
                    if let notice = navigation.maneuverStep?.notice {
                        Text(notice)
                            .font(.caption)
                    }
                } else {
                    Text("Warte auf GPS …")
                        .font(.headline)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding()
        .background(Color.green.gradient, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private func fasterRouteBanner(_ offer: LiveNavigationViewModel.FasterRouteOffer) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading) {
                    Text("Schnellere Route: −\(DurationFormatting.string(from: offer.timeSaved))")
                        .font(.headline)
                    if !offer.route.name.isEmpty {
                        Text("über \(offer.route.name)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "bolt.car.fill")
                    .foregroundStyle(.green)
            }
            Spacer()
            Button("Ignorieren") { navigation.dismissFasterRoute() }
                .buttonStyle(.bordered)
            Button("Übernehmen") { Task { await navigation.acceptFasterRoute() } }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }

    // MARK: - Unten: je nach Phase

    @ViewBuilder
    private var bottomPanel: some View {
        switch navigation.phase {
        case .locating:
            if location.isAuthorizationDenied {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Ohne Standortzugriff ist keine Navigation möglich.", systemImage: "location.slash")
                    HStack {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("Einstellungen öffnen", destination: url)
                                .buttonStyle(.borderedProminent)
                        }
                        Button("Beenden") { session.end() }
                            .buttonStyle(.bordered)
                    }
                }
            } else {
                progressRow("Standort wird bestimmt …")
            }

        case .loadingRoutes:
            progressRow("Routen nach \(navigation.targetWaypoint.name) werden berechnet …")

        case .choosingRoute:
            VStack(spacing: 12) {
                RouteChoiceView(
                    options: navigation.routeOptions,
                    selection: $navigation.selectedRouteID,
                    destinationName: navigation.targetWaypoint.name
                )
                HStack {
                    Button("Abbrechen") { session.end() }
                        .buttonStyle(.bordered)
                    Button {
                        Task { await navigation.startGuidance() }
                    } label: {
                        Text("Los").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
            }

        case .guiding:
            guidancePanel

        case let .arrived(index):
            arrivalPanel(stopIndex: index)

        case .finished:
            VStack(alignment: .leading, spacing: 12) {
                Label("Ziel \(navigation.targetWaypoint.name) erreicht", systemImage: "flag.checkered")
                    .font(.headline)
                Button {
                    session.end()
                } label: {
                    Text("Fertig").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

        case let .failed(message):
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                HStack {
                    Button("Beenden") { session.end() }
                        .buttonStyle(.bordered)
                    Button("Erneut versuchen") { Task { await navigation.retry() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var guidancePanel: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let arrival = navigation.targetArrival {
                    metric(title: "Ankunft", value: Text(arrival, style: .time))
                }
                if let progress = navigation.progress {
                    metric(title: "Restzeit", value: Text(DurationFormatting.string(from: progress.remainingTime, zeroText: "< 1 min")))
                    metric(title: "Strecke", value: Text(DistanceFormatting.string(fromMeters: progress.remainingDistance)))
                }
            }

            HStack {
                delayBadge
                Spacer()
                if let arrival = navigation.targetArrival {
                    ShareLink(item: TripSharing.arrivalMessage(destination: navigation.targetWaypoint.name, arrival: arrival)) {
                        Label("Ankunft teilen", systemImage: "square.and.arrow.up")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                }
                Button(voice.isMuted ? "Ton an" : "Stumm", systemImage: voice.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                    voice.isMuted.toggle()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                Button("Beenden", role: .destructive) { session.end() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            }
        }
    }

    private func metric(title: String, value: Text) -> some View {
        VStack(spacing: 2) {
            value
                .font(.title3.bold().monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// Abgleich mit dem Zeitplan: wie viel früher oder später die Endankunft voraussichtlich liegt.
    @ViewBuilder
    private var delayBadge: some View {
        if let delay = navigation.delay, let final = navigation.projectedFinalArrival {
            let minutes = Int((delay / 60).rounded())
            let label: String = if minutes > 0 {
                "+\(DurationFormatting.string(from: delay)) ggü. Plan"
            } else {
                "Im Plan"
            }
            VStack(alignment: .leading, spacing: 2) {
                Label(label, systemImage: minutes > 0 ? "clock.badge.exclamationmark" : "checkmark.circle")
                    .font(.subheadline.bold())
                    .foregroundStyle(minutes > 10 ? .red : minutes > 0 ? .orange : .green)
                if !navigation.isFinalTarget {
                    Text("Ziel voraussichtlich \(final, style: .time)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func arrivalPanel(stopIndex: Int) -> some View {
        let stop = navigation.request.waypoints[stopIndex]
        let next = navigation.request.waypoints[stopIndex + 1]
        return VStack(alignment: .leading, spacing: 12) {
            Label("Angekommen: \(stop.name)", systemImage: "mappin.circle.fill")
                .font(.headline)
            if stop.stayDuration > 0 {
                Text("Geplanter Aufenthalt: \(DurationFormatting.string(from: stop.stayDuration))")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Beenden") { session.end() }
                    .buttonStyle(.bordered)
                Button {
                    Task { await navigation.continueToNextStop() }
                } label: {
                    Text("Weiter nach \(next.name)").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
    }

    private func progressRow(_ text: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Abbrechen") { session.end() }
        }
    }
}
