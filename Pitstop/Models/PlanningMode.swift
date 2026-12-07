import Foundation

/// Bestimmt, ob der Zeitplan ab einer Abfahrtszeit (vorwärts) oder
/// ab einer gewünschten Ankunftszeit am Ziel (rückwärts) berechnet wird.
nonisolated enum PlanningMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case departure
    case arrival

    var id: String { rawValue }

    var title: String {
        switch self {
        case .departure: "Abfahrt um …"
        case .arrival: "Ankunft um …"
        }
    }
}
