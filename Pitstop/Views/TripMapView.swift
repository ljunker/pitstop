import MapKit
import SwiftUI

/// Zeigt alle Stopps als Marker und – falls berechnet – die Route als Linie pro Etappe.
struct TripMapView: View {
    let waypoints: [Waypoint]
    /// `nil`, solange kein (aktueller) Zeitplan vorliegt; dann nur Marker.
    let legs: [ScheduleLeg]?

    var body: some View {
        Map(initialPosition: .automatic) {
            if let legs {
                ForEach(legs) { leg in
                    MapPolyline(coordinates: leg.path.map(\.clLocationCoordinate))
                        .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
            }
            ForEach(Array(waypoints.enumerated()), id: \.offset) { index, waypoint in
                let role = StopRole(index: index, count: waypoints.count)
                Marker(waypoint.name, systemImage: role.markerSymbol, coordinate: waypoint.coordinate.clLocationCoordinate)
                    .tint(role.tint)
            }
        }
        .mapStyle(.standard(elevation: AppSettings.shared.showsRealisticElevation ? .realistic : .flat, showsTraffic: AppSettings.shared.showsTraffic))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        // Bei geänderten Stopps die Kamera neu auf alle Inhalte ausrichten.
        .id(waypoints.map(\.coordinate))
    }
}

private extension StopRole {
    var markerSymbol: String {
        switch self {
        case .start: "car.fill"
        case .waypoint: "mappin"
        case .destination: "flag.checkered"
        }
    }
}
