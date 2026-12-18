import Foundation
#if canImport(KokoroTTS)
import CoreML
import KokoroTTS
#endif

/// Gerenderte Sprache: Mono-Samples als Float. `Sendable`, damit sie aus dem Engine-Actor
/// zurück auf den Main Actor kommen; der `AVAudioPCMBuffer` entsteht erst beim Abspielen.
nonisolated struct RenderedSpeech: Sendable, Equatable {
    var samples: [Float]
    var sampleRate: Double

    var duration: TimeInterval { Double(samples.count) / sampleRate }
}

/// Eine Neural-TTS-Engine; derzeit Kokoro in FP16 über speech-swift (`KokoroFP16Engine`).
///
/// Eine palettierte 8-Bit-Fassung wurde verworfen: Core ML entpackt deren Gewichte auf der CPU
/// vollständig (620–750 MB geladen, bis knapp 2 GB beim Rendern langer Sätze), während FP16 die
/// Gewichte gemappt aus der Datei liest (im Simulator 33 MB Footprint).
protocol NeuralSpeechEngine: Actor {
    /// Grobe Speicherlast des geladenen Modells, für die Prüfung vor dem Laden.
    nonisolated var estimatedMemory: Int { get }
    func load(voice: NeuralVoice, from directory: URL) async throws
    func render(_ text: String) async throws -> RenderedSpeech
    func unload()
}

nonisolated enum NeuralSpeechError: LocalizedError {
    case notLoaded
    case unavailable

    var errorDescription: String? {
        switch self {
        case .notLoaded: "Die Neural-Stimme ist nicht geladen."
        case .unavailable: "Die Neural-Stimme ist in diesem Build nicht verfügbar."
        }
    }
}

nonisolated enum NeuralSpeechEngines {
    /// Engine für die gewählte Stimme, `nil`, wenn das Kokoro-Paket nicht eingebunden ist.
    static func make(for voice: NeuralVoice) -> (any NeuralSpeechEngine)? {
        #if canImport(KokoroTTS)
        KokoroFP16Engine()
        #else
        nil
        #endif
    }
}

#if canImport(KokoroTTS)
/// Kokoro-82M (FP16, Core ML) über das Paket speech-swift.
///
/// `synthesize` ist synchron und braucht Hunderte Millisekunden. Damit es keinen Thread des
/// kooperativen Pools blockiert, läuft der Actor auf einer eigenen seriellen Dispatch-Queue.
actor KokoroFP16Engine: NeuralSpeechEngine {
    private let queue = DispatchSerialQueue(label: "de.kryptikk.Pitstop.NeuralSpeech", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Gewichte ~325 MB plus Laufzeitpuffer.
    nonisolated let estimatedMemory = 450 * 1024 * 1024

    private var model: KokoroTTSModel?
    private var voiceId = ""

    func load(voice: NeuralVoice, from directory: URL) async throws {
        // Nur aus dem lokalen Ordner laden; der Download läuft gepinnt über `ModelDownloader`.
        // Ohne GPU, weil Ansagen auch bei gesperrtem Bildschirm laufen müssen.
        let model = try await KokoroTTSModel.fromPretrained(
            modelId: voice.manifest.repo,
            voice: voice.voiceId,
            cacheDir: directory,
            offlineMode: true,
            computeUnits: .cpuAndNeuralEngine,
            warmUp: false
        )
        // Das Warm-up ist synchron und läuft so auf der eigenen Queue statt im Pool.
        try model.warmUp()
        self.model = model
        voiceId = voice.voiceId
    }

    func render(_ text: String) async throws -> RenderedSpeech {
        guard let model else { throw NeuralSpeechError.notLoaded }
        let samples = try model.synthesize(text: text, voice: voiceId, language: "de")
        return RenderedSpeech(samples: samples, sampleRate: Double(KokoroTTSModel.outputSampleRate))
    }

    func unload() {
        model = nil
    }
}
#endif
