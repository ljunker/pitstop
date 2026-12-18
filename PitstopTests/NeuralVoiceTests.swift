import AVFoundation
import Foundation
import Testing
@testable import Pitstop

// MARK: - Fakes

/// Engine mit einstellbarer Render-Dauer; jedes Sample trägt die Textlänge, damit Tests
/// erkennen, welcher Text gespielt wurde.
actor FakeSpeechEngine: NeuralSpeechEngine {
    nonisolated let estimatedMemory = 100 * 1024 * 1024
    private let delay: Duration
    private(set) var rendered: [String] = []
    private(set) var unloadCount = 0

    init(delay: Duration = .zero) {
        self.delay = delay
    }

    func load(voice: NeuralVoice, from directory: URL) async throws {}

    func render(_ text: String) async throws -> RenderedSpeech {
        rendered.append(text)
        if delay > .zero { try await Task.sleep(for: delay) }
        return RenderedSpeech(samples: [Float(text.count)], sampleRate: 24_000)
    }

    func unload() {
        unloadCount += 1
    }
}

@MainActor
final class FakeSystemSpeech: SystemSpeechOutput {
    private(set) var spoken: [String] = []
    var isSpeaking: Bool { false }
    var onFinish: (() -> Void)?

    func speak(_ text: String, voice: AVSpeechSynthesisVoice?) {
        spoken.append(text)
    }

    func stop() {}
}

@MainActor
final class FakeAudioOutput: NeuralAudioOutput {
    /// Länge des Texts je gespielter Ansage (siehe `FakeSpeechEngine`).
    private(set) var played: [Int] = []
    var isPlaying: Bool { false }
    var onInterrupted: (() -> Void)?

    func play(_ speech: RenderedSpeech, completion: @escaping () -> Void) throws {
        played.append(Int(speech.samples.first ?? 0))
        completion()
    }

    func stop() {}
    func pause() {}
    func setNeedsRestart() {}
    func reset() {}
}

/// Wartet, bis eine Bedingung erfüllt ist; für die asynchronen Ketten der Sprachausgabe.
@MainActor
private func waitUntil(timeout: Duration = .seconds(3), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

// MARK: - Stimmen und Manifest

@Suite("Neural-Stimmen")
struct NeuralVoiceTests {
    @Test("Voice-IDs und Repos je Stimme")
    func identifiers() {
        #expect(NeuralVoice.martin.voiceId == "dm_martin")
        #expect(NeuralVoice.victoria.voiceId == "df_victoria")
        #expect(NeuralVoice.martin.manifest.repo == "aufklarer/Kokoro-82M-German-Martin-CoreML")
        #expect(NeuralVoice.victoria.manifest.repo == "aufklarer/Kokoro-82M-German-Victoria-CoreML")
        #expect(NeuralVoice.martin.gender == .male)
        #expect(NeuralVoice.victoria.gender == .female)
    }

    @Test("Manifeste sind gepinnt: Commit-SHA, SHA-256 und sichere Pfade", arguments: NeuralVoice.allCases)
    func manifestsArePinned(voice: NeuralVoice) throws {
        let manifest = voice.manifest
        let hex = /^[0-9a-f]+$/
        #expect(manifest.revision.count == 40 && manifest.revision.wholeMatch(of: hex) != nil)
        #expect(manifest.files.contains { $0.path == "voices/\(voice.voiceId).json" })
        #expect(manifest.files.contains { $0.path == "vocab_index.json" })
        let root = URL(filePath: "/tmp/root")
        for file in manifest.files {
            #expect(file.sha256.count == 64 && file.sha256.wholeMatch(of: hex) != nil, "\(file.path)")
            _ = try ModelManifest.destination(for: file.path, in: root)
        }
    }

    @Test("Pfade außerhalb des Zielordners werden abgelehnt", arguments: [
        "../evil", "a/../../evil", "/etc/passwd", "a//b", "./a", "", "a/\0b", "a/..",
    ])
    func rejectsUnsafePaths(path: String) {
        #expect(throws: ModelManifest.PathError.self) {
            try ModelManifest.destination(for: path, in: URL(filePath: "/tmp/root"))
        }
    }

    @Test("Zulässige Pfade landen unterhalb des Ziels")
    func acceptsNestedPaths() throws {
        let url = try ModelManifest.destination(for: "kokoro_5s.mlmodelc/weights/weight.bin", in: URL(filePath: "/tmp/root"))
        #expect(url.path == "/tmp/root/kokoro_5s.mlmodelc/weights/weight.bin")
    }
}

