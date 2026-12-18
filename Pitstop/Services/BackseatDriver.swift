import Foundation
import Observation
import os

// MARK: - Kategorien und Ereignisse

/// Anlass einer Bemerkung. Je Kategorie gibt es einen eigenen Satzpool in `BackseatRemarks`.
nonisolated enum RemarkCategory: String, CaseIterable, Codable, Sendable {
    case start
    case shortTrip
    case longTripStart
    case longTripInterim
    case lateNight
    case earlyMorning
    case rushHour
    case weekend
    case afterStageOne
    case reroute
    case rerouteSecond
    case rerouteThird
    case rerouteMany
    case longStretch
    case fasterRoute
    case pitstop
    case arrival
    case arrivalAfterChaos
    case cancelled
    case unmuted

    /// So viele Sätze muss der Pool mindestens haben, damit der Modus nicht schnell abnutzt.
    var minimumCount: Int {
        switch self {
        case .start, .afterStageOne, .arrival: 40
        case .reroute: 50
        case .longStretch: 30
        case .shortTrip, .fasterRoute, .pitstop, .cancelled: 20
        case .arrivalAfterChaos, .unmuted, .longTripStart, .longTripInterim: 15
        case .lateNight, .earlyMorning, .rushHour, .weekend: 10
        case .rerouteSecond, .rerouteThird, .rerouteMany: 10
        }
    }

    /// Eine ausstehende Bemerkung wird nur von einer mindestens gleich wichtigen ersetzt.
    var priority: Int {
        switch self {
        case .cancelled: 6
        case .arrival, .arrivalAfterChaos, .pitstop: 5
        case .reroute, .rerouteSecond, .rerouteThird, .rerouteMany: 4
        case .fasterRoute, .unmuted: 3
        case .start, .shortTrip, .longTripStart, .lateNight, .earlyMorning, .rushHour, .weekend: 2
        case .afterStageOne, .longStretch, .longTripInterim: 1
        }
    }

    /// Nach diesen Ereignissen folgt kein Manöver mehr; der Mindestabstand zum Manöver entfällt.
    var needsManeuverGap: Bool {
        switch self {
        case .pitstop, .arrival, .arrivalAfterChaos, .cancelled: false
        default: true
        }
    }

    /// Neuberechnung und Ankunft sind am lustigsten und dürfen dichter aufeinander folgen.
    var usesReducedSpacing: Bool {
        switch self {
        case .reroute, .rerouteSecond, .rerouteThird, .rerouteMany, .arrival, .arrivalAfterChaos: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .start: "Start"
        case .shortTrip: "Kurze Fahrt"
        case .longTripStart: "Lange Fahrt, Start"
        case .longTripInterim: "Lange Fahrt, zwischendurch"
        case .lateNight: "Spät nachts"
        case .earlyMorning: "Früh morgens"
        case .rushHour: "Feierabend"
        case .weekend: "Wochenende"
        case .afterStageOne: "Nach Vorankündigung"
        case .reroute: "Neuberechnung"
        case .rerouteSecond: "Neuberechnung, zweite"
        case .rerouteThird: "Neuberechnung, dritte"
        case .rerouteMany: "Neuberechnung, fünfte und mehr"
        case .longStretch: "Lange ohne Manöver"
        case .fasterRoute: "Schnellere Route"
        case .pitstop: "Zwischenstopp"
        case .arrival: "Ziel"
        case .arrivalAfterChaos: "Ziel nach Chaos"
        case .cancelled: "Abbruch"
        case .unmuted: "Ton wieder an"
        }
    }
}

/// Was die Navigation dem Beifahrer meldet.
nonisolated enum BackseatEvent: Equatable, Sendable {
    case started(routeDistance: Double, travelTime: TimeInterval)
    case stageOneAnnounced
    case longStretch
    case longTripInterim
    case rerouted
    case fasterRouteAccepted
    case reachedStop
    case reachedDestination
    case cancelled
    case unmuted
}

// MARK: - Beifahrer

