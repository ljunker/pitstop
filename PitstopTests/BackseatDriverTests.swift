import Foundation
import Testing
@testable import Pitstop

/// Zufall zum Einstellen: liefert immer `value`, außer es stehen Werte in `queue` an.
private final class TestRandom {
    var value: Double
    var queue: [Double] = []
    init(_ value: Double = 0) { self.value = value }
    func next() -> Double { queue.isEmpty ? value : queue.removeFirst() }
}

private final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(by seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// 18. Dezember 2026 war ein Freitag.
private func date(day: Int = 18, hour: Int, minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private let testPool: [RemarkCategory: [String]] = {
    var pool: [RemarkCategory: [String]] = [:]
    for category in RemarkCategory.allCases {
        pool[category] = (1...5).map { "\(category.rawValue) Satz \($0)." }
    }
    pool[.reroute] = ["Nummer {nummer}.", "Schon {anzahl}.", "Seit {dauer} unterwegs.", "Neu eins.", "Neu zwei."]
    return pool
}()

@MainActor
@Suite("Bissiger Beifahrer")
struct BackseatDriverTests {
    private func makeDriver(
        pool: [RemarkCategory: [String]] = testPool,
        defaults: UserDefaults? = nil,
        clock: TestClock = TestClock(date(hour: 10)),
        random: TestRandom = TestRandom(),
        tuning: BackseatDriver.Tuning = .chatty
    ) -> BackseatDriver {
        let driver = BackseatDriver(pool: pool, defaults: defaults, now: { clock.now }, random: { random.next() }, calendar: utc, tuning: tuning)
        driver.startTrip()
        return driver
    }

    // MARK: Sicherheitsabstand

    @Test("Bemerkungen nur mit mindestens 300 m und 20 s bis zum nächsten Manöver")
    func maneuverGap() {
        #expect(BackseatDriver.hasManeuverGap(distance: 1000, speed: 14))
        #expect(BackseatDriver.hasManeuverGap(distance: 300, speed: 10))
        #expect(!BackseatDriver.hasManeuverGap(distance: 299, speed: 1))
        // Auf der Autobahn sind 500 m nur 14 Sekunden.
        #expect(!BackseatDriver.hasManeuverGap(distance: 500, speed: 36))
        // Im Stand wird mit Schrittgeschwindigkeit gerechnet, nicht mit unendlich viel Zeit.
        #expect(BackseatDriver.hasManeuverGap(distance: 300, speed: 0))
    }

    @Test("Ankunft und Abbruch brauchen keinen Abstand zum Manöver, alles andere schon")
    func gateExemptions() {
        let exempt = RemarkCategory.allCases.filter { !$0.needsManeuverGap }
        #expect(Set(exempt) == [.pitstop, .arrival, .arrivalAfterChaos, .cancelled])
    }

    // MARK: Häufigkeit

    @Test("Der Zufall entscheidet je Ereignis")
    func chance() {
        let random = TestRandom(0.99)
        let driver = makeDriver(random: random, tuning: .standard)
        #expect(!driver.register(.stageOneAnnounced))
        #expect(driver.statistics.categories[.afterStageOne]?.dropped[.chance] == 1)
        random.value = 0.1
        #expect(driver.register(.stageOneAnnounced))
    }

    @Test("Mindestabstand zwischen zwei Bemerkungen, kürzer bei Neuberechnung und Ankunft")
    func spacing() {
        let clock = TestClock(date(hour: 10))
        var tuning = BackseatDriver.Tuning.chatty
        tuning.minimumSpacing = 120
        tuning.reducedSpacing = 45
        let driver = makeDriver(clock: clock, tuning: tuning)

        #expect(driver.register(.stageOneAnnounced))
        #expect(driver.pendingText() != nil)
        driver.markDelivered()

        clock.advance(by: 60)
        #expect(!driver.register(.longStretch))
        #expect(driver.statistics.categories[.longStretch]?.dropped[.spacing] == 1)
        #expect(driver.register(.rerouted))
        driver.markDelivered()

        clock.advance(by: 30)
        #expect(!driver.register(.reachedDestination))
        clock.advance(by: 20)
        #expect(driver.register(.reachedDestination))
        driver.markDelivered()

        clock.advance(by: 121)
        #expect(driver.register(.longStretch))
    }

    @Test("Ausstehende Bemerkung läuft ab und verbraucht ihren Satz nicht")
    func expiry() {
        let clock = TestClock(date(hour: 10))
        let driver = makeDriver(clock: clock)
        #expect(driver.register(.longStretch))
        let text = driver.pendingText()
        #expect(text != nil)

        clock.advance(by: driver.tuning.deliveryWindow + 1)
        #expect(driver.pendingText() == nil)
        #expect(driver.pending == nil)
        #expect(driver.statistics.categories[.longStretch]?.expired == 1)
        #expect(driver.predictedText(for: .longStretch) == text)
    }

    @Test("Wichtigere Bemerkungen ersetzen ausstehende, unwichtigere warten nicht")
    func priority() {
        let driver = makeDriver()
        #expect(driver.register(.stageOneAnnounced))
        #expect(driver.register(.rerouted))
        #expect(driver.pending?.category == .reroute)
        #expect(driver.statistics.categories[.afterStageOne]?.dropped[.superseded] == 1)

        #expect(!driver.register(.longStretch))
        #expect(driver.statistics.categories[.longStretch]?.dropped[.busy] == 1)
        #expect(driver.register(.reachedDestination))
        #expect(driver.pending?.category == .arrival)
    }

    @Test("Eskalation: erste, zweite, dritte bis vierte, ab fünfte Neuberechnung")
    func escalation() {
        let categories = (1...7).map(BackseatDriver.rerouteCategory(for:))
        #expect(categories == [.reroute, .rerouteSecond, .rerouteThird, .rerouteThird, .rerouteMany, .rerouteMany, .rerouteMany])

        let driver = makeDriver()
        for _ in 0..<3 {
            driver.register(.rerouted)
            driver.markDelivered()
        }
        #expect(driver.rerouteCount == 3)
        #expect(driver.arrivalCategory == .arrivalAfterChaos)
    }

    @Test("Debug-Modus: jedes Ereignis wird kommentiert, ohne Mindestabstand")
    func chattyTuning() {
        let driver = makeDriver(random: TestRandom(0.999), tuning: .chatty)
        for _ in 0..<5 {
            #expect(driver.register(.longStretch))
            driver.markDelivered()
        }
        #expect(driver.statistics.delivered == 5)
    }

    // MARK: Shuffle-Bag

    @Test("Kein Satz wiederholt sich, bevor der Pool der Kategorie durch ist")
    func shuffleBag() {
        let random = TestRandom()
        let driver = makeDriver(random: random)
        var seen: [String] = []
        for round in 0..<40 {
            random.value = Double(round % 7) / 7
            #expect(driver.register(.longStretch))
            seen.append(driver.pendingText() ?? "")
            driver.markDelivered()
        }
        for start in stride(from: 0, to: 40, by: 5) {
            #expect(Set(seen[start..<start + 5]).count == 5, "Runde ab \(start)")
        }
        for (a, b) in zip(seen, seen.dropFirst()) {
            #expect(a != b)
        }
    }

    @Test("Mischen mit injiziertem Zufall ist reproduzierbar und vermeidet Wiederholung an der Grenze")
    func shuffleIsDeterministic() {
        let a = ShuffleBag.shuffled(count: 6, avoidingFirst: nil) { 0.3 }
        let b = ShuffleBag.shuffled(count: 6, avoidingFirst: nil) { 0.3 }
        #expect(a == b)
        #expect(Set(a) == Set(0..<6))
        let next = ShuffleBag.shuffled(count: 6, avoidingFirst: a.first) { 0.3 }
        #expect(next.first != a.first)
    }

    @Test("Bags überdauern App-Starts; ein geänderter Pool setzt nur seine Kategorie zurück")
    func persistence() throws {
        let defaults = try #require(UserDefaults(suiteName: "BackseatDriverTests-\(UUID())"))
        let driver = makeDriver(defaults: defaults, random: TestRandom(0.4))
        driver.register(.longStretch)
        driver.markDelivered()
        driver.register(.fasterRouteAccepted)
        driver.markDelivered()
        let nextLongStretch = driver.predictedText(for: .longStretch)
        let nextFaster = driver.predictedText(for: .fasterRoute)

        let restarted = makeDriver(defaults: defaults, random: TestRandom(0.9))
        #expect(restarted.predictedText(for: .longStretch) == nextLongStretch)
        #expect(restarted.predictedText(for: .fasterRoute) == nextFaster)

        var changed = testPool
        changed[.longStretch] = ["Ganz neu."]
        let updated = makeDriver(pool: changed, defaults: defaults, random: TestRandom(0.9))
        #expect(updated.predictedText(for: .longStretch) == "Ganz neu.")
        #expect(updated.predictedText(for: .fasterRoute) == nextFaster)
    }

    @Test("Fingerabdruck ist stabil und erkennt Änderungen")
    func fingerprint() {
        let pool = ["Eins.", "Zwei."]
        #expect(BackseatDriver.fingerprint(of: pool) == BackseatDriver.fingerprint(of: pool))
        #expect(BackseatDriver.fingerprint(of: pool) != BackseatDriver.fingerprint(of: ["Eins.", "Zwei!"]))
        #expect(BackseatDriver.fingerprint(of: ["a", "bc"]) != BackseatDriver.fingerprint(of: ["ab", "c"]))
    }

    // MARK: Kategorien beim Start

    @Test("Start: kurze und lange Fahrt haben Vorrang, sonst Uhrzeit oder allgemein")
    func startCategories() {
        let clock = TestClock(date(hour: 23))
        let random = TestRandom(0)
        let driver = makeDriver(clock: clock, random: random)

        driver.register(.started(routeDistance: 1500, travelTime: 300))
        #expect(driver.pending?.category == .shortTrip)
        driver.markDelivered()
        driver.register(.started(routeDistance: 90_000, travelTime: 4000))
        #expect(driver.pending?.category == .longTripStart)
        driver.markDelivered()
        // Würfel 0 < Anteil 0,5: die Uhrzeit wird kommentiert.
        driver.register(.started(routeDistance: 10_000, travelTime: 900))
        #expect(driver.pending?.category == .lateNight)
        driver.markDelivered()

        let midday = makeDriver(clock: TestClock(date(hour: 11)))
        midday.register(.started(routeDistance: 10_000, travelTime: 900))
        #expect(midday.pending?.category == .start)
    }

    @Test("Vorab gerenderter Startsatz ist der, der beim Start gezogen wird")
    func predictedStartMatches() {
        let random = TestRandom(0.3)
        let driver = makeDriver(clock: TestClock(date(hour: 6)), random: random)
        let predicted = driver.predictedStartText(routeDistance: 10_000, travelTime: 900)
        random.value = 0.9
        driver.register(.started(routeDistance: 10_000, travelTime: 900))
        #expect(driver.pendingText() == predicted)
    }

    @Test("Uhrzeit-Kategorien", arguments: [
        (23, 18, RemarkCategory?.some(.lateNight)),
        (3, 18, .lateNight),
        (6, 18, .earlyMorning),
        (17, 18, .rushHour),
        (11, 18, nil),
        (11, 19, .weekend),
        (17, 20, .weekend),
    ])
    func timeOfDay(hour: Int, day: Int, expected: RemarkCategory?) {
        #expect(BackseatDriver.timeOfDayCategory(at: date(day: day, hour: hour), calendar: utc) == expected)
    }

    @Test("Lange Fahrt: alle fünfundvierzig Minuten eine Gelegenheit")
    func longTripInterim() {
        let clock = TestClock(date(hour: 10))
        let driver = makeDriver(clock: clock)
        driver.register(.started(routeDistance: 90_000, travelTime: 4000))
        driver.markDelivered()
        clock.advance(by: 44 * 60)
        driver.checkLongTrip()
        #expect(driver.pending == nil)
        clock.advance(by: 60)
        driver.checkLongTrip()
        #expect(driver.pending?.category == .longTripInterim)
    }

    // MARK: Platzhalter

    @Test("Vorhergesagte Neuberechnung zählt schon die kommende mit")
    func predictedRerouteCount() throws {
        let driver = makeDriver(pool: [.reroute: ["Nummer {nummer}."]])
        #expect(driver.predictedText(for: .reroute) == "Nummer eins.")
        driver.register(.rerouted)
        #expect(driver.pendingText() == "Nummer eins.")
    }

    @Test("Zahlwörter")
    func numberWords() {
        let expected = [0: "null", 1: "eins", 7: "sieben", 12: "zwölf", 16: "sechzehn", 17: "siebzehn", 20: "zwanzig",
                        21: "einundzwanzig", 37: "siebenunddreißig", 100: "hundert", 101: "hunderteins", 230: "zweihundertdreißig"]
        for (number, word) in expected {
            #expect(GermanNumberWords.cardinal(number) == word)
        }
    }

    @Test("Anzahl: null, eins, viele")
    func timesPlaceholder() {
        #expect(RemarkPlaceholders.times(0) == "kein einziges Mal")
        #expect(RemarkPlaceholders.times(1) == "einmal")
        #expect(RemarkPlaceholders.times(7) == "siebenmal")
        #expect(RemarkPlaceholders.times(21) == "einundzwanzigmal")
        #expect(RemarkPlaceholders.times(250) == "unzählige Male")
    }

    @Test("Dauer im Dativ, auf Viertelstunden abgerundet")
    func durationPlaceholder() {
        let cases: [(Double, String)] = [
            (0, "nicht mal einer Viertelstunde"),
            (14, "nicht mal einer Viertelstunde"),
            (15, "einer Viertelstunde"),
            (29.9, "einer Viertelstunde"),
            (30, "einer halben Stunde"),
            (45, "einer Dreiviertelstunde"),
            (60, "einer Stunde"),
            (75, "eineinviertel Stunden"),
            (90, "eineinhalb Stunden"),
            (105, "eindreiviertel Stunden"),
            (120, "zwei Stunden"),
            (150, "zweieinhalb Stunden"),
        ]
        for (minutes, text) in cases {
            #expect(RemarkPlaceholders.spokenDuration(minutes * 60) == text, "\(minutes) min")
        }
    }

    @Test("Uhrzeit als volle Stunde")
    func hourPlaceholder() {
        #expect(RemarkPlaceholders.spokenHour(of: date(hour: 0, minute: 40), calendar: utc) == "Mitternacht")
        #expect(RemarkPlaceholders.spokenHour(of: date(hour: 1, minute: 5), calendar: utc) == "ein Uhr")
        #expect(RemarkPlaceholders.spokenHour(of: date(hour: 23, minute: 59), calendar: utc) == "dreiundzwanzig Uhr")
    }

    // MARK: Statistik

    @Test("Statistik zählt zugestellt, abgelaufen und Verwurfsgründe")
    func statistics() {
        let clock = TestClock(date(hour: 10))
        let driver = makeDriver(clock: clock)
        driver.register(.longStretch)
        driver.noteGateClosed()
        driver.noteNotReady()
        driver.markDelivered()
        driver.register(.fasterRouteAccepted)
        clock.advance(by: 120)
        _ = driver.pendingText()
        driver.register(.unmuted)
        driver.finishTrip()

        let stats = driver.statistics
        #expect(stats.delivered == 1)
        #expect(stats.expired == 1)
        #expect(stats.dropped(.tripEnded) == 1)
        #expect(stats.categories[.longStretch]?.gateClosed == 1)
        #expect(stats.categories[.longStretch]?.notReady == 1)

        driver.startTrip()
        #expect(driver.statistics == BackseatDriver.Statistics())
    }
}
