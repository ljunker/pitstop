import AVFoundation
import Observation

/// Gibt Navigationsansagen aus. Als Protokoll, damit Tests die Ansagen mitschneiden können.
protocol SpeechAnnouncing: AnyObject {
    func announce(_ text: String)
}

/// Sprachansagen per `AVSpeechSynthesizer`. Andere Audioquellen (Musik, Podcasts) werden
/// während einer Ansage je nach `mixMode` leiser gestellt oder pausiert und danach wieder freigegeben.
@Observable
final class VoiceGuidance: NSObject, SpeechAnnouncing, AVSpeechSynthesizerDelegate {
    var isMuted = false {
        didSet {
            if isMuted { synthesizer.stopSpeaking(at: .immediate) }
        }
    }

    @ObservationIgnored var mixMode: AudioMixMode = .duck

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    // MapKit liefert die Anweisungen in der Gerätesprache, also auch in ihr vorlesen.
    @ObservationIgnored private let voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func announce(_ text: String) {
        guard !isMuted, !text.isEmpty else { return }
        // Ohne Misch-Optionen pausiert iOS andere Wiedergabe und setzt sie nach der Freigabe fort.
        let options: AVAudioSession.CategoryOptions = switch mixMode {
        case .duck: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
        case .interrupt: []
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice

        // Die Session-Aufrufe können blockieren und laufen deshalb abseits des Main Threads.
        // Die Kette hält Aktivieren, Sprechen und Freigeben in der Reihenfolge ihres Auftretens.
        enqueueSessionWork { [weak self] in
            await Self.activateSession(options: options)
            guard let self, !self.isMuted else { return }
            self.synthesizer.speak(utterance)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.deactivateSessionIfIdle()
        }
    }

    // MARK: - Audio-Session

    @ObservationIgnored private var sessionWork: Task<Void, Never>?

    private func enqueueSessionWork(_ work: @escaping @MainActor () async -> Void) {
        let previous = sessionWork
        sessionWork = Task {
            await previous?.value
            await work()
        }
    }

    private func deactivateSessionIfIdle() {
        // Erst freigeben, wenn keine weitere Ansage mehr in der Warteschlange steht.
        guard !synthesizer.isSpeaking else { return }
        enqueueSessionWork { [weak self] in
            // Eine zwischenzeitlich gestartete Ansage braucht die Session noch.
            guard let self, !self.synthesizer.isSpeaking else { return }
            await Self.deactivateSession()
        }
    }

    @concurrent
    nonisolated private static func activateSession(options: AVAudioSession.CategoryOptions) async {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: options)
        try? session.setActive(true)
    }

    @concurrent
    nonisolated private static func deactivateSession() async {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
