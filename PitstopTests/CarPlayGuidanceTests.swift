import Foundation
import Testing
@testable import Pitstop

struct CarPlayGuidanceTests {
    private func route(_ instructions: [String]) -> RouteOption {
        RouteOption(
            name: "B1",
            travelTime: 600,
            distance: Double(instructions.count) * 100,
            path: [],
            steps: instructions.map { RouteStep(instructions: $0, distance: 100, path: []) }
        )
    }

    @Test func skipsStepsWithoutInstructions() {
        let maneuvers = CarPlayGuidance.upcomingManeuvers(in: route(["Links abbiegen", "", "Das Ziel befindet sich rechts"]), from: 0)
        #expect(maneuvers.map(\.stepIndex) == [0, 2])
        #expect(maneuvers.map(\.symbolName) == ["arrow.turn.up.left", "flag.checkered"])
    }

    @Test func currentStepWithoutInstructionFollowsRoute() {
        let maneuvers = CarPlayGuidance.upcomingManeuvers(in: route(["", "Rechts abbiegen"]), from: 0)
        #expect(maneuvers.first?.instructions == CarPlayGuidance.fallbackInstruction)
        #expect(maneuvers.map(\.stepIndex) == [0, 1])
    }

    @Test func alwaysReturnsAtLeastOneManeuver() {
        #expect(CarPlayGuidance.upcomingManeuvers(in: route([]), from: 0).count == 1)
        #expect(CarPlayGuidance.upcomingManeuvers(in: route(["Links abbiegen"]), from: 5).count == 1)
    }

    @Test(arguments: [
        ("Links auf Hauptstraße abbiegen", "arrow.turn.up.left"),
        ("Turn right onto Main St", "arrow.turn.up.right"),
        ("Halten Sie sich links Richtung A9", "arrow.up.left"),
        ("Ausfahrt rechts nehmen", "arrow.up.right"),
        ("Im Kreisverkehr die zweite Ausfahrt nehmen", "arrow.triangle.turn.up.right.circle"),
        ("Bitte wenden", "arrow.uturn.down"),
        ("Weiter auf A9", "arrow.up"),
    ])
    func symbols(instructions: String, expected: String) {
        #expect(CarPlayGuidance.symbolName(for: instructions) == expected)
    }

    @Test func urgency() {
        #expect(CarPlayGuidance.urgency(distanceToManeuver: 1500) == .continue)
        #expect(CarPlayGuidance.urgency(distanceToManeuver: 300) == .prepare)
        #expect(CarPlayGuidance.urgency(distanceToManeuver: 30) == .execute)
    }

    @Test func displayDistanceRounding() {
        #expect(CarPlayGuidance.displayDistance(meters: 47) == Measurement(value: 50, unit: .meters))
        #expect(CarPlayGuidance.displayDistance(meters: 312) == Measurement(value: 300, unit: .meters))
        #expect(CarPlayGuidance.displayDistance(meters: 2_340) == Measurement(value: 2.3, unit: .kilometers))
        #expect(CarPlayGuidance.displayDistance(meters: 15_600) == Measurement(value: 16, unit: .kilometers))
    }
}
