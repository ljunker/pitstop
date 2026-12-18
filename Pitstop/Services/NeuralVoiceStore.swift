import Foundation
import Observation
import os

/// Verwaltet die geladenen Neural-Stimmen auf dem Gerät.
///
/// Ablage unter `Application Support/NeuralVoices/<stimme>/`, ausgenommen vom Backup.
/// Ein Download landet zuerst in `<stimme>.partial/` und wird erst nach vollständiger,
/// geprüfter Übertragung samt Marker-Datei atomar an seinen Platz verschoben.
@Observable
final class NeuralVoiceStore {
    enum State: Equatable {
        case notInstalled
        case downloading(progress: Double)
        case installed
        /// Eine ältere Revision ist installiert und weiter nutzbar.
        case updateAvailable
        case failed(String)
    }

    static let shared = NeuralVoiceStore()

    /// Reserve über die Downloadgröße hinaus, damit das Gerät nicht vollläuft.
    static let storageReserve: Int64 = 200 * 1024 * 1024

    private(set) var states: [NeuralVoice: State] = [:]

    @ObservationIgnored let root: URL
    @ObservationIgnored private let downloader: any ModelDownloading
    @ObservationIgnored private let availableCapacity: () -> Int64?
    /// Laufende Downloads, je Stimme einer; mehrere Stimmen laden parallel.
    @ObservationIgnored private var activeDownloads: [NeuralVoice: Task<Void, Never>] = [:]
    /// Zuletzt gestarteter Download-Task je Stimme. Ein neuer Download derselben Stimme wartet,
    /// bis der vorige auch nach einem Abbruch wirklich beendet ist und aufgeräumt hat.
    @ObservationIgnored private var lastDownloadTasks: [NeuralVoice: Task<Void, Never>] = [:]
    /// Hochgezählt bei jedem Start und Abbruch: Späte Fortschritte und Ergebnisse älterer
    /// Downloads werden daran erkannt und ignoriert.
    @ObservationIgnored private var downloadGenerations: [NeuralVoice: Int] = [:]

    private static let log = Logger(subsystem: "de.kryptikk.Pitstop", category: "NeuralVoiceStore")
    private static let markerName = ".pitstop-installed.json"

    private struct Marker: Codable {
        var repo: String
        var revision: String
    }

    init(
        root: URL = URL.applicationSupportDirectory.appending(path: "NeuralVoices", directoryHint: .isDirectory),
        downloader: any ModelDownloading = ModelDownloader(),
        availableCapacity: (() -> Int64?)? = nil
    ) {
        self.root = root
        self.downloader = downloader
        self.availableCapacity = availableCapacity ?? { Self.volumeCapacity(at: root) }
        prepareRoot()
        removeLeftovers()
        for voice in NeuralVoice.allCases {
            states[voice] = installedState(of: voice)
        }
    }

    func state(of voice: NeuralVoice) -> State {
        states[voice] ?? .notInstalled
    }

    /// Ordner einer installierten Stimme, auch wenn eine neuere Revision verfügbar ist.
    func installedDirectory(for voice: NeuralVoice) -> URL? {
        switch state(of: voice) {
        case .installed, .updateAvailable: directory(for: voice)
        default: nil
        }
    }

    func isDownloading(_ voice: NeuralVoice) -> Bool { activeDownloads[voice] != nil }

    var isDownloading: Bool { !activeDownloads.isEmpty }

    // MARK: - Download

