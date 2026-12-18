import Foundation

/// Texte zum Teilen eines Trips oder der voraussichtlichen Ankunft.
nonisolated enum TripSharing {
    /// Übersicht mit Stopps und – falls vorhanden – Zeiten aus dem Zeitplan, dazu ein Apple-Maps-Link zum Ziel.
    static func text(name: String, waypoints: [Waypoint], schedule: TripSchedule?, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var lines = [name.isEmpty ? "Roadtrip" : name]
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        let day = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone)

        if let schedule, schedule.entries.count == waypoints.count {
            if let start = schedule.startDeparture {
                lines.append(start.formatted(day))
            }
            for entry in schedule.entries {
                let name = entry.waypoint.name
                switch (entry.arrival, entry.departure) {
                case let (nil, departure?):
                    lines.append("\(departure.formatted(time))  ab \(name)")
                case let (arrival?, departure?):
                    lines.append("\(arrival.formatted(time))  \(name) (bis \(departure.formatted(time)))")
                case let (arrival?, nil):
                    lines.append("\(arrival.formatted(time))  an \(name)")
                case (nil, nil):
                    lines.append(name)
                }
            }
            lines.append("Fahrzeit \(DurationFormatting.string(from: schedule.totalDriveTime)) · \(DistanceFormatting.string(fromMeters: schedule.totalDistance))")
        } else {
            lines.append(waypoints.map(\.name).joined(separator: " → "))
        }

        if let destination = waypoints.last, let url = mapsURL(for: destination) {
            lines.append("")
            lines.append(url.absoluteString)
        }
        return lines.joined(separator: "\n")
    }

    /// Kurze Nachricht für unterwegs, z. B. „Ich bin voraussichtlich um 14:32 in München.“
    static func arrivalMessage(destination: String, arrival: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let time = arrival.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
        return "Ich bin voraussichtlich um \(time) in \(destination)."
    }

    static func mapsURL(for waypoint: Waypoint) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/"
        components.queryItems = [
            URLQueryItem(name: "daddr", value: "\(waypoint.coordinate.latitude),\(waypoint.coordinate.longitude)"),
            URLQueryItem(name: "q", value: waypoint.name),
            URLQueryItem(name: "dirflg", value: "d"),
        ]
        return components.url
    }
}
