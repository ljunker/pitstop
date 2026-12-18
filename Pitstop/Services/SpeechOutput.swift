import AVFoundation
import os

/// Ausgabe über eine Systemstimme. Als Protokoll, damit Tests mitschneiden können.
protocol SystemSpeechOutput: AnyObject {
    var isSpeaking: Bool { get }
    /// Nach dem Ende oder Abbruch einer Ansage.
    var onFinish: (() -> Void)? { get set }
    func speak(_ text: String, voice: AVSpeechSynthesisVoice?)
    func stop()
}

/// Ausgabe gerenderter Neural-Sprache.
protocol NeuralAudioOutput: AnyObject {
    var isPlaying: Bool { get }
    /// Wenn eine Wiedergabe von außen endet, z. B. durch einen Wechsel der Audio-Route.
    var onInterrupted: (() -> Void)? { get set }
    func play(_ speech: RenderedSpeech, completion: @escaping () -> Void) throws
    func stop()
    /// Engine anhalten, bevor die Audio-Session freigegeben wird.
    func pause()
    /// Nach Routenwechsel oder Unterbrechung vor dem nächsten Abspielen neu verbinden.
    func setNeedsRestart()
    /// Nach einem Reset der Media Services alles neu anlegen.
    func reset()
}

// MARK: - Systemstimme

final class SystemSpeech: NSObject, SystemSpeechOutput, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    var onFinish: (() -> Void)?
    /// Übergebene, noch nicht beendete Sätze. `synthesizer.isSpeaking` wird erst wahr, wenn die
    /// Ausgabe tatsächlich beginnt; bis dahin darf z. B. keine Bemerkung dazwischenspielen.
    private var queuedUtterances = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { synthesizer.isSpeaking || queuedUtterances > 0 }

    func speak(_ text: String, voice: AVSpeechSynthesisVoice?) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        queuedUtterances += 1
        synthesizer.speak(utterance)
    }

    func stop() {
        guard isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func utteranceEnded() {
        queuedUtterances = max(0, queuedUtterances - 1)
        onFinish?()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.utteranceEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.utteranceEnded() }
    }
}

// MARK: - Neural-Wiedergabe

/// Spielt gerenderte Sprache über `AVAudioEngine`.
///
/// Die Engine stoppt bei jedem Wechsel der Audio-Route (CarPlay, Bluetooth, Kopfhörer) und nach
/// Anrufen. Ohne Neustart bliebe sie danach stumm: Ein Konfigurationswechsel markiert sie deshalb,
/// und vor dem nächsten Abspielen wird der Player neu verbunden und die Engine gestartet.
final class NeuralAudioPlayer: NeuralAudioOutput {
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var connectedFormat: AVAudioFormat?
    private var needsRestart = true
    private var isAttached = false
    /// Unterscheidet Abschlussmeldungen gestoppter Puffer von der aktuellen Wiedergabe.
    private var playbackToken = 0
    private var configurationObserver: Task<Void, Never>?

    private(set) var isPlaying = false
    var onInterrupted: (() -> Void)?

    private static let log = Logger(subsystem: "de.kryptikk.Pitstop", category: "NeuralAudioPlayer")

    init() {
        observeConfigurationChanges()
    }

    func play(_ speech: RenderedSpeech, completion: @escaping () -> Void) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: speech.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(speech.samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            throw PlaybackError.invalidFormat
        }
        buffer.frameLength = AVAudioFrameCount(speech.samples.count)
        speech.samples.withUnsafeBufferPointer { samples in
            guard let base = samples.baseAddress else { return }
            channel.update(from: base, count: samples.count)
        }

        try ensureRunning(with: format)
        playbackToken += 1
        let token = playbackToken
        isPlaying = true
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, token == self.playbackToken else { return }
                self.isPlaying = false
                completion()
            }
        }
        player.play()
    }

    func stop() {
        guard isPlaying else { return }
        playbackToken += 1
        isPlaying = false
        player.stop()
    }

    func pause() {
        guard !isPlaying, engine.isRunning else { return }
        engine.stop()
    }

    func setNeedsRestart() {
        needsRestart = true
    }

    func reset() {
        configurationObserver?.cancel()
        let wasPlaying = isPlaying
        playbackToken += 1
        isPlaying = false
        engine.stop()
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        isAttached = false
        connectedFormat = nil
        needsRestart = true
        observeConfigurationChanges()
        if wasPlaying { onInterrupted?() }
    }

    private func ensureRunning(with format: AVAudioFormat) throws {
        if !isAttached {
            engine.attach(player)
            isAttached = true
            needsRestart = true
        }
        if needsRestart || connectedFormat != format {
            if engine.isRunning { engine.stop() }
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            connectedFormat = format
            needsRestart = false
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    private func observeConfigurationChanges() {
        let engine = engine
        configurationObserver = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .AVAudioEngineConfigurationChange, object: engine) {
                guard let self else { return }
                Self.log.info("Audio-Konfiguration geändert, Engine wird vor der nächsten Ansage neu gestartet")
                self.needsRestart = true
                // Die Engine ist gestoppt; eine laufende Ansage ist damit beendet.
                if self.isPlaying {
                    self.playbackToken += 1
                    self.isPlaying = false
                    self.onInterrupted?()
                }
            }
        }
    }

    enum PlaybackError: Error {
        case invalidFormat
    }
}
