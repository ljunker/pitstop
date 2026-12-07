import CarPlay
import MapKit
import Observation
import SwiftData

/// Spiegelt die geteilte `NavigationSession` in die CarPlay-Vorlagen: Trip- und Stoppauswahl,
/// Routenvorschau, Abbiegehinweise, Hinweise auf schnellere Routen und Ankunft.
///
/// Die Navigationslogik bleibt im `LiveNavigationViewModel`. Der Koordinator beobachtet es und
/// gleicht bei jeder Änderung die Vorlagen ab (`render()`); Eingaben im Auto gehen zurück ans Modell.
final class CarPlayNavigationCoordinator: NSObject, CPMapTemplateDelegate {
    private let interfaceController: CPInterfaceController
    private let mapViewController: CarPlayMapViewController
    private let mapTemplate = CPMapTemplate()
    private let session = NavigationSession.shared
    private var isConnected = true

    /// Die laufende Führung in CarPlay; je Etappe eine eigene.
    private var navigationSession: CPNavigationSession?
    private var trip: CPTrip?
    private var isShowingPreviews = false
    private var previewRouteIDs: [RouteOption.ID] = []
    private var guidedRouteID: RouteOption.ID?
    private var shownManeuverIndex: Int?
    private var maneuvers: [CPManeuver] = []
    private var isPaused = false
    /// Kennung der angezeigten Meldung, damit dieselbe Meldung nicht erneut erscheint.
    private var alertKey: String?
    private var mapKey: [String]?
    private var barButtonsKey: String?

    init(interfaceController: CPInterfaceController, mapViewController: CarPlayMapViewController) {
        self.interfaceController = interfaceController
        self.mapViewController = mapViewController
        super.init()

        mapTemplate.mapDelegate = self
        mapTemplate.guidanceBackgroundColor = .systemGreen
        mapTemplate.mapButtons = [
            mapButton("location.fill") { $0.mapViewController.followUser() },
            mapButton("plus.magnifyingglass") { $0.mapViewController.zoom(by: 0.5) },
            mapButton("minus.magnifyingglass") { $0.mapViewController.zoom(by: 2) },
        ]
        interfaceController.setRootTemplate(mapTemplate, animated: false, completion: nil)
        observe()
    }

    func disconnect() {
        isConnected = false
        navigationSession = nil
    }

    // MARK: - Beobachtung

    /// `withObservationTracking` meldet nur die nächste Änderung, daher nach jedem Durchlauf neu registrieren.
    private func observe() {
        guard isConnected else { return }
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
    }

    private func render() {
        guard let navigation = session.navigation else {
            renderIdle()
            return
        }
        updateBarButtons(isActive: true)
        updateMap(for: navigation)

        switch navigation.phase {
        case .locating, .loadingRoutes:
            hidePreviews()
            let title = navigation.phase == .locating
                ? "Standort wird bestimmt …"
                : "Routen nach \(navigation.targetWaypoint.name) werden berechnet …"
            showAlert(key: "loading-\(navigation.targetIndex)-\(title)", title: title,
                      primary: CPAlertAction(title: "Abbrechen", style: .cancel) { [weak self] _ in self?.session.end() })

        case .choosingRoute:
            dismissAlert()
            showPreviews(for: navigation)

        case .guiding:
            guide(navigation)

        case let .arrived(index):
            finishNavigationSession()
            let stop = navigation.request.waypoints[index]
            let next = navigation.request.waypoints[index + 1]
            showAlert(
                key: "arrived-\(index)",
                title: "Angekommen: \(stop.name)",
                subtitle: stop.stayDuration > 0 ? "Geplanter Aufenthalt: \(DurationFormatting.string(from: stop.stayDuration))" : nil,
                primary: CPAlertAction(title: "Weiter nach \(next.name)", style: .default) { _ in
                    Task { await navigation.continueToNextStop() }
                },
                secondary: CPAlertAction(title: "Beenden", style: .cancel) { [weak self] _ in self?.session.end() }
            )

        case .finished:
            finishNavigationSession()
            showAlert(key: "finished", title: "Ziel \(navigation.targetWaypoint.name) erreicht",
                      primary: CPAlertAction(title: "Fertig", style: .default) { [weak self] _ in self?.session.end() })

        case let .failed(message):
            hidePreviews()
            cancelNavigationSession()
            showAlert(
                key: "failed-\(message)",
                title: message,
                primary: CPAlertAction(title: "Erneut versuchen", style: .default) { _ in
                    Task { await navigation.retry() }
                },
                secondary: CPAlertAction(title: "Beenden", style: .cancel) { [weak self] _ in self?.session.end() }
            )
        }
    }