/// Entscheidet, wann der „Bissige Beifahrer“ etwas sagt und was.
///
/// Reine Logik ohne Audio: Zeit und Zufall werden injiziert. Die Navigation meldet Ereignisse
/// (`register`), der Beifahrer legt daraus höchstens eine *ausstehende* Bemerkung an, und die
/// Navigation versucht bei jedem Fix, sie zuzustellen – nur wenn das nächste Manöver weit genug
/// weg ist und die Sprachausgabe sie ohne Verzögerung spielen kann. Läuft die Zustellfrist ab,
/// entfällt sie.
///
/// - Shuffle-Bag je Kategorie: Kein Satz wiederholt sich, bevor der Pool der Kategorie
///   durch ist. Der nächste Satz steht vorab fest, damit genau er vorgerendert werden kann;
///   verbraucht wird er erst bei der Zustellung. Die Bags überdauern Fahrten und App-Starts.
/// - Platzhalter werden beim Ziehen eingesetzt, zeitabhängige grob gerundet, damit der vorab
///   gerenderte Text beim Ziehen noch stimmt.
@Observable
final class BackseatDriver {
    /// Häufigkeit. Werte zwischen 0 und 1 sind Wahrscheinlichkeiten je Ereignis.
    nonisolated struct Tuning: Equatable, Sendable {
        var startChance = 0.5
        var stageOneChance = 0.2
        var longStretchChance = 0.5
        var longTripInterimChance = 0.6
        var rerouteChance = 0.7
        var repeatedRerouteChance = 0.9
        var fasterRouteChance = 0.5
        var pitstopChance = 0.6
        var arrivalChance = 0.8
        var cancelledChance = 0.6
        var unmutedChance = 0.7
        /// Anteil der Starts, bei denen die Uhrzeit kommentiert wird, sofern eine passt.
        var timeOfDayShare = 0.5
        /// Mindestabstand zwischen zwei zugestellten Bemerkungen.
        var minimumSpacing: TimeInterval = 120
        /// Mindestabstand vor Bemerkungen zu Neuberechnung und Ankunft.
        var reducedSpacing: TimeInterval = 45
        /// So lange darf eine Bemerkung auf eine passende Gelegenheit warten.
        var deliveryWindow: TimeInterval = 60

        static let standard = Tuning()

        /// Zum Testen: kommentiert jedes Ereignis, ohne Mindestabstand. Sicherheitsabstand zum
        /// Manöver, Cache-Pflicht und Abbruch durch neue Ansagen gelten unverändert.
        static let chatty = Tuning(
            startChance: 1, stageOneChance: 1, longStretchChance: 1, longTripInterimChance: 1,
            rerouteChance: 1, repeatedRerouteChance: 1, fasterRouteChance: 1, pitstopChance: 1,
            arrivalChance: 1, cancelledChance: 1, unmutedChance: 1,
            minimumSpacing: 0, reducedSpacing: 0
        )

        func chance(for category: RemarkCategory) -> Double {
            switch category {
            case .start, .shortTrip, .longTripStart, .lateNight, .earlyMorning, .rushHour, .weekend: startChance
            case .afterStageOne: stageOneChance
            case .longStretch: longStretchChance
            case .longTripInterim: longTripInterimChance
            case .reroute: rerouteChance
            case .rerouteSecond, .rerouteThird, .rerouteMany: repeatedRerouteChance
            case .fasterRoute: fasterRouteChance
            case .pitstop: pitstopChance
            case .arrival, .arrivalAfterChaos: arrivalChance
            case .cancelled: cancelledChance
            case .unmuted: unmutedChance
            }
        }
    }

    // MARK: Sicherheit (nicht verhandelbar)

    /// Mindestabstand zum nächsten Manöver, damit eine Bemerkung starten darf.
    nonisolated static let minimumManeuverDistance: Double = 300
    /// Mindestzeit bis zum nächsten Manöver, damit eine Bemerkung starten darf.
    nonisolated static let minimumManeuverTime: TimeInterval = 20
    /// Für die Zeitabschätzung gilt mindestens diese Geschwindigkeit (m/s), auch im Stand.
    nonisolated static let minimumAssumedSpeed: Double = 5

    /// Ob das nächste Manöver weit genug weg ist: mindestens 300 m und 20 s.
    nonisolated static func hasManeuverGap(distance: Double, speed: Double) -> Bool {
        let time = distance / max(speed, minimumAssumedSpeed)
        return distance >= minimumManeuverDistance && time >= minimumManeuverTime
    }

    // MARK: Erkennung

