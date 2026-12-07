import Foundation

nonisolated enum DurationFormatting {
    /// Formatiert eine Dauer kompakt, z. B. „1 Std., 20 Min.“ (sprachabhängig).
    static func string(from interval: TimeInterval, zeroText: String = "0 min") -> String {
        let totalMinutes = Int((interval / 60).rounded())
        guard totalMinutes > 0 else { return zeroText }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = totalMinutes >= 60 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: TimeInterval(totalMinutes * 60)) ?? "\(totalMinutes) min"
    }
}

nonisolated enum DistanceFormatting {
    static func string(fromMeters meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}
