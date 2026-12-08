import CoreLocation
import Foundation
import SwiftData

@Model
final class Stop {
    var name: String
    var subtitle: String
    var latitude: Double
    var longitude: Double
    var sortIndex: Int
    /// Aufenthaltsdauer in Sekunden. Wird für Start und Ziel ignoriert.
    var stayDuration: TimeInterval
    var trip: Trip?

    init(name: String, subtitle: String = "", latitude: Double, longitude: Double, sortIndex: Int = 0, stayDuration: TimeInterval = 0) {
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
        self.sortIndex = sortIndex
        self.stayDuration = stayDuration
    }

    /// Übernimmt einen anderen Ort; Reihenfolge und Aufenthalt bleiben erhalten.
    func replace(with place: SearchedPlace) {
        name = place.name
        subtitle = place.subtitle
        latitude = place.coordinate.latitude
        longitude = place.coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