    nonisolated static let shortTripDistance: Double = 2000
    nonisolated static let longTripDuration: TimeInterval = 60 * 60
    nonisolated static let longTripInterimInterval: TimeInterval = 45 * 60
    nonisolated static let longStretchDistance: Double = 8000
    nonisolated static let longStretchDuration: TimeInterval = 6 * 60
    /// Ab so vielen Neuberechnungen gilt die Ankunft als Ankunft nach Chaos.
    nonisolated static let chaosRerouteCount = 3
    /// Ab dieser Restdistanz wird die Ankunftsbemerkung vorab gerendert.
    nonisolated static let arrivalPrefetchDistance: Double = 3000
    /// Höchstens so viele wechselnde Bemerkungen werden vorab gerendert.
    nonisolated static let prefetchLimit = 3

    // MARK: Statistik

    nonisolated enum DropReason: String, CaseIterable, Sendable {
        /// Der Zufall hat gegen eine Bemerkung entschieden.
        case chance
        /// Die letzte Bemerkung ist zu kurz her.
        case spacing
        /// Eine mindestens gleich wichtige Bemerkung hat sie ersetzt.
        case superseded
        /// Eine wichtigere Bemerkung stand schon aus.
        case busy
        /// Sofort fällig, aber nicht spielbar (kein Cache-Treffer, Neural-Stimme nicht bereit).
        case notPlayable
        /// Die Fahrt endete, bevor sie zugestellt werden konnte.
        case tripEnded

        var title: String {
            switch self {
            case .chance: "Zufall"
            case .spacing: "Mindestabstand"
            case .superseded: "Ersetzt"
            case .busy: "Andere stand aus"
            case .notPlayable: "Nicht spielbar"
            case .tripEnded: "Fahrt beendet"
            }
        }
    }

    nonisolated struct CategoryStatistics: Equatable, Sendable {
        var delivered = 0
        var expired = 0
        var dropped: [DropReason: Int] = [:]
        /// Zustellversuche, bei denen das Manöver zu nah war.
        var gateClosed = 0
        /// Zustellversuche, bei denen die Sprachausgabe ablehnte (meist: noch nicht im Cache).
        var notReady = 0

        var droppedTotal: Int { dropped.values.reduce(0, +) }
    }

    nonisolated struct Statistics: Equatable, Sendable {
        var categories: [RemarkCategory: CategoryStatistics] = [:]

        var delivered: Int { categories.values.reduce(0) { $0 + $1.delivered } }
        var expired: Int { categories.values.reduce(0) { $0 + $1.expired } }
        func dropped(_ reason: DropReason) -> Int {
            categories.values.reduce(0) { $0 + ($1.dropped[reason] ?? 0) }
        }
    }

    nonisolated struct PendingRemark: Equatable, Sendable {
        var category: RemarkCategory
        var expires: Date
    }

    // MARK: Zustand

    var tuning: Tuning
    /// Statistik der laufenden bzw. letzten Fahrt.
    private(set) var statistics = Statistics()
    private(set) var pending: PendingRemark?
    /// Neuberechnungen dieser Fahrt.
    private(set) var rerouteCount = 0

    @ObservationIgnored private let pool: [RemarkCategory: [String]]
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let random: () -> Double
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var bags: [RemarkCategory: ShuffleBag] = [:]
    @ObservationIgnored private var tripStart: Date?
    @ObservationIgnored private var lastDelivery: Date?
    @ObservationIgnored private var nextInterim: Date?
    /// Einmal je Fahrt gewürfelt, damit vorab gerenderter und gezogener Startsatz übereinstimmen.
    @ObservationIgnored private var startCommentsTime: Bool?

    nonisolated static let defaultsKey = "backseatDriver.bags"
    private static let log = Logger(subsystem: "de.kryptikk.Pitstop", category: "BackseatDriver")

    init(
        pool: [RemarkCategory: [String]] = BackseatRemarks.pool,
        defaults: UserDefaults? = .standard,
        now: @escaping () -> Date = Date.init,
        random: @escaping () -> Double = { Double.random(in: 0..<1) },
        calendar: Calendar = .current,
        tuning: Tuning = .standard
    ) {
        self.pool = pool
        self.defaults = defaults
        self.now = now
        self.random = random
        self.calendar = calendar
        self.tuning = tuning
        bags = loadBags()
    }

    // MARK: - Fahrt

