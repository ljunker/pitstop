import AVFoundation
import Observation

/// Gibt Navigationsansagen aus. Als Protokoll, damit Tests die Ansagen mitschneiden können.
protocol SpeechAnnouncing: AnyObject {
    func announce(_ text: String)
}

/// Sprachansagen per `AVSpeechSynthesizer`. Andere Audioquellen (Musik, Podcasts) werden
/// während einer Ansage leiser gestellt und danach wieder freigegeben.
@Observable
final class VoiceGuidance: NSObject, SpeechAnnouncing, AVSpeechSynthesizerDelegate {
    var isMuted = false {
        didSet {
            if isMuted { synthesizer.stopSpeaking(at: .immediate) }
        }
    }

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    // MapKit liefert die Anweisungen in der Gerätesprache, also auch in ihr vorlesen.
    @ObservationIgnored private let voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func announce(_ text: String) {
        guard !isMuted, !text.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Erst freigeben, wenn keine weitere Ansage mehr in der Warteschlange steht.
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