    func download(_ voice: NeuralVoice) {
        guard activeDownloads[voice] == nil else { return }
        // Parallel laufende Downloads belegen ihren Platz erst noch.
        let reserved = activeDownloads.keys.reduce(Int64(0)) { $0 + $1.manifest.totalSize }
        let required = voice.manifest.totalSize + reserved + Self.storageReserve
        if let available = availableCapacity(), available < required {
            states[voice] = .failed("Nicht genug Speicherplatz – benötigt werden ca. \(Self.megabytes(required)) MB, frei sind \(Self.megabytes(available)) MB.")
            return
        }

        let generation = (downloadGenerations[voice] ?? 0) + 1
        downloadGenerations[voice] = generation
        let partial = partialDirectory(for: voice)
        let downloader = downloader
        let previous = lastDownloadTasks[voice]
        let reporter: @Sendable (Double) -> Void = progressReporter(for: voice, generation: generation)
        states[voice] = .downloading(progress: 0)

        let task = Task { [weak self] in
            await previous?.value
            do {
                try Task.checkCancellation()
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
                try await downloader.download(voice.manifest, to: partial, progress: reporter)
                try Task.checkCancellation()
                guard let self, generation == self.downloadGenerations[voice] else {
                    try? FileManager.default.removeItem(at: partial)
                    return
                }
                try self.install(voice, from: partial)
                self.states[voice] = .installed
                Self.log.info("Stimme \(voice.rawValue, privacy: .public) installiert")
            } catch {
                // Erst hier, wenn die Übertragung wirklich beendet ist, wird aufgeräumt.
                try? FileManager.default.removeItem(at: partial)
                guard let self, generation == self.downloadGenerations[voice] else { return }
                if error is CancellationError {
                    self.states[voice] = self.installedState(of: voice)
                } else {
                    Self.log.error("Download von \(voice.rawValue, privacy: .public) fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
                    self.states[voice] = .failed(error.localizedDescription)
                }
            }
            guard let self, generation == self.downloadGenerations[voice] else { return }
            self.activeDownloads[voice] = nil
        }
        activeDownloads[voice] = task
        lastDownloadTasks[voice] = task
    }

    /// Bricht den Download einer Stimme ab. Die UI springt sofort zurück; der Teil-Ordner wird
    /// gelöscht, sobald der Download-Task tatsächlich beendet ist.
    func cancelDownload(_ voice: NeuralVoice) {
        guard let task = activeDownloads[voice] else { return }
        downloadGenerations[voice, default: 0] += 1
        task.cancel()
        states[voice] = installedState(of: voice)
        activeDownloads[voice] = nil
    }

    func delete(_ voice: NeuralVoice) {
        cancelDownload(voice)
        try? FileManager.default.removeItem(at: directory(for: voice))
        states[voice] = .notInstalled
    }

    /// Meldet Fortschritte auf dem Main Actor, nur solange der Download aktuell ist.
    private func progressReporter(for voice: NeuralVoice, generation: Int) -> @Sendable (Double) -> Void {
        { [weak self] fraction in
            guard let store = self else { return }
            Task { @MainActor in
                // Eine verspätete Meldung darf einen fertigen oder fehlgeschlagenen Download
                // nicht wieder auf „lädt“ setzen.
                guard generation == store.downloadGenerations[voice],
                      case .downloading = store.states[voice] else { return }
                store.states[voice] = .downloading(progress: fraction)
            }
        }
    }

    // MARK: - Dateien

    private func directory(for voice: NeuralVoice) -> URL {
        root.appending(path: voice.rawValue, directoryHint: .isDirectory)
    }

    private func partialDirectory(for voice: NeuralVoice) -> URL {
        root.appending(path: "\(voice.rawValue).partial", directoryHint: .isDirectory)
    }

    private func install(_ voice: NeuralVoice, from partial: URL) throws {
        let marker = Marker(repo: voice.manifest.repo, revision: voice.manifest.revision)
        try JSONEncoder().encode(marker).write(to: partial.appending(path: Self.markerName), options: .atomic)
        let target = directory(for: voice)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: target)
        }
    }

    private func installedState(of voice: NeuralVoice) -> State {
        let url = directory(for: voice).appending(path: Self.markerName)
        guard let data = try? Data(contentsOf: url),
              let marker = try? JSONDecoder().decode(Marker.self, from: data) else { return .notInstalled }
        return marker.revision == voice.manifest.revision ? .installed : .updateAvailable
    }

    private func prepareRoot() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Reste abgebrochener oder durch Beenden unterbrochener Downloads und Ordner von Stimmen,
    /// die Pitstop nicht mehr anbietet (etwa die verworfene kompakte Martin-Fassung).
    private func removeLeftovers() {
        let known = Set(NeuralVoice.allCases.map(\.rawValue))
        let contents = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in contents where !known.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    nonisolated static func volumeCapacity(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    nonisolated static func megabytes(_ bytes: Int64) -> Int {
        Int((Double(bytes) / 1_048_576).rounded())
    }
}
