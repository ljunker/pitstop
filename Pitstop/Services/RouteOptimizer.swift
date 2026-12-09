import Foundation

/// Ergebnis einer Optimierung der Stopp-Reihenfolge.
nonisolated struct RouteOptimization: Equatable, Sendable {
    /// Bisherige Positionen der Stopps in der neuen Reihenfolge; Start und Ziel bleiben vorn und hinten.
    var order: [Int]
    var originalTravelTime: TimeInterval
    var optimizedTravelTime: TimeInterval

    var timeSaved: TimeInterval { originalTravelTime - optimizedTravelTime }
    var isImprovement: Bool { order != Array(order.indices) }
}

/// Sucht die Reihenfolge der Zwischenstopps mit der kürzesten Gesamtfahrzeit.
///
/// Start und Ziel bleiben fest. Die Fahrzeiten zwischen allen Stopps werden einmal abgefragt
/// (zur Abfahrtszeit des Trips) und dann alle Reihenfolgen durchprobiert. Das ist exakt und bei
/// wenigen Zwischenstopps schnell; die Grenze ergibt sich vor allem aus der MapKit-Drosselung,
/// denn bei k Zwischenstopps sind k² + k Etappen nötig.
nonisolated struct RouteOptimizer: Sendable {
    let provider: any TravelTimeProvider
    /// Mindestens so viel muss eine neue Reihenfolge sparen, sonst bleibt die bisherige.
    var minimumSaving: TimeInterval = 60

    static let maximumIntermediateStops = 6

    static func canOptimize(stopCount: Int) -> Bool {
        (2...maximumIntermediateStops).contains(stopCount - 2)
    }

    func optimize(_ waypoints: [Waypoint], departure: Date, preferences: RoutePreferences = RoutePreferences()) async throws -> RouteOptimization {
        guard waypoints.count >= 2 else { throw RoutingError.notEnoughStops }
        let last = waypoints.count - 1
        let intermediates = Array(1..<last)
        let identity = Array(0...last)
        guard Self.canOptimize(stopCount: waypoints.count) else {
            return RouteOptimization(order: identity, originalTravelTime: 0, optimizedTravelTime: 0)
        }

        // Fahrzeitmatrix: von Start und Zwischenstopps zu Zwischenstopps und Ziel.
        var times: [Pair: TimeInterval] = [:]
        for from in 0..<last {
            for to in 1...last where from != to && !(from == 0 && to == last) {
                try Task.checkCancellation()
                let estimate: LegEstimate
                do {
                    estimate = try await provider.estimate(from: waypoints[from].coordinate, to: waypoints[to].coordinate,
                                                           anchor: .departure(departure), preferences: preferences)
                } catch RoutingError.routeNotFound {
                    throw RoutingError.noRoute(from: waypoints[from].name, to: waypoints[to].name)
                }
                times[Pair(from: from, to: to)] = estimate.travelTime
            }
        }

        func travelTime(of order: [Int]) -> TimeInterval {
            zip(order, order.dropFirst()).reduce(0) { $0 + (times[Pair(from: $1.0, to: $1.1)] ?? .infinity) }
        }

        let original = travelTime(of: identity)
        var best = (order: identity, time: original)
        Self.permutations(of: intermediates) { permutation in
            let order = [0] + permutation + [last]
            let time = travelTime(of: order)
            if time < best.time { best = (order, time) }
        }

        guard original - best.time >= minimumSaving else {
            return RouteOptimization(order: identity, originalTravelTime: original, optimizedTravelTime: original)
        }
        return RouteOptimization(order: best.order, originalTravelTime: original, optimizedTravelTime: best.time)
    }

    private struct Pair: Hashable {
        var from: Int
        var to: Int
    }

    /// Alle Permutationen (Heap-Algorithmus), ohne sie vorab zu sammeln.
    static func permutations(of elements: [Int], _ body: ([Int]) -> Void) {
        var elements = elements
        func generate(_ count: Int) {
            guard count > 1 else {
                body(elements)
                return
            }
            generate(count - 1)
            for index in 0..<(count - 1) {
                elements.swapAt(count.isMultiple(of: 2) ? index : 0, count - 1)
                generate(count - 1)
            }
        }
        if elements.isEmpty {
            body(elements)
        } else {
            generate(elements.count)
        }
    }
}
