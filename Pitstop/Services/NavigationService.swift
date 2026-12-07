import MapKit

/// Apple Maps kann keine Mehrstopp-Routen übernehmen. Deshalb wird immer nur
/// die nächste Etappe übergeben: vom aktuellen Standort zu genau einem Stopp, im Auto-Modus.
enum NavigationService {
    @discardableResult
    static func openDrivingDirections(to waypoint: Waypoint) -> Bool {
        let destination = MKMapItem(placemark: MKPlacemark(coordinate: waypoint.coordinate.clLocationCoordinate))
        destination.name = waypoint.name
        return MKMapItem.openMaps(
            with: [destination],
            launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]
        )
    }
}
