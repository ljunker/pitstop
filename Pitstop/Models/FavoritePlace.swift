import Foundation
import SwiftData

/// Ein gemerkter Ort, der sich ohne erneute Suche als Stopp in jeden Trip übernehmen lässt.
@Model
final class FavoritePlace {
    var name: String
    var subtitle: String
    var latitude: Double
    var longitude: Double
    var createdAt: Date

    init(name: String, subtitle: String = "", latitude: Double, longitude: Double) {
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
        self.createdAt = .now
    }

    convenience init(stop: Stop) {
        self.init(name: stop.name, subtitle: stop.subtitle, latitude: stop.latitude, longitude: stop.longitude)
    }

    /// Gleicher Ort, wenn die Koordinaten auf ca. 10 m übereinstimmen.
    func matches(latitude: Double, longitude: Double) -> Bool {
        abs(self.latitude - latitude) < 0.0001 && abs(self.longitude - longitude) < 0.0001
    }
}

extension Array where Element == FavoritePlace {
    func favorite(for stop: Stop) -> FavoritePlace? {
        first { $0.matches(latitude: stop.latitude, longitude: stop.longitude) }
    }
}