    /// Beginnt eine neue Fahrt: Zähler, Abstände und Statistik zurücksetzen. Die Bags bleiben.
    func startTrip() {
        statistics = Statistics()
        pending = nil
        rerouteCount = 0
        tripStart = nil
        lastDelivery = nil
        nextInterim = nil
        startCommentsTime = nil
    }

    /// Beendet die Fahrt und schreibt eine Zusammenfassung ins Log.
    func finishTrip() {
        if pending != nil { abandonPending(.tripEnded) }
        let stats = statistics
        let dropped = DropReason.allCases.map { "\($0.rawValue) \(stats.dropped($0))" }.joined(separator: ", ")
        Self.log.debug("Fahrt beendet: \(stats.delivered) zugestellt, \(stats.expired) abgelaufen, verworfen: \(dropped, privacy: .public)")
    }

    // MARK: - Ereignisse

    /// Meldet ein Ereignis. Legt mit der Wahrscheinlichkeit der Kategorie eine ausstehende
    /// Bemerkung an, sofern der Mindestabstand eingehalten ist. `true`, wenn eine ansteht.
    @discardableResult
    func register(_ event: BackseatEvent) -> Bool {
        let date = now()
        let category: RemarkCategory
        switch event {
        case let .started(distance, travelTime):
            if tripStart == nil {
                tripStart = date
                nextInterim = date.addingTimeInterval(Self.longTripInterimInterval)
            }
            category = startCategory(routeDistance: distance, travelTime: travelTime)
        case .stageOneAnnounced: category = .afterStageOne
        case .longStretch: category = .longStretch
        case .longTripInterim: category = .longTripInterim
        case .rerouted:
            rerouteCount += 1
            category = Self.rerouteCategory(for: rerouteCount)
        case .fasterRouteAccepted: category = .fasterRoute
        case .reachedStop: category = .pitstop
        case .reachedDestination: category = arrivalCategory
        case .cancelled: category = .cancelled
        case .unmuted: category = .unmuted
        }
        guard !(pool[category] ?? []).isEmpty else { return false }

        guard random() < tuning.chance(for: category) else {
            count(.chance, for: category)
            return false
        }
        if let lastDelivery {
            let spacing = category.usesReducedSpacing ? tuning.reducedSpacing : tuning.minimumSpacing
            if date.timeIntervalSince(lastDelivery) < spacing {
                count(.spacing, for: category)
                return false
            }
        }
        if let current = pending, current.expires > date {
            guard category.priority >= current.category.priority else {
                count(.busy, for: category)
                return false
            }
            count(.superseded, for: current.category)
        } else if let current = pending {
            expire(current)
        }
        pending = PendingRemark(category: category, expires: date.addingTimeInterval(tuning.deliveryWindow))
        return true
    }

    /// Meldet eine lange Fahrt zwischendurch, alle `longTripInterimInterval` ab Fahrtbeginn.
    func checkLongTrip() {
        guard let nextInterim, now() >= nextInterim else { return }
        self.nextInterim = nextInterim.addingTimeInterval(Self.longTripInterimInterval)
        register(.longTripInterim)
    }

    // MARK: - Zustellung

    /// Text der ausstehenden Bemerkung, Platzhalter eingesetzt; `nil` ohne oder nach Ablauf.
    func pendingText() -> String? {
        guard let pending else { return nil }
        guard pending.expires > now() else {
            expire(pending)
            return nil
        }
        return text(for: pending.category, context: context())
    }

    /// Ob die ausstehende Bemerkung den Mindestabstand zum nächsten Manöver braucht.
    var pendingNeedsManeuverGap: Bool { pending?.category.needsManeuverGap ?? true }

    /// Die ausstehende Bemerkung wurde gesprochen: Satz verbrauchen, Abstand ab jetzt.
    func markDelivered() {
        guard let pending else { return }
        consume(pending.category)
        lastDelivery = now()
        update(pending.category) { $0.delivered += 1 }
        self.pending = nil
    }

    func noteGateClosed() {
        guard let pending else { return }
        update(pending.category) { $0.gateClosed += 1 }
    }

    func noteNotReady() {
        guard let pending else { return }
        update(pending.category) { $0.notReady += 1 }
    }