// MARK: - Systemstimme als Rückfall

@Suite("Passende Systemstimme")
struct FallbackVoiceTests {
    private let voices = [
        SystemVoiceCandidate(identifier: "anna", name: "Anna", language: "de-DE", gender: .female, quality: 1),
        SystemVoiceCandidate(identifier: "helena", name: "Helena", language: "de-DE", gender: .female, quality: 1),
        SystemVoiceCandidate(identifier: "yannick", name: "Yannick", language: "de-DE", gender: .male, quality: 1),
        SystemVoiceCandidate(identifier: "markus", name: "Markus", language: "de-DE", gender: .male, quality: 1),
        SystemVoiceCandidate(identifier: "daniel", name: "Daniel", language: "en-GB", gender: .male, quality: 3),
    ]

    @Test("Gleiches Geschlecht, bei gleicher Qualität der bevorzugte Name")
    func prefersMatchingGenderAndName() {
        #expect(VoiceGuidance.fallbackVoiceIdentifier(for: .martin, among: voices) == "markus")
        #expect(VoiceGuidance.fallbackVoiceIdentifier(for: .victoria, among: voices) == "anna")
    }

    @Test("Höhere Qualität schlägt den bevorzugten Namen")
    func prefersQuality() {
        let premium = SystemVoiceCandidate(identifier: "yannick-premium", name: "Yannick (Premium)", language: "de-DE", gender: .male, quality: 3)
        #expect(VoiceGuidance.fallbackVoiceIdentifier(for: .martin, among: voices + [premium]) == "yannick-premium")
    }

    @Test("Ohne passende Stimme keine Auswahl")
    func noMatch() {
        #expect(VoiceGuidance.fallbackVoiceIdentifier(for: .victoria, among: voices.filter { $0.gender == .male }) == nil)
    }
}

// MARK: - Ansagen mit Neural-Stimme

@MainActor
@Suite("Neural-Ansagen")
struct NeuralAnnouncementTests {
    private final class Memory {
        var available: Int?
    }

    private struct Setup {
        let guidance: VoiceGuidance
        let engine: FakeSpeechEngine
        let system: FakeSystemSpeech
        let audio: FakeAudioOutput
        let memory: Memory
    }

    private func makeReadyGuidance(renderDelay: Duration = .zero, budget: Duration = .milliseconds(400)) async -> Setup {
        let engine = FakeSpeechEngine(delay: renderDelay)
        let system = FakeSystemSpeech()
        let audio = FakeAudioOutput()
        let memory = Memory()
        let guidance = VoiceGuidance(
            system: system,
            audio: audio,
            makeEngine: { _ in engine },
            availableMemory: { memory.available },
            observesSystemEvents: false
        )
        guidance.renderBudget = budget
        guidance.relaxedRenderBudget = budget
        await guidance.prepare(voice: .martin, directory: URL(filePath: "/tmp"))
        return Setup(guidance: guidance, engine: engine, system: system, audio: audio, memory: memory)
    }

