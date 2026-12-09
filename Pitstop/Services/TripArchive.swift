import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Export und Import von Trips, Vorlagen und Favoriten als JSON-Datei, z. B. als Sicherung vor einer Neuinstallation.
nonisolated struct TripArchive: Codable, Equatable, Sendable {
    /// Erhöhen, wenn sich das Format inkompatibel ändert.
    static let currentFormatVersion = 1

    var formatVersion: Int = TripArchive.currentFormatVersion
    var exportedAt: Date
    var trips: [TripRecord]
    /// Fehlt in Dateien, die vor dem Favoriten-Export entstanden sind.
    var favorites: [FavoriteRecord] = []

    nonisolated struct TripRecord: Codable, Equatable, Sendable {
        var uuid: UUID
        var name: String
        var createdAt: Date
        var planningMode: PlanningMode
        var referenceDate: Date
        var bufferMinutes: Int
        var isTemplate: Bool
        var remindsBeforeDeparture: Bool
        /// In der Reihenfolge der Route.
        var stops: [StopRecord]
    }

    nonisolated struct StopRecord: Codable, Equatable, Sendable {
        var name: String
        var subtitle: String
        var latitude: Double
        var longitude: Double
        var stayDuration: TimeInterval
    }

    nonisolated struct FavoriteRecord: Codable, Equatable, Sendable {
        var name: String
        var subtitle: String
        var latitude: Double
        var longitude: Double
        var createdAt: Date
    }

    /// Was beim Import tatsächlich neu angelegt wurde.
    struct ImportResult {
        var trips: [Trip]
        var favoriteCount: Int
    }

    enum ImportError: LocalizedError {
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case let .unsupportedVersion(version):
                "Die Datei stammt aus einer neueren Pitstop-Version (Format \(version)). Bitte aktualisiere die App."
            }
        }
    }

    init(formatVersion: Int = TripArchive.currentFormatVersion, exportedAt: Date, trips: [TripRecord], favorites: [FavoriteRecord] = []) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.trips = trips
        self.favorites = favorites
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        exportedAt = try container.decode(Date.self, forKey: .exportedAt)
        trips = try container.decode([TripRecord].self, forKey: .trips)
        favorites = try container.decodeIfPresent([FavoriteRecord].self, forKey: .favorites) ?? []
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> TripArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(TripArchive.self, from: data)
        guard archive.formatVersion <= currentFormatVersion else {
            throw ImportError.unsupportedVersion(archive.formatVersion)
        }
        return archive
    }
}

// MARK: - SwiftData

extension TripArchive {
    init(trips: [Trip], favorites: [FavoritePlace] = [], exportedAt: Date = .now) {
        self.init(exportedAt: exportedAt, trips: trips.map(TripRecord.init), favorites: favorites.map(FavoriteRecord.init))
    }

    /// Fügt Trips und Favoriten der Datei ein. Bereits vorhandene Einträge werden übersprungen,
    /// damit ein erneuter Import derselben Sicherung keine Dubletten erzeugt: Trips anhand ihrer Kennung,
    /// Favoriten anhand ihrer Koordinaten.
    @discardableResult
    func insert(into context: ModelContext) throws -> ImportResult {
        ImportResult(trips: try insertTrips(into: context), favoriteCount: try insertFavorites(into: context))
    }

    private func insertTrips(into context: ModelContext) throws -> [Trip] {
        let existing = Set(try context.fetch(FetchDescriptor<Trip>()).map(\.uuid))
        var inserted: [Trip] = []
        for record in trips where !existing.contains(record.uuid) {
            let trip = Trip(name: record.name, planningMode: record.planningMode,
                            referenceDate: record.referenceDate, bufferMinutes: record.bufferMinutes)
            trip.uuid = record.uuid
            trip.createdAt = record.createdAt
            trip.isTemplate = record.isTemplate
            trip.remindsBeforeDeparture = record.remindsBeforeDeparture && !record.isTemplate
            context.insert(trip)
            for (index, stop) in record.stops.enumerated() {
                trip.stops.append(Stop(name: stop.name, subtitle: stop.subtitle, latitude: stop.latitude,
                                       longitude: stop.longitude, sortIndex: index, stayDuration: stop.stayDuration))
            }
            inserted.append(trip)
        }
        return inserted
    }

    private func insertFavorites(into context: ModelContext) throws -> Int {
        var known = try context.fetch(FetchDescriptor<FavoritePlace>())
        var count = 0
        for record in favorites where !known.contains(where: { $0.matches(latitude: record.latitude, longitude: record.longitude) }) {
            let favorite = FavoritePlace(name: record.name, subtitle: record.subtitle, latitude: record.latitude, longitude: record.longitude)
            favorite.createdAt = record.createdAt
            context.insert(favorite)
            known.append(favorite)
            count += 1
        }
        return count
    }
}

extension TripArchive.FavoriteRecord {
    init(_ favorite: FavoritePlace) {
        self.init(name: favorite.name, subtitle: favorite.subtitle, latitude: favorite.latitude,
                  longitude: favorite.longitude, createdAt: favorite.createdAt)
    }
}

extension TripArchive.TripRecord {
    init(_ trip: Trip) {
        self.init(
            uuid: trip.uuid,
            name: trip.name,
            createdAt: trip.createdAt,
            planningMode: trip.planningMode,
            referenceDate: trip.referenceDate,
            bufferMinutes: trip.bufferMinutes,
            isTemplate: trip.isTemplate,
            remindsBeforeDeparture: trip.remindsBeforeDeparture,
            stops: trip.sortedStops.map {
                TripArchive.StopRecord(name: $0.name, subtitle: $0.subtitle, latitude: $0.latitude,
                                       longitude: $0.longitude, stayDuration: $0.stayDuration)
            }
        )
    }
}

// MARK: - Datei

/// Hülle für `fileExporter`.
nonisolated struct TripArchiveDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var archive: TripArchive

    init(archive: TripArchive) {
        self.archive = archive
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        archive = try TripArchive.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try archive.encoded())
    }

    /// Dateiname ohne Endung, z. B. „Pitstop-Daten 2026-12-09“.
    static func defaultFilename(for date: Date = .now) -> String {
        "Pitstop-Daten \(date.formatted(.iso8601.year().month().day()))"
    }
}
