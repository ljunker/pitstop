import Foundation
import Observation

/// Steuert eine Live-Navigation über alle verbleibenden Stopps eines Trips.
///
/// Wird ausschließlich von GPS-Fixes angetrieben (`handle(_:)`), nicht von Timern: Jeder Fix
/// aktualisiert den Fortschritt und löst bei Bedarf Neuberechnung oder Verkehrs-Refresh aus.
/// Das hält die Logik deterministisch testbar.
@Observable
final class LiveNavigationViewModel {
    enum Phase: Equatable {
        /// Warten auf eine brauchbare Position.
        case locating
        case loadingRoutes
        case choosingRoute
        case guiding
        case arrived(stopIndex: Int)
        case finished
        case failed(String)
    }

    struct FasterRouteOffer: Equatable {
        var route: RouteOption
        var timeSaved: TimeInterval
    }

    let request: PlanRequest
    let plannedSchedule: TripSchedule?

    private(set) var phase: Phase = .locating
    private(set) var targetIndex: Int
    /// Routenvorschläge für die aktuelle Etappe, die schnellste zuerst.
    private(set) var routeOptions: [RouteOption] = []
    var selectedRouteID: RouteOption.ID?
    private(set) var activeRoute: RouteOption?
    private(set) var progress: RouteProgress?
    private(set) var fasterRouteOffer: FasterRouteOffer?
    private(set) var isRerouting = false
    /// Prognostizierte Fahr- und Aufenthaltsdauer vom aktuellen Ziel bis zum Endziel.
    private(set) var remainingTailDuration: TimeInterval = 0

    /// Wird gesetzt, sobald die View steht; in Tests ein Mitschnitt.
    @ObservationIgnored var announcer: (any SpeechAnnouncing)?
    /// „Bissiger Beifahrer“; `nil`, wenn der Modus aus ist. Dann verhält sich die Navigation
    /// exakt wie ohne ihn.
    @ObservationIgnored var backseatDriver: BackseatDriver?
    /// Zuletzt gemeldete Bemerkungen zum Vorab-Rendern; neu gemeldet wird nur bei Änderung.
    @ObservationIgnored private var lastRemarkPrefetch: (texts: [String], reserved: String?)?

    @ObservationIgnored private let routeProvider: any RouteProvider
    @ObservationIgnored private let calculator: ScheduleCalculator
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var tracker: RouteTracker?
    @ObservationIgnored private var lastFix: LocationFix?
    @ObservationIgnored private var lastRouteRequest: Date?
    @ObservationIgnored private var isRequestingRoute = false
    @ObservationIgnored private var lastAnnouncement: (instruction: String, stage: Int)?
    /// Route und Manöver, für die zuletzt Ansagen vorab gerendert wurden.
    @ObservationIgnored private var lastPrefetch: (routeID: RouteOption.ID, stepIndex: Int)?
    @ObservationIgnored private var dismissedRouteNames: Set<String> = []

    /// Abstand der Verkehrs-Refreshs während der Fahrt.
    @ObservationIgnored var refreshInterval: TimeInterval = 120
    /// Mindestabstand zwischen zwei Neuberechnungen (MapKit drosselt sonst).
    @ObservationIgnored var rerouteSpacing: TimeInterval = 20
    /// Eine Alternative wird nur angeboten, wenn sie mindestens so viel Zeit spart …
    @ObservationIgnored var minimumTimeSaving: TimeInterval = 3 * 60
    /// … und mindestens diesen Anteil der aktuellen Restfahrzeit.
    @ObservationIgnored var minimumRelativeSaving = 0.1
    /// Ohne Angebote wird beim Refresh nur die Fahrzeit der gefahrenen Route aufgefrischt.
    @ObservationIgnored var offersFasterRoutes = true
    /// Eine schnellere Route ohne Rückfrage übernehmen, statt sie anzubieten.
    @ObservationIgnored var acceptsFasterRoutesAutomatically = false
    /// Ungenauere Positionen werden für die erste Routenabfrage ignoriert.
    @ObservationIgnored var maximumStartAccuracy: Double = 200