    /// Verwirft die ausstehende Bemerkung; ihr Satz bleibt vorn im Bag.
    func abandonPending(_ reason: DropReason) {
        guard let pending else { return }
        count(reason, for: pending.category)
        self.pending = nil
    }

    // MARK: - Vorab-Rendern

    /// Der Satz, der als Nächstes für diese Kategorie käme, mit vorhergesagtem Kontext.
    func predictedText(for category: RemarkCategory) -> String? {
        var context = context()
        if Self.isReroute(category) { context.rerouteCount = rerouteCount + 1 }
        return text(for: category, context: context)
    }

    /// Startsatz für die gewählte Route, wie er beim Start käme.
    func predictedStartText(routeDistance: Double, travelTime: TimeInterval) -> String? {
        predictedText(for: startCategory(routeDistance: routeDistance, travelTime: travelTime))
    }

    /// Wahrscheinlich nächste Bemerkungen, die wichtigste zuerst, höchstens `prefetchLimit`.
    /// - Parameter approaching: Ankunftskategorie, wenn das Ziel nahe ist.
    func prefetchCandidates(approaching: RemarkCategory?) -> [String] {
        var categories: [RemarkCategory] = []
        if let pending { categories.append(pending.category) }
        categories.append(Self.rerouteCategory(for: rerouteCount + 1))
        categories.append(approaching ?? .afterStageOne)
        categories.append(.longStretch)
        var texts: [String] = []
        for category in categories {
            let text = category == pending?.category ? pendingText() : predictedText(for: category)
            if let text, !texts.contains(text) { texts.append(text) }
        }
        return Array(texts.prefix(Self.prefetchLimit))
    }

    /// Ankunftskategorie für das Endziel nach den bisherigen Neuberechnungen.
    var arrivalCategory: RemarkCategory {
        rerouteCount >= Self.chaosRerouteCount ? .arrivalAfterChaos : .arrival
    }

    /// Ein zufälliger Satz aus dem gesamten Pool mit Beispielwerten, zum Probehören.
    func sample() -> String? {
        let all = RemarkCategory.allCases.flatMap { pool[$0] ?? [] }
        guard !all.isEmpty else { return nil }
        let index = min(Int(random() * Double(all.count)), all.count - 1)
        let context = RemarkContext(rerouteCount: 3, tripDuration: 40 * 60, date: now(), calendar: calendar)
        return RemarkPlaceholders.fill(all[index], context: context)
    }

    // MARK: - Kategorien

    nonisolated static func rerouteCategory(for count: Int) -> RemarkCategory {
        switch count {
        case ...1: .reroute
        case 2: .rerouteSecond
        case 3...4: .rerouteThird
        default: .rerouteMany
        }
    }

    private nonisolated static func isReroute(_ category: RemarkCategory) -> Bool {
        [.reroute, .rerouteSecond, .rerouteThird, .rerouteMany].contains(category)
    }

    /// Kurz- und Langstrecke haben Vorrang, sonst je nach Würfel die Uhrzeit oder der allgemeine Start.
    private func startCategory(routeDistance: Double, travelTime: TimeInterval) -> RemarkCategory {
        if routeDistance < Self.shortTripDistance { return .shortTrip }
        if travelTime > Self.longTripDuration { return .longTripStart }
        guard let timeCategory = Self.timeOfDayCategory(at: now(), calendar: calendar) else { return .start }
        if startCommentsTime == nil { startCommentsTime = random() < tuning.timeOfDayShare }
        return startCommentsTime == true ? timeCategory : .start
    }