    private func renderIdle() {
        hidePreviews()
        cancelNavigationSession()
        dismissAlert()
        updateBarButtons(isActive: false)
        if mapKey != [] {
            mapKey = []
            mapViewController.show(routes: [], destination: nil)
            mapViewController.followUser()
        }
    }

    // MARK: - Routenwahl

    private func showPreviews(for navigation: LiveNavigationViewModel) {
        let ids = navigation.routeOptions.map(\.id)
        guard !isShowingPreviews || ids != previewRouteIDs else { return }
        let trip = makeTrip(for: navigation, routes: navigation.routeOptions)
        self.trip = trip
        previewRouteIDs = ids
        isShowingPreviews = true
        let texts = CPTripPreviewTextConfiguration(startButtonTitle: "Los", additionalRoutesButtonTitle: "Weitere Routen", overviewButtonTitle: "Übersicht")
        mapTemplate.showTripPreviews([trip], selectedTrip: trip, textConfiguration: texts)
        mapViewController.showOverview()
    }

    private func hidePreviews() {
        guard isShowingPreviews else { return }
        isShowingPreviews = false
        mapTemplate.hideTripPreviews()
    }

    private func makeTrip(for navigation: LiveNavigationViewModel, routes: [RouteOption]) -> CPTrip {
        let choices = routes.map { route in
            let summary = route.name.isEmpty ? navigation.targetWaypoint.name : "über \(route.name)"
            var details = "\(DurationFormatting.string(from: route.travelTime)) · \(DistanceFormatting.string(fromMeters: route.distance))"
            if route.hasTolls { details += " · Maut" }
            let choice = CPRouteChoice(summaryVariants: [summary], additionalInformationVariants: [details], selectionSummaryVariants: [details])
            choice.userInfo = route.id
            return choice
        }
        return CPTrip(origin: MKMapItem.forCurrentLocation(), destination: Self.mapItem(for: navigation.targetWaypoint), routeChoices: choices)
    }

