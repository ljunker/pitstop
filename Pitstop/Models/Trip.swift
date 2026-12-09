import Foundation
import SwiftData
import SwiftUI // für move(fromOffsets:toOffset:) / remove(atOffsets:)

@Model
final class Trip {
    var name: String
    var createdAt: Date
    /// Als String gespeichert, damit SwiftData-Migrationen bei neuen Modi einfach bleiben.
    var planningModeRaw: String
    /// Abfahrtszeit (Vorwärtsplanung) oder Wunsch-Ankunftszeit (Rückwärtsplanung).
    var referenceDate: Date
    /// Puffer in Minuten, der bei der Rückwärtsplanung vor der Wunsch-Ankunft eingeplant wird.
    var bufferMinutes: Int
    /// Vorlagen erscheinen getrennt in der Liste und dienen nur als Ausgangspunkt für neue Trips.
    var isTemplate: Bool = false
    /// Vor der geplanten Abfahrt per Mitteilung erinnern.
    var remindsBeforeDeparture: Bool = false
    /// Stabile Kennung, z. B. für die Mitteilung der Abfahrtserinnerung.
    var uuid: UUID = UUID()

    @Relationship(deleteRule: .cascade, inverse: \Stop.trip)
    var stops: [Stop] = []

    init(name: String, planningMode: PlanningMode = .departure, referenceDate: Date = .now, bufferMinutes: Int = 0) {
        self.name = name
        self.createdAt = .now
        self.planningModeRaw = planningMode.rawValue
        self.referenceDate = referenceDate
        self.bufferMinutes = bufferMinutes
    }

    var planningMode: PlanningMode {
        get { PlanningMode(rawValue: planningModeRaw) ?? .departure }
        set { planningModeRaw = newValue.rawValue }
    }

    /// SwiftData speichert To-many-Beziehungen ungeordnet, daher die explizite Sortierung.
    var sortedStops: [Stop] {
        stops.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Fügt einen Stopp ein. Ab zwei Stopps landen neue Stopps vor dem Ziel (als Zwischenstopp).
    func addStop(_ stop: Stop) {
        var ordered = sortedStops
        let insertIndex = ordered.count >= 2 ? ordered.count - 1 : ordered.count
        ordered.insert(stop, at: insertIndex)
        stops.append(stop)
        applyOrder(ordered)
    }

    func moveStops(fromOffsets source: IndexSet, toOffset destination: Int) {
        var ordered = sortedStops
        ordered.move(fromOffsets: source, toOffset: destination)
        applyOrder(ordered)
    }

    func removeStops(atOffsets offsets: IndexSet, in context: ModelContext) {
        var ordered = sortedStops
        let removed = offsets.map { ordered[$0] }
        ordered.remove(atOffsets: offsets)
        stops.removeAll { stop in removed.contains { $0 === stop } }
        removed.forEach(context.delete)
        applyOrder(ordered)
    }

    /// Ordnet die Stopps neu; `order` enthält die bisherigen Positionen in der neuen Reihenfolge.
    func reorderStops(_ order: [Int]) {
        let current = sortedStops
        guard order.sorted() == Array(current.indices) else { return }
        applyOrder(order.map { current[$0] })
    }

    /// Legt eine Kopie mit eigenen Stopps an und fügt sie in den Kontext ein.
    /// - Parameter reversed: Stopps in umgekehrter Reihenfolge, etwa für die Rückfahrt.
    @discardableResult
    func duplicate(named name: String, reversed: Bool = false, asTemplate: Bool = false, in context: ModelContext) -> Trip {
        let copy = Trip(name: name, planningMode: planningMode, referenceDate: referenceDate, bufferMinutes: bufferMinutes)
        copy.isTemplate = asTemplate
        copy.remindsBeforeDeparture = asTemplate ? false : remindsBeforeDeparture
        // Ein Trip aus einer Vorlage oder einem vergangenen Trip soll nicht in der Vergangenheit liegen.
        if !asTemplate, referenceDate < .now {
            copy.referenceDate = Self.nextOccurrence(ofTimeOf: referenceDate)
        }
        context.insert(copy)

        let source = reversed ? Array(sortedStops.reversed()) : sortedStops
        for (index, stop) in source.enumerated() {
            let isEndpoint = index == 0 || index == source.count - 1
            let newStop = Stop(name: stop.name, subtitle: stop.subtitle, latitude: stop.latitude, longitude: stop.longitude,
                               sortIndex: index, stayDuration: isEndpoint ? 0 : stop.stayDuration)
            copy.stops.append(newStop)
        }
        return copy
    }

    /// Nächster Zeitpunkt ab jetzt mit derselben Uhrzeit wie `date`.
    static func nextOccurrence(ofTimeOf date: Date, after now: Date = .now, calendar: Calendar = .current) -> Date {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return calendar.nextDate(after: now, matching: time, matchingPolicy: .nextTime) ?? now
    }

    private func applyOrder(_ ordered: [Stop]) {
        for (index, stop) in ordered.enumerated() where stop.sortIndex != index {
            stop.sortIndex = index
        }
    }
}
