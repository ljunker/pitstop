import Foundation

/// Momentaufnahme des Fortschritts auf der aktiven Route.
nonisolated struct RouteProgress: Equatable, Sendable {
    /// Abstand der Position zur Routenlinie in Metern.
    var distanceFromRoute: Double
    var traveledDistance: Double
    var remainingDistance: Double
    /// Restfahrzeit, anteilig aus der (verkehrsabhängigen) Fahrzeit der Route.
    var remainingTime: TimeInterval
    /// Index des Steps, dessen Anweisung als Nächstes auszuführen ist.
    var maneuverStepIndex: Int?
    var distanceToManeuver: Double
    var isOffRoute: Bool
    var hasArrived: Bool
}

/// Ordnet GPS-Positionen einer Route zu: Wo auf der Linie bin ich, welches Manöver kommt,
/// habe ich die Route verlassen, bin ich angekommen? Reine Logik ohne CoreLocation, damit testbar.
nonisolated struct RouteTracker: Sendable {
    let route: RouteOption
    /// Ab diesem Abstand zur Linie (abzüglich GPS-Ungenauigkeit) gilt ein Fix als neben der Route.
    var offRouteThreshold: Double = 50
    /// So viele Fixes in Folge müssen neben der Route liegen, damit kein einzelner Ausreißer neu berechnet.
    var requiredOffRouteFixes = 3
    var arrivalRadius: Double = 40

    /// Kumulierte Distanz bis zu jedem Punkt der Routenlinie.
    private let cumulativeDistances: [Double]
    /// Kumulierte Distanz bis zum Ende jedes Steps, auf die Länge der Linie skaliert.
    private let stepEnds: [Double]
    private var offRouteFixes = 0

    var routeLength: Double { cumulativeDistances.last ?? 0 }

    init(route: RouteOption) {
        self.route = route

        var total = 0.0
        var cumulative = [total]
        for (a, b) in zip(route.path, route.path.dropFirst()) {
            total += Geo.distance(a, b)
            cumulative.append(total)
        }
        cumulativeDistances = cumulative

        // Step-Enden aus der Geometrie der Steps statt aus `step.distance`: Die gemeldeten Distanzen
        // passen nicht exakt zur Linie, und der Fehler summiert sich entlang der Route auf – das
        // Manöver landete so zu früh oder zu spät. Nur Steps ohne Linie fallen auf die Distanz zurück.
        let stepLengths = route.steps.map { step in
            step.path.count >= 2
                ? zip(step.path, step.path.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
                : step.distance
        }
        // Rest-Abweichung zur Gesamtlinie (Rundung, doppelte Übergangspunkte) gleichmäßig verteilen.
        let stepTotal = stepLengths.reduce(0, +)
        let scale = stepTotal > 0 ? total / stepTotal : 0
        var end = 0.0
        stepEnds = stepLengths.map { length in
            end += length * scale
            return end
        }
    }

    mutating func update(with coordinate: Coordinate, accuracy: Double = 0) -> RouteProgress {
        let (distanceFromRoute, traveled) = locate(coordinate)
        let length = routeLength
        let remaining = max(0, length - traveled)

        let isOffNow = distanceFromRoute - max(0, accuracy) > offRouteThreshold
        offRouteFixes = isOffNow ? offRouteFixes + 1 : 0

        let distanceToDestination = route.path.last.map { Geo.distance(coordinate, $0) } ?? .infinity
        let hasArrived = distanceToDestination <= arrivalRadius
            || (remaining <= 30 && distanceFromRoute <= offRouteThreshold)

        // Der aktuelle Step ist der erste, der hinter der zurückgelegten Strecke endet. Seine Anweisung
        // gilt an seinem Ende – die des folgenden Steps erst eine Kreuzung später.
        var maneuverIndex: Int?
        var distanceToManeuver = remaining
        if let current = stepEnds.firstIndex(where: { $0 > traveled }) ?? stepEnds.indices.last {
            maneuverIndex = current
            if current + 1 < route.steps.count {
                distanceToManeuver = max(0, stepEnds[current] - traveled)
            }
        }

        return RouteProgress(
            distanceFromRoute: distanceFromRoute,
            traveledDistance: traveled,
            remainingDistance: remaining,
            remainingTime: length > 0 ? route.travelTime * remaining / length : 0,
            maneuverStepIndex: maneuverIndex,
            distanceToManeuver: distanceToManeuver,
            isOffRoute: offRouteFixes >= requiredOffRouteFixes,
            hasArrived: hasArrived
        )
    }

    /// Nächstgelegener Punkt auf der Linie: Abstand dorthin und zurückgelegte Distanz bis dorthin.
    private func locate(_ coordinate: Coordinate) -> (distance: Double, traveled: Double) {
        let path = route.path
        guard path.count >= 2 else {
            return (path.first.map { Geo.distance(coordinate, $0) } ?? .infinity, 0)
        }
        var bestDistance = Double.infinity
        var traveled = 0.0
        for index in 0..<(path.count - 1) {
            let projection = Geo.projection(of: coordinate, onSegmentFrom: path[index], to: path[index + 1])
            if projection.distance < bestDistance {
                bestDistance = projection.distance
                let segmentLength = cumulativeDistances[index + 1] - cumulativeDistances[index]
                traveled = cumulativeDistances[index] + projection.fraction * segmentLength
            }
        }
        return (bestDistance, traveled)
    }
}