    /// Spät nachts (22–5 Uhr), früh morgens (5–7 Uhr), Wochenende, Feierabend (werktags 16–19 Uhr).
    nonisolated static func timeOfDayCategory(at date: Date, calendar: Calendar) -> RemarkCategory? {
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)
        let isWeekend = weekday == 1 || weekday == 7
        if hour >= 22 || hour < 5 { return .lateNight }
        if hour < 7 { return .earlyMorning }
        if isWeekend { return .weekend }
        if (16..<19).contains(hour) { return .rushHour }
        return nil
    }

    // MARK: - Texte

    private func context() -> RemarkContext {
        let date = now()
        return RemarkContext(
            rerouteCount: rerouteCount,
            tripDuration: tripStart.map { date.timeIntervalSince($0) } ?? 0,
            date: date,
            calendar: calendar
        )
    }

    private func text(for category: RemarkCategory, context: RemarkContext) -> String? {
        guard let sentences = pool[category], let bag = bag(for: category) else { return nil }
        return RemarkPlaceholders.fill(sentences[bag.head], context: context)
    }

    // MARK: - Shuffle-Bags

    private func bag(for category: RemarkCategory) -> ShuffleBag? {
        if let bag = bags[category] { return bag }
        guard let sentences = pool[category], !sentences.isEmpty else { return nil }
        let bag = ShuffleBag(fingerprint: Self.fingerprint(of: sentences), count: sentences.count, avoiding: nil, random: random)
        bags[category] = bag
        return bag
    }

    private func consume(_ category: RemarkCategory) {
        guard var bag = bag(for: category) else { return }
        bag.advance(random: random)
        bags[category] = bag
        saveBags()
    }

    private func loadBags() -> [RemarkCategory: ShuffleBag] {
        guard let data = defaults?.data(forKey: Self.defaultsKey),
              let stored = try? JSONDecoder().decode([String: ShuffleBag].self, from: data) else { return [:] }
        var result: [RemarkCategory: ShuffleBag] = [:]
        for (key, bag) in stored {
            // Ein geänderter Pool (Update) macht gespeicherte Indizes wertlos: nur diesen Bag neu mischen.
            guard let category = RemarkCategory(rawValue: key), let sentences = pool[category],
                  bag.isValid(fingerprint: Self.fingerprint(of: sentences), count: sentences.count) else { continue }
            result[category] = bag
        }
        return result
    }

    private func saveBags() {
        guard let defaults else { return }
        let stored = Dictionary(uniqueKeysWithValues: bags.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    /// Stabiler Fingerabdruck eines Pools (FNV-1a, 64 Bit). `hashValue` ändert sich je App-Start.
    nonisolated static func fingerprint(of sentences: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in sentences.joined(separator: "\u{1F}").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    // MARK: - Statistik

    private func expire(_ remark: PendingRemark) {
        update(remark.category) { $0.expired += 1 }
        if pending == remark { pending = nil }
    }

    private func count(_ reason: DropReason, for category: RemarkCategory) {
        update(category) { $0.dropped[reason, default: 0] += 1 }
    }

    private func update(_ category: RemarkCategory, _ change: (inout CategoryStatistics) -> Void) {
        change(&statistics.categories[category, default: CategoryStatistics()])
    }
}

// MARK: - Shuffle-Bag

/// Reihenfolge der Sätze einer Kategorie. Jeder Satz kommt einmal dran, dann wird neu gemischt.
nonisolated struct ShuffleBag: Codable, Equatable, Sendable {
    var fingerprint: String
    var order: [Int]
    var position: Int

    init(fingerprint: String, count: Int, avoiding last: Int?, random: () -> Double) {
        self.fingerprint = fingerprint
        order = Self.shuffled(count: count, avoidingFirst: last, random: random)
        position = 0
    }

    var head: Int { order[position] }

    mutating func advance(random: () -> Double) {
        let last = head
        position += 1
        if position >= order.count {
            order = Self.shuffled(count: order.count, avoidingFirst: last, random: random)
            position = 0
        }
    }

    func isValid(fingerprint: String, count: Int) -> Bool {
        self.fingerprint == fingerprint && order.count == count && order.indices.contains(position)
            && Set(order) == Set(0..<count)
    }

    /// Fisher-Yates mit injiziertem Zufall; an der Grenze zweier Runden keine Wiederholung.
    static func shuffled(count: Int, avoidingFirst last: Int?, random: () -> Double) -> [Int] {
        var order = Array(0..<count)
        for index in stride(from: count - 1, to: 0, by: -1) {
            let other = min(Int(random() * Double(index + 1)), index)
            order.swapAt(index, other)
        }
        if count > 1, let last, order.first == last {
            order.swapAt(0, 1)
        }
        return order
    }
}

// MARK: - Platzhalter

/// Werte, die beim Ziehen in Platzhalter eingesetzt werden.
nonisolated struct RemarkContext: Sendable {
    var rerouteCount: Int
    var tripDuration: TimeInterval
    var date: Date
    var calendar: Calendar
}

/// Platzhalter in Bemerkungen, ausgeschrieben und grammatisch passend eingesetzt.
///
/// - `{anzahl}`: „kein einziges Mal“, „einmal“, „siebenmal“ – Neuberechnungen dieser Fahrt.
/// - `{nummer}`: „null“, „eins“, „sieben“ – für „Nummer {nummer}“.
/// - `{dauer}`: bisherige Fahrzeit im Dativ, auf Viertelstunden abgerundet; nur nach „nach“ oder „seit“.
/// - `{uhrzeit}`: volle Stunde, abgerundet („dreiundzwanzig Uhr“, „Mitternacht“); nur nach „nach“.
nonisolated enum RemarkPlaceholders {
    static let count = "{anzahl}"
    static let number = "{nummer}"
    static let duration = "{dauer}"
    static let time = "{uhrzeit}"
    static let all = [count, number, duration, time]
    /// Wörter, nach denen `{dauer}` bzw. `{uhrzeit}` stehen dürfen, damit der Dativ passt.
    static let durationPrepositions: Set<String> = ["nach", "seit"]
    static let timePrepositions: Set<String> = ["nach"]

    static func fill(_ template: String, context: RemarkContext) -> String {
        guard template.contains("{") else { return template }
        return template
            .replacingOccurrences(of: count, with: times(context.rerouteCount))
            .replacingOccurrences(of: number, with: GermanNumberWords.cardinal(context.rerouteCount))
            .replacingOccurrences(of: duration, with: spokenDuration(context.tripDuration))
            .replacingOccurrences(of: time, with: spokenHour(of: context.date, calendar: context.calendar))
    }

    /// „kein einziges Mal“, „einmal“, „zweimal“, „einundzwanzigmal“; ab hundert „unzählige Male“.
    static func times(_ count: Int) -> String {
        switch count {
        case ...0: "kein einziges Mal"
        case 1: "einmal"
        case 100...: "unzählige Male"
        default: GermanNumberWords.cardinal(count) + "mal"
        }
    }

    /// Dativ, auf Viertelstunden abgerundet: „nicht mal einer Viertelstunde“, „einer halben Stunde“,
    /// „eineinhalb Stunden“, „zwei Stunden“.
    static func spokenDuration(_ interval: TimeInterval) -> String {
        let quarters = max(0, Int(interval / (15 * 60)))
        let hours = quarters / 4
        let rest = quarters % 4
        if hours == 0 {
            return ["nicht mal einer Viertelstunde", "einer Viertelstunde", "einer halben Stunde", "einer Dreiviertelstunde"][rest]
        }
        let prefix = hours == 1 ? "ein" : GermanNumberWords.cardinal(hours)
        switch rest {
        case 0: return hours == 1 ? "einer Stunde" : "\(GermanNumberWords.cardinal(hours)) Stunden"
        case 1: return "\(prefix)einviertel Stunden"
        case 2: return "\(prefix)einhalb Stunden"
        default: return "\(prefix)dreiviertel Stunden"
        }
    }

    /// Volle Stunde, abgerundet: „Mitternacht“, „ein Uhr“, „dreiundzwanzig Uhr“.
    static func spokenHour(of date: Date, calendar: Calendar) -> String {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 0: return "Mitternacht"
        case 1: return "ein Uhr"
        default: return "\(GermanNumberWords.cardinal(hour)) Uhr"
        }
    }
}

/// Deutsche Zahlwörter, damit die Sprachausgabe keine Ziffern vorlesen muss.
nonisolated enum GermanNumberWords {
    private static let units = ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun",
                                "zehn", "elf", "zwölf", "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
    private static let tens = ["", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"]

    /// Grundzahl von 0 bis 999; darüber Ziffern (kommt in Bemerkungen nicht vor).
    static func cardinal(_ number: Int) -> String {
        switch number {
        case ..<0: return "minus " + cardinal(-number)
        case 0..<20: return units[number]
        case 20..<100:
            let unit = number % 10
            let ten = tens[number / 10]
            guard unit > 0 else { return ten }
            return (unit == 1 ? "ein" : units[unit]) + "und" + ten
        case 100..<1000:
            let hundreds = number / 100
            let rest = number % 100
            let head = (hundreds == 1 ? "" : units[hundreds]) + "hundert"
            return rest == 0 ? head : head + cardinal(rest)
        default:
            return String(number)
        }
    }
}