    init(
        request: PlanRequest,
        schedule: TripSchedule?,
        startIndex: Int,
        routeProvider: any RouteProvider = MapKitTravelTimeProvider.shared,
        travelTimeProvider: any TravelTimeProvider = MapKitTravelTimeProvider.shared,
        now: @escaping () -> Date = Date.init
    ) {
        self.request = request
        plannedSchedule = schedule
        targetIndex = min(max(startIndex, 1), max(request.waypoints.count - 1, 1))
        self.routeProvider = routeProvider
        calculator = ScheduleCalculator(provider: travelTimeProvider)
        self.now = now
    }

    // MARK: - Abgeleitete Werte

    var targetWaypoint: Waypoint { request.waypoints[targetIndex] }
    var isFinalTarget: Bool { targetIndex == request.waypoints.count - 1 }

    var selectedRoute: RouteOption? {
        routeOptions.first { $0.id == selectedRouteID }
    }

    var maneuverStep: RouteStep? {
        guard let index = progress?.maneuverStepIndex, let steps = activeRoute?.steps, steps.indices.contains(index) else { return nil }
        return steps[index]
    }

    /// Ankunft am aktuellen Ziel nach Live-Verkehr.
    var targetArrival: Date? {
        guard let remaining = progress?.remainingTime ?? activeRoute?.travelTime else { return nil }
        return now().addingTimeInterval(remaining)
    }

    var projectedFinalArrival: Date? {
        targetArrival?.addingTimeInterval(remainingTailDuration)
    }

    /// Abweichung der prognostizierten Endankunft vom Plan (positiv = später). Im Ankunftsmodus
    /// gegen die Wunschankunft, sodass der Puffer Verspätungen zunächst auffängt.
    var delay: TimeInterval? {
        guard let projectedFinalArrival, let plannedSchedule,
              let reference = plannedSchedule.targetArrival ?? plannedSchedule.finalArrival else { return nil }
        return projectedFinalArrival.timeIntervalSince(reference)
    }

    // MARK: - Ablauf

    func handle(_ fix: LocationFix) async {
        lastFix = fix
        switch phase {
        case .locating:
            guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= maximumStartAccuracy else { return }
            await loadRoutes()
        case .guiding:
            await updateGuidance(with: fix)
        default:
            break
        }
        // Nach Ansage und Vorab-Rendern: Bemerkungen haben immer den Vortritt verloren.
        deliverPendingRemark()
        prefetchRemarks()
    }

    func startGuidance() async {
        guard phase == .choosingRoute, let route = selectedRoute else { return }
        activate(route)
        phase = .guiding
        announcer?.announce("Route zu \(targetWaypoint.name) gestartet.")
        remark(on: .started(routeDistance: route.distance, travelTime: route.travelTime))
        await updateProjection()
    }

    func acceptFasterRoute() async {
        guard phase == .guiding, let offer = fasterRouteOffer else { return }
        activate(offer.route)
        announcer?.announce("Schnellere Route übernommen.")
        remark(on: .fasterRouteAccepted)
        await updateProjection()
    }

    func dismissFasterRoute() {
        if let offer = fasterRouteOffer { dismissedRouteNames.insert(offer.route.name) }
        fasterRouteOffer = nil
    }

    func continueToNextStop() async {
        guard case let .arrived(index) = phase, index + 1 < request.waypoints.count else { return }
        targetIndex = index + 1
        resetLeg()
        phase = .locating
        if lastFix != nil { await loadRoutes() }
    }

    func retry() async {
        phase = .locating
        if lastFix != nil { await loadRoutes() }
    }

    // MARK: - Routen

