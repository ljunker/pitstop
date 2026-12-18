import CryptoKit
import Foundation
import os

/// Lädt die Dateien eines gepinnten Manifests in einen Ordner. Als Protokoll, damit Tests
/// den Store ohne Netz prüfen können.
nonisolated protocol ModelDownloading: Sendable {
    /// Lädt alle Dateien nach `directory`. `progress` erhält den Anteil 0…1 über alle Bytes.
    /// Wirft `CancellationError`, sobald der aufrufende Task abgebrochen wird.
    func download(_ manifest: ModelManifest, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

nonisolated enum ModelDownloadError: LocalizedError, Equatable {
    case httpStatus(Int, path: String)
    case checksumMismatch(path: String)

    var errorDescription: String? {
        switch self {
        case let .httpStatus(status, path): "Download von \(path) fehlgeschlagen (HTTP \(status))."
        case let .checksumMismatch(path): "Prüfsumme von \(path) stimmt nicht. Die Datei wurde verworfen."
        }
    }
}

/// Download direkt vom gepinnten Commit (`/resolve/<sha>/…`), nicht vom Main-Branch.
///
/// Nutzt `URLSession.download(for:)`: Die Übertragung bricht beim Task-Abbruch sofort ab und
/// schreibt in eine Temp-Datei. Erst nach geprüftem SHA-256 wird die Datei in den Zielordner
/// verschoben. Das Paket speech-swift lädt dagegen immer `resolve/main` und prüft Abbruch nur
/// zwischen Versuchen, deshalb übernimmt Pitstop den Download selbst.
nonisolated struct ModelDownloader: ModelDownloading {
    var baseURL = URL(string: "https://huggingface.co")!
    var session: URLSession = .shared

    private static let log = Logger(subsystem: "de.kryptikk.Pitstop", category: "ModelDownloader")

    func download(_ manifest: ModelManifest, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let total = max(manifest.totalSize, 1)
        var completed: Int64 = 0
        progress(0)
        for file in manifest.files {
            try Task.checkCancellation()
            let destination = try ModelManifest.destination(for: file.path, in: directory)
            let url = baseURL.appending(path: "\(manifest.repo)/resolve/\(manifest.revision)/\(file.path)")
            let base = completed
            let tracker = ProgressTracker { received in
                progress(Double(base + min(received, file.size)) / Double(total))
            }
            let temporary: URL
            let response: URLResponse
            do {
                (temporary, response) = try await withTaskCancellationHandler {
                    try await session.download(for: URLRequest(url: url), delegate: tracker)
                } onCancel: {
                    tracker.cancel()
                }
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            }
            tracker.finish()
            defer { try? FileManager.default.removeItem(at: temporary) }

            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ModelDownloadError.httpStatus(http.statusCode, path: file.path)
            }
            try Task.checkCancellation()
            guard try Self.sha256(of: temporary) == file.sha256 else {
                Self.log.error("Prüfsumme falsch: \(file.path, privacy: .public)")
                throw ModelDownloadError.checksumMismatch(path: file.path)
            }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)

            completed += file.size
            progress(Double(completed) / Double(total))
        }
    }

    /// SHA-256 einer Datei, gestreamt in 1-MB-Blöcken statt die ganze Datei zu laden.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Meldet den Fortschritt einer einzelnen Übertragung.
///
/// Die async-API liefert keine Byte-Fortschritte. Der Delegate bekommt aber den erzeugten Task
/// (`didCreateTask`), dessen empfangene Bytes ein kleiner Poller zweimal pro Sekunde abfragt.
private nonisolated final class ProgressTracker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var poller: Task<Void, Never>?
    private let report: @Sendable (Int64) -> Void

    init(report: @escaping @Sendable (Int64) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let poller = Task { [weak task, report] in
            while !Task.isCancelled, let task {
                report(task.countOfBytesReceived)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        lock.withLock {
            self.task = task
            self.poller = poller
        }
    }

    func cancel() {
        lock.withLock { task }?.cancel()
        finish()
    }

    func finish() {
        lock.withLock { poller }?.cancel()
    }
}