    private static func mapItem(for waypoint: Waypoint) -> MKMapItem {
        let item: MKMapItem
        if #available(iOS 26.0, *) {
            let location = CLLocation(latitude: waypoint.coordinate.latitude, longitude: waypoint.coordinate.longitude)
            item = MKMapItem(location: location, address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: waypoint.coordinate.clLocationCoordinate))
        }
        item.name = waypoint.name
        return item
    }

    // MARK: - Führung

    private func guide(_ navigation: LiveNavigationViewModel) {
        guard let route = navigation.activeRoute else { return }
        if navigationSession == nil {
            // Wurde die Führung auf dem iPhone gestartet, passt die Vorschau nicht zur gefahrenen Route.
            let trip = previewRouteIDs.contains(route.id) ? self.trip ?? makeTrip(for: navigation, routes: [route]) : makeTrip(for: navigation, routes: [route])
            hidePreviews()
            self.trip = trip
            navigationSession = mapTemplate.startNavigationSession(for: trip)
            mapViewController.followUser()
        }
        guard let navigationSession else { return }

        if navigation.isRerouting {
            if !isPaused {
                navigationSession.pauseTrip(for: .rerouting, description: "Route wird neu berechnet …")
                isPaused = true
            }
            return
        }

        let stepIndex = navigation.progress?.maneuverStepIndex ?? 0
        if route.id != guidedRouteID || stepIndex != shownManeuverIndex || isPaused {
            guidedRouteID = route.id
            shownManeuverIndex = stepIndex
            isPaused = false
            maneuvers = CarPlayGuidance.upcomingManeuvers(in: route, from: stepIndex).map { Self.makeManeuver($0) }
            navigationSession.upcomingManeuvers = maneuvers
        }

        if let progress = navigation.progress {
            if let current = maneuvers.first {
                let share = progress.remainingDistance > 0 ? progress.distanceToManeuver / progress.remainingDistance : 0
                navigationSession.updateEstimates(
                    CPTravelEstimates(
                        distanceRemaining: CarPlayGuidance.displayDistance(meters: progress.distanceToManeuver),
                        timeRemaining: progress.remainingTime * share
                    ),
                    for: current
                )
            }
            if #available(iOS 17.4, *) {
                navigationSession.maneuverState = switch CarPlayGuidance.urgency(distanceToManeuver: progress.distanceToManeuver) {
                case .continue: .continue
                case .prepare: .prepare
                case .execute: .execute
                }
            }
            mapTemplate.updateEstimates(
                CPTravelEstimates(
                    distanceRemaining: CarPlayGuidance.displayDistance(meters: progress.remainingDistance),
                    timeRemaining: progress.remainingTime
                ),
                for: navigationSession.trip
            )
        }

        if let offer = navigation.fasterRouteOffer {
            showAlert(
                key: "faster-\(offer.route.id)",
                title: "Schnellere Route: −\(DurationFormatting.string(from: offer.timeSaved))",
                subtitle: offer.route.name.isEmpty ? nil : "über \(offer.route.name)",
                primary: CPAlertAction(title: "Übernehmen", style: .default) { _ in
                    Task { await navigation.acceptFasterRoute() }
                },
                secondary: CPAlertAction(title: "Ignorieren", style: .cancel) { _ in navigation.dismissFasterRoute() },
                duration: 20
            )
        } else {
            dismissAlert()
        }
    }

    private static func makeManeuver(_ guidance: CarPlayGuidance.Maneuver) -> CPManeuver {
        let maneuver = CPManeuver()
        maneuver.instructionVariants = [guidance.instructions]
        maneuver.symbolImage = UIImage(systemName: guidance.symbolName)?.withTintColor(.white, renderingMode: .alwaysOriginal)
        maneuver.initialTravelEstimates = CPTravelEstimates(
            distanceRemaining: CarPlayGuidance.displayDistance(meters: guidance.distance),
            timeRemaining: 0
        )
        maneuver.userInfo = guidance.stepIndex
        return maneuver
    }

    private func finishNavigationSession() {
        navigationSession?.finishTrip()
        resetGuidance()
    }

    private func cancelNavigationSession() {
        navigationSession?.cancelTrip()
        resetGuidance()
    }

    private func resetGuidance() {
        navigationSession = nil
        trip = nil
        previewRouteIDs = []
        guidedRouteID = nil
        shownManeuverIndex = nil
        maneuvers = []
        isPaused = false
    }

    // MARK: - Karte

    private func updateMap(for navigation: LiveNavigationViewModel) {
        var routes: [(RouteOption, Bool)] = []
        switch navigation.phase {
        case .choosingRoute:
            routes = navigation.routeOptions.map { ($0, $0.id == navigation.selectedRouteID) }
        case .guiding:
            if let route = navigation.activeRoute { routes = [(route, true)] }
        default:
            break
        }
        let key = routes.map { "\($0.0.id)-\($0.1)" } + ["target-\(navigation.targetIndex)"]
        guard key != mapKey else { return }
        mapKey = key
        mapViewController.show(
            routes: routes.map { CarPlayMapViewController.Route(path: $0.0.path, isPrimary: $0.1) },
            destination: navigation.targetWaypoint
        )
    }

    // MARK: - Meldungen

    private func showAlert(
        key: String,
        title: String,
        subtitle: String? = nil,
        primary: CPAlertAction,
        secondary: CPAlertAction? = nil,
        duration: TimeInterval = 0
    ) {
        guard key != alertKey else { return }
        alertKey = key
        let alert = CPNavigationAlert(
            titleVariants: [title],
            subtitleVariants: subtitle.map { [$0] },
            image: nil,
            primaryAction: primary,
            secondaryAction: secondary,
            duration: duration
        )
        if mapTemplate.currentNavigationAlert != nil {
            mapTemplate.dismissNavigationAlert(animated: false) { [weak self] _ in
                guard let self, self.alertKey == key else { return }
                self.mapTemplate.present(navigationAlert: alert, animated: true)
            }
        } else {
            mapTemplate.present(navigationAlert: alert, animated: true)
        }
    }

    private func dismissAlert() {
        guard alertKey != nil else { return }
        alertKey = nil
        if mapTemplate.currentNavigationAlert != nil {
            mapTemplate.dismissNavigationAlert(animated: true) { _ in }
        }
    }

    // MARK: - Leisten und Listen

    private func updateBarButtons(isActive: Bool) {
        let isMuted = session.voice.isMuted
        let key = "\(isActive)-\(isMuted)"
        guard key != barButtonsKey else { return }
        barButtonsKey = key

        if isActive {
            let mute = CPBarButton(image: UIImage(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") ?? UIImage()) { [weak self] _ in
                self?.session.voice.isMuted.toggle()
            }
            mapTemplate.leadingNavigationBarButtons = [mute]
            mapTemplate.trailingNavigationBarButtons = [CPBarButton(title: "Beenden") { [weak self] _ in self?.session.end() }]
        } else {
            mapTemplate.leadingNavigationBarButtons = [CPBarButton(title: "Trips") { [weak self] _ in self?.showTrips() }]
            mapTemplate.trailingNavigationBarButtons = []
        }
    }

    private func showTrips() {
        let descriptor = FetchDescriptor<Trip>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let trips = ((try? AppStore.container.mainContext.fetch(descriptor)) ?? []).filter { $0.stops.count >= 2 }
        let items = trips.map { trip in
            let stops = trip.sortedStops
            let route = [stops.first?.name, stops.last?.name].compactMap { $0 }.joined(separator: " → ")
            let item = CPListItem(text: trip.name.isEmpty ? "Ohne Namen" : trip.name, detailText: route)
            item.accessoryType = .disclosureIndicator
            item.handler = { [weak self] _, completion in
                self?.showStops(of: trip)
                completion()
            }
            return item
        }
        let template = CPListTemplate(title: "Roadtrips", sections: [CPListSection(items: items)])
        template.emptyViewTitleVariants = ["Noch keine Trips"]
        template.emptyViewSubtitleVariants = ["Lege auf dem iPhone einen Trip mit Start und Ziel an."]
        interfaceController.pushTemplate(template, animated: true, completion: nil)
    }

    /// Ziel der ersten Etappe wählen; so lässt sich ein Trip auch mittendrin fortsetzen.
    private func showStops(of trip: Trip) {
        let request = trip.planRequest
        let lastIndex = request.waypoints.count - 1
        let items = request.waypoints.enumerated().dropFirst().map { index, waypoint in
            let item = CPListItem(text: waypoint.name, detailText: index == lastIndex ? "Ziel" : "Zwischenstopp \(index)")
            item.setImage(UIImage(systemName: index == lastIndex ? "flag.checkered" : "mappin"))
            item.handler = { [weak self] _, completion in
                self?.session.start(request: request, schedule: nil, startIndex: index)
                self?.interfaceController.popToRootTemplate(animated: true, completion: nil)
                completion()
            }
            return item
        }
        let template = CPListTemplate(title: trip.name.isEmpty ? "Trip" : trip.name, sections: [CPListSection(items: items, header: "Fahren nach", sectionIndexTitle: nil)])
        interfaceController.pushTemplate(template, animated: true, completion: nil)
    }

    private func mapButton(_ systemName: String, action: @escaping (CarPlayNavigationCoordinator) -> Void) -> CPMapButton {
        let button = CPMapButton { [weak self] _ in
            guard let self else { return }
            action(self)
        }
        button.image = UIImage(systemName: systemName)
        return button
    }

    // MARK: - CPMapTemplateDelegate

    func mapTemplate(_ mapTemplate: CPMapTemplate, selectedPreviewFor trip: CPTrip, using routeChoice: CPRouteChoice) {
        guard let id = routeChoice.userInfo as? RouteOption.ID else { return }
        session.navigation?.selectedRouteID = id
    }

    func mapTemplate(_ mapTemplate: CPMapTemplate, startedTrip trip: CPTrip, using routeChoice: CPRouteChoice) {
        guard let navigation = session.navigation else { return }
        if let id = routeChoice.userInfo as? RouteOption.ID { navigation.selectedRouteID = id }
        hidePreviews()
        Task { await navigation.startGuidance() }
    }

    func mapTemplate(_ mapTemplate: CPMapTemplate, didDismiss navigationAlert: CPNavigationAlert, dismissalContext: CPNavigationAlert.DismissalContext) {
        // Läuft der Hinweis auf eine schnellere Route ab, gilt er wie auf dem iPhone als ignoriert.
        if dismissalContext == .timeout, alertKey?.hasPrefix("faster-") == true {
            session.navigation?.dismissFasterRoute()
        }
    }
}
