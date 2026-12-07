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

    private func applyOrder(_ ordered: [Stop]) {
        for (index, stop) in ordered.enumerated() where stop.sortIndex != index {
            stop.sortIndex = index
        }
    }
}