    @Test("Vorab gerenderte Ansage spielt neural aus dem Cache")
    func cacheHitPlaysNeural() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(50))
        #expect(setup.guidance.neuralState == .ready)
        setup.guidance.prefetch(["Rechts abbiegen", "In 300 Metern: Rechts abbiegen"])
        #expect(await waitUntil { await setup.engine.rendered.count == 2 && !setup.guidance.isRendering })

        setup.guidance.announce("Rechts abbiegen")
        #expect(await waitUntil { setup.audio.played == ["Rechts abbiegen".count] })
        #expect(setup.system.spoken.isEmpty)
        #expect(await setup.engine.rendered.count == 2)
    }

    @Test("Live-Render über dem Zeitbudget: Systemstimme spricht, Ergebnis landet nur im Cache")
    func slowRenderFallsBack() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(300), budget: .milliseconds(50))
        setup.guidance.announce("Links abbiegen")
        #expect(await waitUntil { setup.system.spoken == ["Links abbiegen"] })
        #expect(await waitUntil { !setup.guidance.isRendering })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(setup.audio.played.isEmpty)

        // Danach liegt die Ansage im Cache.
        setup.guidance.announce("Links abbiegen")
        #expect(await waitUntil { setup.audio.played.count == 1 })
    }

    @Test("Ansage desselben Texts wartet auf den laufenden Vorab-Render statt auf die Systemstimme")
    func joinsInFlightRender() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(150))
        setup.guidance.prefetch(["Rechts abbiegen"])
        #expect(await waitUntil { setup.guidance.isRendering })

        setup.guidance.announce("Rechts abbiegen", urgency: .immediate)
        #expect(await waitUntil { setup.audio.played == ["Rechts abbiegen".count] })
        #expect(setup.system.spoken.isEmpty)
        #expect(await setup.engine.rendered == ["Rechts abbiegen"])
    }

    @Test("Vorankündigungen dürfen länger auf die Neural-Stimme warten als Jetzt-Ansagen")
    func budgetDependsOnUrgency() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(200))
        setup.guidance.renderBudget = .milliseconds(50)
        setup.guidance.relaxedRenderBudget = .seconds(2)

        setup.guidance.announce("In 300 Metern: Rechts abbiegen", urgency: .normal)
        #expect(await waitUntil { setup.audio.played.count == 1 })
        #expect(setup.system.spoken.isEmpty)

        setup.guidance.announce("Links abbiegen", urgency: .immediate)
        #expect(await waitUntil { setup.system.spoken == ["Links abbiegen"] })
    }

    @Test("Während eines laufenden Renders geht eine neue Ansage sofort an die Systemstimme")
    func busyRendererFallsBack() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(500))
        setup.guidance.prefetch(["Wenden"])
        #expect(await waitUntil { setup.guidance.isRendering })

        setup.guidance.announce("Jetzt rechts abbiegen")
        #expect(await waitUntil { setup.system.spoken == ["Jetzt rechts abbiegen"] })
        #expect(await setup.engine.rendered == ["Wenden"])
    }

    @Test("Eine neuere Ansage verwirft eine ältere, die noch rendert")
    func newerAnnouncementWins() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(100))
        setup.guidance.prefetch(["B"])
        #expect(await waitUntil { await setup.engine.rendered == ["B"] && !setup.guidance.isRendering })

        setup.guidance.announce("Ansage A")
        setup.guidance.announce("B")
        #expect(await waitUntil { setup.audio.played == [1] })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(setup.audio.played == [1])
        #expect(setup.system.spoken.isEmpty)
    }

    @Test("Stummschalten während des Renderns: nichts wird gespielt")
    func muteDropsPendingAnnouncement() async {
        let setup = await makeReadyGuidance(renderDelay: .milliseconds(100))
        setup.guidance.announce("Rechts abbiegen")
        setup.guidance.isMuted = true
        try? await Task.sleep(for: .milliseconds(300))
        #expect(setup.audio.played.isEmpty)
        #expect(setup.system.spoken.isEmpty)
    }

    @Test("Memory Warning entlädt das Modell, danach nur noch Systemstimme")
    func memoryWarningSuspends() async {
        let setup = await makeReadyGuidance()
        setup.guidance.handleMemoryWarning()
        #expect(setup.guidance.neuralState == .suspended)
        #expect(await waitUntil { await setup.engine.unloadCount == 1 })

        setup.guidance.announce("Rechts abbiegen")
        #expect(await waitUntil { setup.system.spoken == ["Rechts abbiegen"] })

        // Kein erneutes Laden während derselben Fahrt.
        await setup.guidance.prepare(voice: .martin, directory: URL(filePath: "/tmp"))
        #expect(setup.guidance.neuralState == .suspended)
    }

    @Test("Wenig freier Speicher vor einem Render entlädt vorsorglich")
    func lowMemoryUnloadsBeforeRender() async {
        let setup = await makeReadyGuidance()
        setup.memory.available = VoiceGuidance.unloadFloor - 1
        setup.guidance.announce("Rechts abbiegen")
        #expect(setup.guidance.neuralState == .suspended)
        #expect(await waitUntil { setup.system.spoken == ["Rechts abbiegen"] })
        #expect(await setup.engine.rendered.isEmpty)
    }

    @Test("Unter der Prefetch-Schwelle wird nicht vorab gerendert")
    func lowMemorySkipsPrefetch() async {
        let setup = await makeReadyGuidance()
        setup.memory.available = VoiceGuidance.prefetchFloor - 1
        setup.guidance.prefetch(["Rechts abbiegen"])
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await setup.engine.rendered.isEmpty)
        #expect(setup.guidance.neuralState == .ready)
    }

    @Test("Ohne genug Speicher wird das Modell gar nicht erst geladen")
    func insufficientMemorySkipsLoad() async {
        let engine = FakeSpeechEngine()
        let guidance = VoiceGuidance(
            system: FakeSystemSpeech(),
            audio: FakeAudioOutput(),
            makeEngine: { _ in engine },
            availableMemory: { 200 * 1024 * 1024 },
            observesSystemEvents: false
        )
        await guidance.prepare(voice: .martin, directory: URL(filePath: "/tmp"))
        #expect(guidance.neuralState == .inactive)
    }
}

