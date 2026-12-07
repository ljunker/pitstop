import Foundation

/// Bereitet die Führung für CarPlay auf. Reine Logik ohne CarPlay-Typen, damit testbar.
nonisolated enum CarPlayGuidance {
    struct Maneuver: Equatable, Sendable {
        /// Index des Steps in der Route, zu dem die Anweisung gehört.
        var stepIndex: Int
        var instructions: String
        var symbolName: String
        /// Länge des Steps bis zum Manöver in Metern.
        var distance: Double
    }

    /// Wie dringend das nächste Manöver ist; steuert die Darstellung der Abbiegekarte.
    enum Urgency: Equatable, Sendable {
        case `continue`
        case prepare
        case execute
    }

    static let fallbackInstruction = "Der Route folgen"

    /// Anstehende Manöver ab dem aktuellen Step. Wie auf dem iPhone gilt die Anweisung eines Steps
    /// an seinem Ende. Steps ohne Anweisung (z. B. der Start) werden übersprungen; hat der aktuelle
    /// Step keine, steht „Der Route folgen“ vorne, damit immer mindestens ein Manöver angezeigt wird.
    static func upcomingManeuvers(in route: RouteOption, from currentIndex: Int) -> [Maneuver] {
        let start = min(max(currentIndex, 0), route.steps.count)
        var maneuvers: [Maneuver] = []
        for index in start..<route.steps.count {
            let step = route.steps[index]
            let text = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                guard index == start else { continue }
                maneuvers.append(Maneuver(stepIndex: index, instructions: fallbackInstruction, symbolName: "arrow.up", distance: step.distance))
            } else {
                maneuvers.append(Maneuver(stepIndex: index, instructions: text, symbolName: symbolName(for: text), distance: step.distance))
            }
        }
        if maneuvers.isEmpty {
            maneuvers.append(Maneuver(stepIndex: start, instructions: fallbackInstruction, symbolName: "arrow.up", distance: 0))
        }
        return maneuvers
    }

    /// Pfeil zur Anweisung. MapKit liefert nur Text, daher eine Zuordnung über Schlüsselwörter
    /// (Deutsch und Englisch, je nach Gerätesprache).
    static func symbolName(for instructions: String) -> String {
        let text = instructions.lowercased()
        func contains(_ words: String...) -> Bool { words.contains { text.contains($0) } }

        if contains("ziel", "destination", "arrive") { return "flag.checkered" }
        if contains("kreisverkehr", "roundabout") { return "arrow.triangle.turn.up.right.circle" }
        if contains("wenden", "u-turn") { return "arrow.uturn.down" }
        let isLeft = contains("links", "left")
        let isRight = contains("rechts", "right")
        if contains("halten sie sich", "keep", "ausfahrt", "exit", "auffahrt", "ramp") {
            if isLeft { return "arrow.up.left" }
            if isRight { return "arrow.up.right" }
        }
        if isLeft { return "arrow.turn.up.left" }
        if isRight { return "arrow.turn.up.right" }
        return "arrow.up"
    }

    static func urgency(distanceToManeuver distance: Double) -> Urgency {
        if distance <= 60 { return .execute }
        if distance <= 400 { return .prepare }
        return .continue
    }

    /// Distanz so gerundet, wie sie im Auto lesbar ist: unter 100 m auf 10 m, unter 1 km auf 50 m,
    /// unter 10 km auf 0,1 km, darüber auf ganze Kilometer.
    static func displayDistance(meters: Double) -> Measurement<UnitLength> {
        let meters = max(0, meters)
        if meters < 100 { return Measurement(value: (meters / 10).rounded() * 10, unit: .meters) }
        if meters < 950 { return Measurement(value: (meters / 50).rounded() * 50, unit: .meters) }
        let kilometers = meters / 1000
        if kilometers < 10 { return Measurement(value: (kilometers * 10).rounded() / 10, unit: .kilometers) }
        return Measurement(value: kilometers.rounded(), unit: .kilometers)
    }
}