    private func loadRoutes() async {
        guard let origin = lastFix?.coordinate else { return }
        phase = .loadingRoutes
        let target = targetIndex
        do {
            let options = try await fetchRoutes(from: origin)
            guard phase == .loadingRoutes, target == targetIndex else { return }
            routeOptions = options
            selectedRouteID = options.first?.id
            phase = .choosingRoute
            prefetchRouteStart(options.first)
            prefetchRemarks()
        } catch is CancellationError {
            return
        } catch {
            guard phase == .loadingRoutes else { return }
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func fetchRoutes(from origin: Coordinate) async throws -> [RouteOption] {
        lastRouteRequest = now()
        let target = targetWaypoint
        let options: [RouteOption]
        do {
            options = try await routeProvider.routes(from: origin, to: target.coordinate, departure: now(), preferences: request.preferences)
        } catch RoutingError.routeNotFound {
            throw RoutingError.noRoute(from: "deinem Standort", to: target.name)
        }
        guard !options.isEmpty else { throw RoutingError.noRoute(from: "deinem Standort", to: target.name) }
        return options.sorted { $0.travelTime < $1.travelTime }
    }

    private func activate(_ route: RouteOption) {
        activeRoute = route
        tracker = RouteTracker(route: route)
        fasterRouteOffer = nil
        if let lastFix { updateProgress(with: lastFix) }
    }

    private func resetLeg() {
        routeOptions = []
        selectedRouteID = nil
        activeRoute = nil
        tracker = nil
        progress = nil
        fasterRouteOffer = nil
        dismissedRouteNames = []
    }

    // MARK: - Führung

    private func updateGuidance(with fix: LocationFix) async {
        guard let progress = updateProgress(with: fix) else { return }
        if progress.hasArrived {
            arrive()
            return
        }
        // Erst ansagen, dann vorab rendern: Eine fällige Ansage bekommt den Renderer zuerst.
        announceIfNeeded(progress, speed: fix.speed)
        prefetchUpcomingAnnouncements()
        backseatDriver?.checkLongTrip()

        guard !isRequestingRoute else { return }
        let sinceLastRequest = lastRouteRequest.map { now().timeIntervalSince($0) } ?? .infinity
        if progress.isOffRoute {
            if sinceLastRequest >= rerouteSpacing { await reroute(from: fix.coordinate) }
        } else if sinceLastRequest >= refreshInterval {
            await refresh(from: fix.coordinate)
        }
    }

    @discardableResult
    private func updateProgress(with fix: LocationFix) -> RouteProgress? {
        guard var tracker else { return nil }
        let progress = tracker.update(with: fix.coordinate, accuracy: fix.horizontalAccuracy)
        self.tracker = tracker
        self.progress = progress
        return progress
    }

    /// Neuberechnung nach Verlassen der Route: die schnellste neue Route ohne Rückfrage übernehmen.
    private func reroute(from origin: Coordinate) async {
        isRequestingRoute = true
        isRerouting = true
        defer {
            isRequestingRoute = false
            isRerouting = false
        }
        announcer?.announce("Route wird neu berechnet.")
        let target = targetIndex
        guard let options = try? await fetchRoutes(from: origin),
              phase == .guiding, target == targetIndex,
              let fastest = options.first else { return }
        activate(fastest)
        // Erst nach der neuen Route melden: Zugestellt wird, sobald deren nächstes Manöver weit genug weg ist.
        backseatDriver?.register(.rerouted)
        await updateProjection()
    }

    /// Regelmäßige Abfrage mit aktuellem Verkehr: Fahrzeit der gefahrenen Route auffrischen
    /// und eine deutlich schnellere Alternative anbieten oder direkt übernehmen.
    private func refresh(from origin: Coordinate) async {
        guard let current = activeRoute else { return }
        isRequestingRoute = true
        defer { isRequestingRoute = false }
        let target = targetIndex
        guard let options = try? await fetchRoutes(from: origin),
              phase == .guiding, target == targetIndex, activeRoute?.id == current.id else { return }

        let matched = Self.route(matching: current, in: options)
        if let matched { activate(matched) }

        let reference = matched?.travelTime ?? progress?.remainingTime ?? current.travelTime
        if offersFasterRoutes, let fastest = options.first, fastest.id != matched?.id, !dismissedRouteNames.contains(fastest.name) {
            let saving = reference - fastest.travelTime
            if saving >= minimumTimeSaving, saving >= reference * minimumRelativeSaving {
                if acceptsFasterRoutesAutomatically {
                    activate(fastest)
                    announcer?.announce("Schnellere Route übernommen, \(Self.spokenMinutes(saving)) gespart.")
                    backseatDriver?.register(.fasterRouteAccepted)
                } else {
                    fasterRouteOffer = FasterRouteOffer(route: fastest, timeSaved: saving)
                }
            }
        }
        await updateProjection()
    }

    private func arrive() {
        let name = targetWaypoint.name
        tracker = nil
        progress = nil
        activeRoute = nil
        fasterRouteOffer = nil
        if isFinalTarget {
            phase = .finished
            announcer?.announce("Du hast dein Ziel \(name) erreicht.")
            backseatDriver?.register(.reachedDestination)
        } else {
            phase = .arrived(stopIndex: targetIndex)
            announcer?.announce("Du hast \(name) erreicht.")
            backseatDriver?.register(.reachedStop)
        }
    }

    /// Prognose für die restlichen Stopps: ab der Live-Ankunft am aktuellen Ziel plus Aufenthalt
    /// vorwärts rechnen. Gespeichert wird nur die Dauer, damit die Prognose mit der Live-ETA mitläuft.
    private func updateProjection() async {
        guard !isFinalTarget, let arrival = targetArrival else {
            remainingTailDuration = 0
            return
        }
        let target = targetIndex
        let remaining = Array(request.waypoints[target...])
        let departure = arrival.addingTimeInterval(remaining[0].stayDuration)
        guard let schedule = try? await calculator.forward(remaining, departure: departure, preferences: request.preferences),
              target == targetIndex, let finalArrival = schedule.finalArrival else { return }
        remainingTailDuration = finalArrival.timeIntervalSince(arrival)
    }

    // MARK: - Ansagen

    /// Ansagestufen je Manöver: 1 = ca. 1 km vorher, 2 = ca. 300 m vorher, 3 = jetzt.
    /// Jede Stufe wird höchstens einmal angesagt; nach einem Refresh nicht erneut, weil
    /// die Zuordnung über den Anweisungstext statt über den Step-Index läuft.
    private func announceIfNeeded(_ progress: RouteProgress, speed: Double) {
        guard let step = maneuverStep, !step.instructions.isEmpty else { return }
        let distance = progress.distanceToManeuver
        let nowRadius = max(40, speed * 4)
        let stage: Int
        if distance <= nowRadius {
            stage = 3
        } else if distance <= 300 {
            stage = 2
        } else if distance <= 1000 {
            stage = 1
        } else {
            return
        }
        if let lastAnnouncement, lastAnnouncement.instruction == step.instructions, lastAnnouncement.stage >= stage {
            return
        }
        lastAnnouncement = (step.instructions, stage)

        switch stage {
        case 3: announcer?.announce(step.instructions, urgency: .immediate)
        default: announcer?.announce("In \(Self.spokenDistance(distance)): \(step.instructions)", urgency: .normal)
        }
        // Nur nach der 1-km-Vorankündigung; Stufe 2 und 3 sind dem Manöver zu nah.
        if stage == 1 { backseatDriver?.register(.stageOneAnnounced) }
    }

    /// Feste Sätze, die jederzeit kommen können und deshalb ebenfalls vorab gerendert werden.
    nonisolated static let standingAnnouncements = ["Route wird neu berechnet.", "Schnellere Route übernommen."]

    /// Meldet bei jedem neuen Manöver die noch kommenden Ansagen des aktuellen und des nächsten
    /// Manövers, damit sie ohne Render-Verzögerung kommen. Läuft nach `announceIfNeeded`, damit
    /// eine sofort fällige Ansage den Renderer zuerst bekommt; deren Stufe wird ausgelassen.
    private func prefetchUpcomingAnnouncements() {
        guard let route = activeRoute, let index = progress?.maneuverStepIndex else { return }
        if let lastPrefetch, lastPrefetch.routeID == route.id, lastPrefetch.stepIndex == index { return }
        lastPrefetch = (route.id, index)
        registerLongStretchIfNeeded(route: route)
        let upcoming = route.steps.indices.filter { $0 >= index }.prefix(2).map { route.steps[$0].instructions }
        var texts: [String] = []
        for (offset, instruction) in upcoming.enumerated() where !instruction.isEmpty {
            var announced = 0
            if offset == 0, let lastAnnouncement, lastAnnouncement.instruction == instruction {
                announced = lastAnnouncement.stage
            }
            texts += Self.announcementTexts(for: instruction, after: announced)
        }
        announcer?.prefetch(texts + Self.standingAnnouncements)
    }

    /// Während der Routenwahl: Startsatz und erste Manöver der vorausgewählten Route.
    private func prefetchRouteStart(_ route: RouteOption?) {
        let instructions = route?.steps.map(\.instructions).filter { !$0.isEmpty }.prefix(2) ?? []
        announcer?.prefetch(["Route zu \(targetWaypoint.name) gestartet."] + instructions.flatMap { Self.announcementTexts(for: $0) })
    }

    /// Texte der Ansagestufen nach `stage` in zeitlicher Reihenfolge (1 km, 300 m, jetzt), mit
    /// dem Abstand, der beim Erreichen der Stufe gesprochen wird.
    nonisolated static func announcementTexts(for instruction: String, after stage: Int = 0) -> [String] {
        let all = [
            "In \(spokenDistance(1000)): \(instruction)",
            "In \(spokenDistance(300)): \(instruction)",
            instruction,
        ]
        return Array(all.dropFirst(min(max(stage, 0), all.count)))
    }

    /// Tatsächlicher Abstand, gerundet wie gesprochen (unter 1 km auf 50 m, darüber auf 100 m).
    /// Feste Angaben wie „In 300 Metern“ stimmten nicht, wenn die Stufe erst später erreicht wurde.
    nonisolated static func spokenDistance(_ meters: Double) -> String {
        if meters >= 950 {
            let kilometers = (meters / 100).rounded() / 10
            if kilometers == 1 { return "einem Kilometer" }
            return "\(kilometers.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "de_DE")))) Kilometern"
        }
        let rounded = max(50, Int((meters / 50).rounded()) * 50)
        return "\(rounded) Metern"
    }

    nonisolated static func spokenMinutes(_ interval: TimeInterval) -> String {
        let minutes = max(1, Int((interval / 60).rounded()))
        return minutes == 1 ? "eine Minute" : "\(minutes) Minuten"
    }

    // MARK: - Bissiger Beifahrer

    /// Meldet ein Ereignis und stellt eine daraus entstandene Bemerkung zu, sobald es sicher ist.
    private func remark(on event: BackseatEvent) {
        guard let backseatDriver else { return }
        backseatDriver.register(event)
        deliverPendingRemark()
        prefetchRemarks()
    }

    /// Die Stummschaltung wurde aufgehoben.
    func handleUnmute() {
        guard phase == .guiding else { return }
        remark(on: .unmuted)
    }

    /// Die Fahrt wird vorzeitig beendet. Die Bemerkung kommt sofort oder gar nicht: Danach wird die
    /// Stimme entladen. Es folgt kein Manöver mehr, deshalb gilt kein Mindestabstand.
    func handleCancellation() {
        guard phase == .guiding, let backseatDriver, let announcer else { return }
        guard backseatDriver.register(.cancelled), let text = backseatDriver.pendingText() else { return }
        if announcer.remark(text) {
            backseatDriver.markDelivered()
        } else {
            backseatDriver.abandonPending(.notPlayable)
        }
    }

    /// Versucht, die ausstehende Bemerkung zuzustellen. Während der Führung nur, wenn das nächste
    /// Manöver weit genug weg ist und für dieses Manöver noch keine 300-m- oder Jetzt-Ansage kam.
    private func deliverPendingRemark() {
        guard let backseatDriver, backseatDriver.pending != nil, let announcer else { return }
        switch phase {
        case .guiding, .arrived, .finished: break
        default: return
        }
        // Zuerst den Text holen: Das prüft auch die Zustellfrist.
        guard let text = backseatDriver.pendingText() else { return }
        if phase == .guiding, backseatDriver.pendingNeedsManeuverGap, !hasRemarkGap {
            backseatDriver.noteGateClosed()
            return
        }
        if announcer.remark(text) {
            backseatDriver.markDelivered()
        } else {
            backseatDriver.noteNotReady()
        }
    }

    /// Sicherheitsabstand zum nächsten Manöver für Bemerkungen während der Führung.
    private var hasRemarkGap: Bool {
        guard let progress, !progress.isOffRoute, !isRerouting else { return false }
        if let step = maneuverStep, let lastAnnouncement, lastAnnouncement.instruction == step.instructions, lastAnnouncement.stage >= 2 {
            return false
        }
        return BackseatDriver.hasManeuverGap(distance: progress.distanceToManeuver, speed: lastFix?.speed ?? 0)
    }

    /// Neuer Abschnitt, auf dem lange kein Manöver kommt.
    private func registerLongStretchIfNeeded(route: RouteOption) {
        guard let backseatDriver, let progress, route.distance > 0 else { return }
        let distance = progress.distanceToManeuver
        let duration = distance * route.travelTime / route.distance
        guard distance >= BackseatDriver.longStretchDistance || duration >= BackseatDriver.longStretchDuration else { return }
        backseatDriver.register(.longStretch)
    }

    /// Meldet die wahrscheinlich nächsten Bemerkungen zum Vorab-Rendern, nur wenn sie sich ändern
    /// (z. B. neue Viertelstunde in `{dauer}`). Der Abbruch-Satz hat einen eigenen Platz.
    private func prefetchRemarks() {
        guard let backseatDriver, let announcer else { return }
        let texts: [String]
        var reserved: String?
        switch phase {
        case .choosingRoute:
            let route = selectedRoute ?? routeOptions.first
            texts = route.flatMap { backseatDriver.predictedStartText(routeDistance: $0.distance, travelTime: $0.travelTime) }.map { [$0] } ?? []
            reserved = backseatDriver.predictedText(for: .cancelled)
        case .guiding:
            var approaching: RemarkCategory?
            if let remaining = progress?.remainingDistance, remaining < BackseatDriver.arrivalPrefetchDistance {
                approaching = isFinalTarget ? backseatDriver.arrivalCategory : .pitstop
            }
            texts = backseatDriver.prefetchCandidates(approaching: approaching)
            reserved = backseatDriver.predictedText(for: .cancelled)
        case .arrived, .finished:
            texts = backseatDriver.pending == nil ? [] : backseatDriver.pendingText().map { [$0] } ?? []
        default:
            return
        }
        if let lastRemarkPrefetch, lastRemarkPrefetch.texts == texts, lastRemarkPrefetch.reserved == reserved { return }
        lastRemarkPrefetch = (texts, reserved)
        announcer.prefetchRemarks(texts, reserved: reserved)
    }

    // MARK: - Hilfsfunktionen

    /// Findet unter neuen Routen jene, die der bisher gefahrenen folgt: Stichproben ihrer Linie
    /// liegen im Mittel nahe an der alten Linie.
    static func route(matching current: RouteOption, in options: [RouteOption], tolerance: Double = 75) -> RouteOption? {
        let scored = options.compactMap { option -> (RouteOption, Double)? in
            let samples = samplePoints(of: option.path, count: 10)
            guard !samples.isEmpty else { return nil }
            let mean = samples.reduce(0) { $0 + Geo.distance(from: $1, toPath: current.path) } / Double(samples.count)
            return (option, mean)
        }
        return scored.filter { $0.1 <= tolerance }.min { $0.1 < $1.1 }?.0
    }

    private static func samplePoints(of path: [Coordinate], count: Int) -> [Coordinate] {
        guard path.count > count else { return path }
        let step = Double(path.count - 1) / Double(count - 1)
        return (0..<count).map { path[Int((Double($0) * step).rounded())] }
    }
}