// MARK: - Download und Installation

/// Schreibt die Dateien eines Manifests als Platzhalter, optional verzögert oder mit Fehler.
final class FakeDownloader: ModelDownloading, @unchecked Sendable {
    var delay: Duration = .zero
    var error: (any Error)?

    func download(_ manifest: ModelManifest, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("teil".utf8).write(to: directory.appending(path: "teil.bin"))
        progress(0.5)
        if delay > .zero { try await Task.sleep(for: delay) }
        if let error { throw error }
        for file in manifest.files {
            let url = try ModelManifest.destination(for: file.path, in: directory)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        progress(1)
    }
}

@MainActor
@Suite("Stimmen laden")
struct NeuralVoiceStoreTests {
    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "NeuralVoiceStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func waitForDownload(_ store: NeuralVoiceStore) async -> Bool {
        await waitUntil { !store.isDownloading }
    }

    @Test("Download installiert atomar mit Marker und ohne Teil-Ordner")
    func installs() async {
        let root = makeRoot()
        let store = NeuralVoiceStore(root: root, downloader: FakeDownloader(), availableCapacity: { .max })
        #expect(store.state(of: .martin) == .notInstalled)

        store.download(.martin)
        #expect(await waitForDownload(store))
        #expect(store.state(of: .martin) == .installed)
        #expect(store.installedDirectory(for: .martin) != nil)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "martin.partial").path))
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "martin/vocab_index.json").path))

        // Ein neuer Store erkennt die Installation am Marker.
        let reloaded = NeuralVoiceStore(root: root, downloader: FakeDownloader(), availableCapacity: { .max })
        #expect(reloaded.state(of: .martin) == .installed)
        #expect(reloaded.state(of: .victoria) == .notInstalled)
    }

    @Test("Zu wenig Speicherplatz: Fehler ohne Download")
    func checksCapacity() {
        let store = NeuralVoiceStore(root: makeRoot(), downloader: FakeDownloader(), availableCapacity: { 100 * 1024 * 1024 })
        store.download(.martin)
        guard case .failed(let message) = store.state(of: .martin) else {
            Issue.record("Erwartet: Fehler wegen Speicherplatz")
            return
        }
        #expect(message.contains("Speicherplatz"))
        #expect(!store.isDownloading)
    }

    @Test("Abbruch räumt den Teil-Ordner auf und ignoriert späte Ergebnisse")
    func cancelCleansUp() async {
        let root = makeRoot()
        let downloader = FakeDownloader()
        downloader.delay = .seconds(2)
        let store = NeuralVoiceStore(root: root, downloader: downloader, availableCapacity: { .max })
        let partial = root.appending(path: "martin.partial")

        store.download(.martin)
        #expect(await waitUntil { FileManager.default.fileExists(atPath: partial.appending(path: "teil.bin").path) })
        store.cancelDownload(.martin)
        #expect(store.state(of: .martin) == .notInstalled)
        #expect(await waitUntil { !FileManager.default.fileExists(atPath: partial.path) })
        #expect(store.state(of: .martin) == .notInstalled)
    }

    @Test("Fehlgeschlagener Download hinterlässt keinen Teil-Ordner")
    func failureCleansUp() async {
        let root = makeRoot()
        let downloader = FakeDownloader()
        downloader.error = ModelDownloadError.checksumMismatch(path: "weight.bin")
        let store = NeuralVoiceStore(root: root, downloader: downloader, availableCapacity: { .max })

        store.download(.martin)
        #expect(await waitForDownload(store))
        guard case .failed = store.state(of: .martin) else {
            Issue.record("Erwartet: Fehler")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "martin.partial").path))
    }

    @Test("Reste abgebrochener Downloads werden beim Start gelöscht")
    func removesLeftovers() throws {
        let root = makeRoot()
        let leftover = root.appending(path: "victoria.partial")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        _ = NeuralVoiceStore(root: root, downloader: FakeDownloader(), availableCapacity: { .max })
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }

    @Test("Ordner nicht mehr angebotener Stimmen werden beim Start gelöscht")
    func removesUnknownVoices() throws {
        let root = makeRoot()
        let orphan = root.appending(path: "martinCompact")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        _ = NeuralVoiceStore(root: root, downloader: FakeDownloader(), availableCapacity: { .max })
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
    }

    @Test("Löschen entfernt die Stimme")
    func deletes() async {
        let root = makeRoot()
        let store = NeuralVoiceStore(root: root, downloader: FakeDownloader(), availableCapacity: { .max })
        store.download(.victoria)
        #expect(await waitForDownload(store))
        store.delete(.victoria)
        #expect(store.state(of: .victoria) == .notInstalled)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "victoria").path))
    }

    @Test("Mehrere Stimmen laden parallel; Abbruch betrifft nur eine")
    func parallelDownloads() async {
        let root = makeRoot()
        let downloader = FakeDownloader()
        downloader.delay = .milliseconds(500)
        let store = NeuralVoiceStore(root: root, downloader: downloader, availableCapacity: { .max })

        store.download(.martin)
        store.download(.victoria)
        #expect(store.isDownloading(.martin) && store.isDownloading(.victoria))

        store.cancelDownload(.victoria)
        #expect(store.state(of: .victoria) == .notInstalled)
        #expect(store.isDownloading(.martin))

        #expect(await waitForDownload(store))
        #expect(store.state(of: .martin) == .installed)
        #expect(store.state(of: .victoria) == .notInstalled)
    }

    @Test("Platzprüfung rechnet laufende Downloads mit ein")
    func capacityIncludesRunningDownloads() {
        let downloader = FakeDownloader()
        downloader.delay = .seconds(5)
        // Reicht für Martin allein, nicht aber zusätzlich für Victoria.
        let capacity = NeuralVoice.martin.manifest.totalSize + NeuralVoiceStore.storageReserve + 50 * 1024 * 1024
        let store = NeuralVoiceStore(root: makeRoot(), downloader: downloader, availableCapacity: { capacity })
        store.download(.martin)
        #expect(store.isDownloading(.martin))
        store.download(.victoria)
        guard case .failed = store.state(of: .victoria) else {
            Issue.record("Erwartet: Fehler wegen Speicherplatz")
            return
        }
        store.cancelDownload(.martin)
    }
}
