import AVFoundation
import Observation
import UIKit
import os

/// Gibt Navigationsansagen aus. Als Protokoll, damit Tests die Ansagen mitschneiden können.
protocol SpeechAnnouncing: AnyObject {
    func announce(_ text: String, urgency: AnnouncementUrgency)
    /// Rendert absehbare Ansagen vorab, damit sie ohne Verzögerung kommen. Optional.
    func prefetch(_ texts: [String])
    /// Spricht eine Bemerkung des Beifahrers nach der laufenden bzw. anstehenden Ansage, sonst
    /// sofort. `false`, wenn sie jetzt nicht spielbar ist (kein Cache-Treffer, Neural-Stimme nicht
    /// bereit, stumm); dann darf es später erneut versucht werden. Einmal angenommen, entfällt
    /// sie trotzdem, sobald eine neue Ansage kommt oder stumm geschaltet wird.
    @discardableResult
    func remark(_ text: String) -> Bool
    /// Rendert absehbare Bemerkungen mit niedrigerer Priorität als Ansagen vor. `reserved` hat
    /// einen eigenen Cache-Platz, den die übrigen Bemerkungen nicht verdrängen.
    func prefetchRemarks(_ texts: [String], reserved: String?)
}

extension SpeechAnnouncing {
    func announce(_ text: String) {
        announce(text, urgency: .normal)
    }

    func prefetch(_ texts: [String]) {}

    @discardableResult
    func remark(_ text: String) -> Bool { false }

    func prefetchRemarks(_ texts: [String], reserved: String?) {}
}

/// Wie lange eine Ansage auf die Neural-Stimme warten darf, bevor die Systemstimme spricht.
nonisolated enum AnnouncementUrgency: Sendable {
    /// Manöver jetzt: jede Verzögerung ist spürbar.
    case immediate
    /// Vorankündigungen und Statussätze: eine Sekunde Verzögerung ist unkritisch
    /// (bei 50 km/h rund 14 m bei 1 km bzw. 300 m Vorlauf).
    case normal
}

/// Sprachansagen mit deutscher Neural-Stimme (Kokoro) und `AVSpeechSynthesizer` als Rückfall.
///
/// Andere Audioquellen werden während einer Ansage je nach `mixMode` leiser gestellt oder
/// pausiert und danach wieder freigegeben. Die Neural-Stimme ist reine Kür: Ist das Modell nicht
/// geladen, zu langsam, der Speicher knapp oder die Audio-Engine gestört, spricht sofort eine
/// passende Systemstimme. Keine Ansage wartet auf das Laden des Modells.
///
/// - Vorab-Rendern: Die Navigation meldet die absehbaren Texte (`prefetch`), sie liegen dann
///   gerendert im Cache. Ein Cache-Treffer spielt ohne Verzögerung.
/// - Zeitbudget: Ein Live-Render muss je nach Dringlichkeit in `renderBudget` bzw.
///   `relaxedRenderBudget` fertig sein, sonst spricht die Systemstimme. Ein Render lässt sich nicht abbrechen; solange einer läuft, gehen weitere
///   nicht gecachte Ansagen direkt an die Systemstimme, damit sich nichts staut.
/// - Generationsnummer: Jede Ansage, Stummschaltung und Unterbrechung zählt sie hoch. Abgespielt
///   wird nur, was zur aktuellen Generation gehört; veraltete Ansagen werden verworfen.
/// - Bemerkungen (`remark`): zählen die Generation nicht hoch, sondern hängen sich an die
///   aktuelle. Sie spielen erst, wenn die Ansage dieser Generation zu Ende ist, und nur aus dem
///   eigenen kleinen Cache. Jede neue Ansage bricht sie damit ab, und sie belegen nie den
///   Renderer, wenn eine Ansage ihn braucht.
@Observable
final class VoiceGuidance: SpeechAnnouncing {
    enum NeuralState: Equatable {
        case inactive
        case loading
        case ready
        /// Wegen Speicherdrucks entladen; bis `release()` kein erneutes Laden.
        case suspended
    }

    var isMuted = false {
        didSet {
            guard isMuted else {
                if oldValue { onUnmute?() }
                return
            }
            generation &+= 1
            pendingRemark = nil
            stopPlayback()
            deactivateSessionIfIdle()
        }
    }

    /// Wird aufgerufen, wenn die Stummschaltung aufgehoben wird.
    @ObservationIgnored var onUnmute: (() -> Void)?

    @ObservationIgnored var mixMode: AudioMixMode = .duck
    private(set) var neuralState: NeuralState = .inactive

    // MARK: Schwellen (mit Instruments kalibrieren)

    /// So lange darf ein Live-Render dauern, bevor die Systemstimme übernimmt.
    @ObservationIgnored var renderBudget: Duration = .milliseconds(400)
    /// Budget für Vorankündigungen und Statussätze. Auf dem iPhone dauert ein Render-Abschnitt
    /// rund 370 ms, zweiteilige Sätze („In 300 Metern: …“) 750–970 ms.
    @ObservationIgnored var relaxedRenderBudget: Duration = .milliseconds(1500)
    nonisolated static let cacheLimit = 12
    /// Plätze für wechselnde Bemerkungen, zusätzlich zu `cacheLimit`.
    nonisolated static let remarkCacheLimit = 3
    /// Bemerkungen über die Systemstimme sprechen, wenn die Neural-Stimme fehlt. Mit der
    /// Roboterstimme sind sie nicht witzig, deshalb aus.
    nonisolated static let remarksUseSystemVoice = false
    /// Freier Speicher, der nach dem Laden des Modells mindestens übrig bleiben muss.
    nonisolated static let loadReserve = 250 * 1024 * 1024
    /// Darunter wird nicht mehr vorab gerendert.
    nonisolated static let prefetchFloor = 250 * 1024 * 1024
    /// Darunter wird das Modell vorsorglich entladen. Im Hintergrund beendet iOS Apps unter
    /// Speicherdruck oft ohne vorherige Memory Warning.
    nonisolated static let unloadFloor = 150 * 1024 * 1024

    // MARK: Abhängigkeiten

    @ObservationIgnored private let system: any SystemSpeechOutput
    @ObservationIgnored private let audio: any NeuralAudioOutput
    @ObservationIgnored private let makeEngine: (NeuralVoice) -> (any NeuralSpeechEngine)?
    @ObservationIgnored private let availableMemory: () -> Int?

    // MARK: Zustand

    // MapKit liefert die Anweisungen in der Gerätesprache, also auch in ihr vorlesen.
    @ObservationIgnored private let defaultVoice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    /// Systemstimme mit gleichem Geschlecht wie die Neural-Stimme, solange diese aktiv ist.
    @ObservationIgnored private var fallbackVoice: AVSpeechSynthesisVoice?
    @ObservationIgnored private var engine: (any NeuralSpeechEngine)?
    /// Hochgezählt bei jedem Laden und Entladen; Ergebnisse alter Engines werden verworfen.
    @ObservationIgnored private var engineEpoch = 0
    /// Stimme, die gerade lädt oder geladen ist; `nil` nach `release()`.
    @ObservationIgnored private(set) var activeVoice: NeuralVoice?
    @ObservationIgnored private(set) var generation: UInt64 = 0
    @ObservationIgnored private var cache: [String: RenderedSpeech] = [:]
    @ObservationIgnored private var cacheOrder: [String] = []
    /// Der laufende Render. Er ist nicht abbrechbar; eine Ansage desselben Texts wartet auf ihn.
    @ObservationIgnored private var inFlight: (id: Int, text: String, task: Task<RenderedSpeech?, Never>)?
    @ObservationIgnored private var renderCounter = 0
    var isRendering: Bool { inFlight != nil }
    @ObservationIgnored private var prefetchQueue: [String] = []
    @ObservationIgnored private var observers: [Task<Void, Never>] = []

    // MARK: Zustand der Bemerkungen

    /// Wechselnde Bemerkungen, höchstens `remarkCacheLimit`, älteste zuerst.
    @ObservationIgnored private var remarkCache: [(text: String, speech: RenderedSpeech)] = []
    /// Fester Platz für eine Bemerkung, die ohne Vorlauf kommen muss (Abbruch).
    @ObservationIgnored private var reservedRemark: (text: String, speech: RenderedSpeech?)?
    @ObservationIgnored private var remarkPrefetchQueue: [String] = []
    /// Angenommene Bemerkung, die auf das Ende der Ansage ihrer Generation wartet.
    @ObservationIgnored private var pendingRemark: (text: String, speech: RenderedSpeech?, generation: UInt64)?
    /// Generation einer Ansage, die angenommen, aber noch nicht abgespielt wird (z. B. beim Rendern).
    @ObservationIgnored private var announcementPending: UInt64?

    private enum RenderTarget {
        case announcement
        case remark
        case reservedRemark
    }

    private static let log = Logger(subsystem: "de.kryptikk.Pitstop", category: "VoiceGuidance")

    init(
        system: (any SystemSpeechOutput)? = nil,
        audio: (any NeuralAudioOutput)? = nil,
        makeEngine: @escaping (NeuralVoice) -> (any NeuralSpeechEngine)? = NeuralSpeechEngines.make,
        availableMemory: @escaping () -> Int? = VoiceGuidance.processAvailableMemory,
        observesSystemEvents: Bool = true
    ) {
        self.system = system ?? SystemSpeech()
        self.audio = audio ?? NeuralAudioPlayer()
        self.makeEngine = makeEngine
        self.availableMemory = availableMemory
        self.system.onFinish = { [weak self] in self?.playbackEnded() }
        self.audio.onInterrupted = { [weak self] in self?.playbackEnded() }
        if observesSystemEvents { observeSystemEvents() }
    }

    // MARK: - Neural-Stimme laden und entladen

    /// Lädt die Neural-Stimme für die anstehende Fahrt. Ansagen laufen währenddessen über die
    /// Systemstimme weiter.
    func prepare(voice: NeuralVoice, directory: URL) async {
        guard neuralState == .inactive else {
            Self.log.debug("Neural-Stimme nicht geladen: Zustand \(String(describing: self.neuralState), privacy: .public)")
            return
        }
        fallbackVoice = Self.fallbackVoice(for: voice)
        Self.log.debug("Systemstimme als Rückfall: \(self.fallbackVoice?.name ?? "Standard", privacy: .public)")
        guard let engine = makeEngine(voice) else {
            Self.log.error("Neural-Stimme nicht verfügbar: KokoroTTS ist nicht eingebunden")
            return
        }
        if let available = availableMemory(), available < engine.estimatedMemory + Self.loadReserve {
            Self.log.notice("Neural-Stimme nicht geladen: nur \(available / 1_048_576) MB frei")
            return
        }
        neuralState = .loading
        activeVoice = voice
        engineEpoch += 1
        let epoch = engineEpoch
        let start = ContinuousClock.now
        Self.log.debug("Lade Neural-Stimme \(voice.rawValue, privacy: .public) …")
        do {
            try await engine.load(voice: voice, from: directory)
            guard epoch == engineEpoch, neuralState == .loading else {
                await engine.unload()
                return
            }
            self.engine = engine
            neuralState = .ready
            let elapsed = ContinuousClock.now - start
            Self.log.debug("Neural-Stimme \(voice.rawValue, privacy: .public) geladen in \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds])), privacy: .public)")
            // Für die Kalibrierung von `prefetchFloor` und `unloadFloor`.
            if let available = availableMemory() {
                Self.log.debug("Freier Speicher nach dem Laden: \(available / 1_048_576) MB")
            }
            pumpPrefetch()
        } catch {
            guard epoch == engineEpoch else { return }
            Self.log.error("Neural-Stimme konnte nicht geladen werden: \(error.localizedDescription, privacy: .public)")
            neuralState = .inactive
            activeVoice = nil
        }
    }

    /// Entlädt das Modell (mehrere hundert MB) nach der Fahrt. Eine laufende Ansage spielt zu Ende.
    func release() {
        unloadEngine()
        neuralState = .inactive
        activeVoice = nil
        fallbackVoice = nil
    }

    private func unloadEngine() {
        engineEpoch += 1
        let engine = self.engine
        self.engine = nil
        cache.removeAll()
        cacheOrder.removeAll()
        prefetchQueue.removeAll()
        dropRemarkCache()
        if let engine {
            Task { await engine.unload() }
        }
    }

    /// Wechselt für den Rest der Fahrt zur Systemstimme, um Jetsam zu vermeiden.
    private func suspendNeural(reason: String) {
        guard neuralState == .ready || neuralState == .loading else { return }
        Self.log.notice("Neural-Stimme entladen: \(reason, privacy: .public)")
        unloadEngine()
        neuralState = .suspended
    }

    // MARK: - Ansagen

    func announce(_ text: String, urgency: AnnouncementUrgency) {
        guard !isMuted, !text.isEmpty else { return }
        generation &+= 1
        let current = generation
        announcementPending = current
        // Eine neue Ansage ersetzt eine noch laufende, die damit überholt ist – auch eine Bemerkung.
        pendingRemark = nil
        stopPlayback()

        guard neuralState == .ready, let engine, ensureMemoryHeadroom() else {
            Self.log.debug("Ansage über Systemstimme, Neural-Stimme \(String(describing: self.neuralState), privacy: .public)")
            speakWithSystemVoice(text, generation: current)
            return
        }
        if let cached = cachedSpeech(for: text) {
            Self.log.debug("Ansage neural aus dem Cache")
            playNeural(cached, text: text, generation: current)
            return
        }
        let render: Task<RenderedSpeech?, Never>
        if let inFlight {
            // Ein laufender Render ist nicht abbrechbar. Ist es derselbe Text (typisch: das
            // Vorab-Rendern hat ihn gerade begonnen), auf ihn warten; sonst käme die Ansage
            // erst nach ihm und damit zu spät.
            guard inFlight.text == text else {
                Self.log.debug("Ansage über Systemstimme: es läuft noch ein anderer Render")
                speakWithSystemVoice(text, generation: current)
                return
            }
            render = inFlight.task
        } else {
            render = startRender(text, engine: engine)
        }
        let budget = urgency == .immediate ? renderBudget : relaxedRenderBudget
        Task {
            let speech = await Self.value(of: render, within: budget)
            guard current == generation else { return }
            if let speech {
                Self.log.debug("Ansage neural, live gerendert")
                playNeural(speech, text: text, generation: current)
            } else {
                Self.log.debug("Ansage über Systemstimme: Zeitbudget überschritten")
                speakWithSystemVoice(text, generation: current)
            }
        }
    }

    func prefetch(_ texts: [String]) {
        var seen = Set<String>()
        prefetchQueue = texts.filter { !$0.isEmpty && cache[$0] == nil && seen.insert($0).inserted }
        pumpPrefetch()
    }

    // MARK: - Bemerkungen

    @discardableResult
    func remark(_ text: String) -> Bool {
        guard !isMuted, !text.isEmpty else { return false }
        let speech: RenderedSpeech?
        if neuralState == .ready, engine != nil, let cached = cachedRemark(for: text) {
            speech = cached
        } else if Self.remarksUseSystemVoice {
            speech = nil
        } else {
            Self.log.debug("Bemerkung verworfen: \(self.neuralState == .ready ? "nicht im Cache" : "Neural-Stimme nicht bereit", privacy: .public)")
            return false
        }
        pendingRemark = (text, speech, generation)
        playPendingRemarkIfIdle()
        return true
    }

    func prefetchRemarks(_ texts: [String], reserved: String?) {
        // Nicht mehr vorhergesagte Bemerkungen geben ihren Platz frei.
        let wanted = Set(texts)
        remarkCache.removeAll { !wanted.contains($0.text) }
        if let reserved, !reserved.isEmpty {
            if reservedRemark?.text != reserved { reservedRemark = (reserved, nil) }
        } else {
            reservedRemark = nil
        }
        // Reihenfolge: die vorderste (ausstehende) Bemerkung, dann der reservierte Platz, dann der Rest.
        var queue: [String] = []
        var seen = Set<String>()
        var ordered = Array(texts.prefix(Self.remarkCacheLimit))
        if let reserved = reservedRemark?.text {
            ordered.insert(reserved, at: min(1, ordered.count))
        }
        for text in ordered where !text.isEmpty && cachedRemark(for: text, touch: false) == nil && seen.insert(text).inserted {
            queue.append(text)
        }
        remarkPrefetchQueue = queue
        pumpPrefetch()
    }

    /// Spielt die angenommene Bemerkung, sobald keine Ansage ihrer Generation mehr aussteht oder läuft.
    private func playPendingRemarkIfIdle() {
        guard let remark = pendingRemark else { return }
        guard remark.generation == generation, !isMuted else {
            pendingRemark = nil
            return
        }
        guard announcementPending != generation, !isSpeaking else { return }
        pendingRemark = nil
        if let speech = remark.speech {
            Self.log.debug("Bemerkung neural aus dem Cache")
            playNeural(speech, text: remark.text, generation: generation, fallsBackToSystemVoice: Self.remarksUseSystemVoice)
        } else {
            speakWithSystemVoice(remark.text, generation: generation)
        }
    }

    /// Nach dem Ende einer Wiedergabe: eine wartende Bemerkung spielen oder die Session freigeben.
    private func playbackEnded() {
        playPendingRemarkIfIdle()
        deactivateSessionIfIdle()
    }

    private func cachedRemark(for text: String, touch: Bool = true) -> RenderedSpeech? {
        if let reservedRemark, reservedRemark.text == text, let speech = reservedRemark.speech {
            return speech
        }
        guard let index = remarkCache.firstIndex(where: { $0.text == text }) else { return nil }
        let entry = remarkCache[index]
        if touch {
            remarkCache.remove(at: index)
            remarkCache.append(entry)
        }
        return entry.speech
    }

    private func storeRemark(_ speech: RenderedSpeech, for text: String, reserved: Bool) {
        if reserved {
            if reservedRemark?.text == text { reservedRemark = (text, speech) }
            return
        }
        remarkCache.removeAll { $0.text == text }
        remarkCache.append((text, speech))
        while remarkCache.count > Self.remarkCacheLimit {
            remarkCache.removeFirst()
        }
    }

    /// Bemerkungen sind verzichtbar und geben ihren Speicher als Erste frei.
    private func dropRemarkCache() {
        remarkCache.removeAll()
        reservedRemark = reservedRemark.map { ($0.text, nil) }
        remarkPrefetchQueue.removeAll()
    }

    /// Anzahl gerenderter Bemerkungen im Cache, inklusive reserviertem Platz. Für Tests.
    var cachedRemarkCount: Int { remarkCache.count + (reservedRemark?.speech == nil ? 0 : 1) }

    /// Spielt einen Probesatz ohne Zeitbudget, z. B. in den Einstellungen.
    func speakPreview(_ text: String) async {
        guard neuralState == .ready, let engine else {
            announce(text, urgency: .normal)
            return
        }
        generation &+= 1
        let current = generation
        stopPlayback()
        guard let speech = try? await engine.render(text), current == generation else { return }
        playNeural(speech, text: text, generation: current)
    }

    var isSpeaking: Bool { system.isSpeaking || audio.isPlaying }

    // MARK: - Rendern

    private func startRender(_ text: String, engine: any NeuralSpeechEngine, target: RenderTarget = .announcement) -> Task<RenderedSpeech?, Never> {
        renderCounter += 1
        let id = renderCounter
        let epoch = engineEpoch
        let task = Task {
            let start = ContinuousClock.now
            let speech = try? await engine.render(text)
            if inFlight?.id == id { inFlight = nil }
            let elapsed = ContinuousClock.now - start
            Self.log.debug("Gerendert in \(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public): \(text, privacy: .private)")
            if let speech, epoch == engineEpoch {
                switch target {
                case .announcement: store(speech, for: text)
                case .remark: storeRemark(speech, for: text, reserved: false)
                case .reservedRemark: storeRemark(speech, for: text, reserved: true)
                }
            }
            pumpPrefetch()
            return speech
        }
        // Ansagen dürfen auf einen laufenden Render desselben Texts warten, Bemerkungen nicht:
        // Eine Bemerkung hat keinen Ansagetext, auf den sich eine Ansage stützen könnte.
        inFlight = (id, target == .announcement ? text : "", task)
        return task
    }

    /// Rendert vorab: erst alle Ansagen, dann Bemerkungen. Unter `prefetchFloor` werden zuerst die
    /// Bemerkungen verworfen, danach die Warteschlange der Ansagen.
    private func pumpPrefetch() {
        guard neuralState == .ready, let engine, !isRendering else { return }
        while let next = prefetchQueue.first, cache[next] != nil {
            prefetchQueue.removeFirst()
        }
        while let next = remarkPrefetchQueue.first, cachedRemark(for: next, touch: false) != nil {
            remarkPrefetchQueue.removeFirst()
        }
        guard !prefetchQueue.isEmpty || !remarkPrefetchQueue.isEmpty else { return }
        guard ensureMemoryHeadroom(), hasHeadroom(Self.prefetchFloor) else {
            dropRemarkCache()
            prefetchQueue.removeAll()
            return
        }
        if !prefetchQueue.isEmpty {
            _ = startRender(prefetchQueue.removeFirst(), engine: engine)
            return
        }
        let text = remarkPrefetchQueue.removeFirst()
        _ = startRender(text, engine: engine, target: reservedRemark?.text == text ? .reservedRemark : .remark)
    }

    /// Ergebnis eines Renders, wenn es innerhalb des Budgets kommt, sonst `nil`. Der Render
    /// selbst läuft weiter und landet im Cache.
    private static func value(of render: Task<RenderedSpeech?, Never>, within budget: Duration) async -> RenderedSpeech? {
        await withCheckedContinuation { continuation in
            let gate = ResumeGate()
            let timer = Task {
                try? await Task.sleep(for: budget)
                if gate.claim() { continuation.resume(returning: nil) }
            }
            Task {
                let speech = await render.value
                timer.cancel()
                if gate.claim() { continuation.resume(returning: speech) }
            }
        }
    }

    private func cachedSpeech(for text: String) -> RenderedSpeech? {
        guard let speech = cache[text] else { return nil }
        cacheOrder.removeAll { $0 == text }
        cacheOrder.append(text)
        return speech
    }

    private func store(_ speech: RenderedSpeech, for text: String) {
        if cache[text] == nil { cacheOrder.append(text) }
        cache[text] = speech
        while cacheOrder.count > Self.cacheLimit {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    // MARK: - Speicher

    nonisolated static func processAvailableMemory() -> Int? {
        let available = os_proc_available_memory()
        // Im Simulator und auf dem Mac liefert die Funktion 0: dann gibt es kein Limit.
        return available > 0 ? Int(available) : nil
    }

    private func hasHeadroom(_ floor: Int) -> Bool {
        guard let available = availableMemory() else { return true }
        return available >= floor
    }

    /// Prüft vor jedem Render, ob genug Speicher frei ist, und entlädt sonst vorsorglich.
    private func ensureMemoryHeadroom() -> Bool {
        guard hasHeadroom(Self.unloadFloor) else {
            suspendNeural(reason: "wenig freier Speicher")
            return false
        }
        return true
    }

    func handleMemoryWarning() {
        // Die laufende Wiedergabe bleibt: Ihr Puffer ist klein, ein Abbruch kostete die Anweisung.
        suspendNeural(reason: "Memory Warning")
    }

    // MARK: - Ausgabe

    private var systemVoice: AVSpeechSynthesisVoice? { fallbackVoice ?? defaultVoice }

    private var sessionOptions: AVAudioSession.CategoryOptions {
        // Ohne Misch-Optionen pausiert iOS andere Wiedergabe und setzt sie nach der Freigabe fort.
        switch mixMode {
        case .duck: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
        case .interrupt: []
        }
    }

    private func speakWithSystemVoice(_ text: String, generation current: UInt64) {
        let options = sessionOptions
        let voice = systemVoice
        enqueueSessionWork { [weak self] in
            await Self.activateSession(options: options)
            guard let self else { return }
            guard current == self.generation, !self.isMuted else {
                self.deactivateSessionIfIdle()
                return
            }
            self.system.speak(text, voice: voice)
            self.announcementStarted(current)
        }
    }

    private func playNeural(_ speech: RenderedSpeech, text: String, generation current: UInt64, fallsBackToSystemVoice: Bool = true) {
        let options = sessionOptions
        enqueueSessionWork { [weak self] in
            await Self.activateSession(options: options)
            guard let self else { return }
            guard current == self.generation, !self.isMuted else {
                self.deactivateSessionIfIdle()
                return
            }
            do {
                try self.audio.play(speech) { [weak self] in self?.playbackEnded() }
            } catch {
                Self.log.error("Audio-Engine startet nicht: \(error.localizedDescription, privacy: .public)")
                if fallsBackToSystemVoice { self.system.speak(text, voice: self.systemVoice) }
            }
            self.announcementStarted(current)
        }
    }

    /// Die Ansage dieser Generation spielt (oder ist schon fertig); eine Bemerkung wartet jetzt
    /// nur noch auf das Ende der Wiedergabe.
    private func announcementStarted(_ current: UInt64) {
        guard announcementPending == current else { return }
        announcementPending = nil
        playPendingRemarkIfIdle()
    }

    private func stopPlayback() {
        audio.stop()
        system.stop()
    }

    // MARK: - Systemereignisse

    private func observeSystemEvents() {
        observe(AVAudioSession.interruptionNotification) { guidance, notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            switch raw.flatMap(AVAudioSession.InterruptionType.init) {
            case .began:
                // Anruf o. Ä.: Ansagen verwerfen, nicht nachholen.
                guidance.generation &+= 1
                guidance.stopPlayback()
            case .ended:
                guidance.audio.setNeedsRestart()
            default:
                break
            }
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { guidance, _ in
            guidance.audio.reset()
        }
        observe(UIApplication.didReceiveMemoryWarningNotification) { guidance, _ in
            guidance.handleMemoryWarning()
        }
        observe(UIApplication.didEnterBackgroundNotification) { guidance, _ in
            if guidance.neuralState == .ready { _ = guidance.ensureMemoryHeadroom() }
        }
    }

    private func observe(_ name: Notification.Name, handler: @escaping (VoiceGuidance, Notification) -> Void) {
        observers.append(Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(named: name) {
                guard let self else { return }
                handler(self, notification)
            }
        })
    }

    // MARK: - Audio-Session

    @ObservationIgnored private var sessionWork: Task<Void, Never>?

    private func enqueueSessionWork(_ work: @escaping @MainActor () async -> Void) {
        // Die Session-Aufrufe können blockieren und laufen deshalb abseits des Main Threads.
        // Die Kette hält Aktivieren, Sprechen und Freigeben in der Reihenfolge ihres Auftretens.
        let previous = sessionWork
        sessionWork = Task {
            await previous?.value
            await work()
        }
    }

    private func deactivateSessionIfIdle() {
        // Erst freigeben, wenn keine weitere Ansage mehr in der Warteschlange steht.
        guard !isSpeaking else { return }
        enqueueSessionWork { [weak self] in
            // Eine zwischenzeitlich gestartete Ansage braucht die Session noch.
            guard let self, !self.isSpeaking else { return }
            self.audio.pause()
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

// MARK: - Systemstimme passend zur Neural-Stimme

/// Eine installierte Systemstimme, als reine Daten testbar.
nonisolated struct SystemVoiceCandidate: Equatable, Sendable {
    var identifier: String
    var name: String
    var language: String
    var gender: AVSpeechSynthesisVoiceGender
    /// 1 = Standard, 2 = erweitert, 3 = Premium.
    var quality: Int
}

extension VoiceGuidance {
    /// Wählt eine deutsche Systemstimme mit gleichem Geschlecht und bester Qualität. Bei gleicher
    /// Qualität gewinnen die bevorzugten Namen (Martin → Markus, Yannick; Victoria → Anna, Helena).
    nonisolated static func fallbackVoiceIdentifier(for voice: NeuralVoice, among candidates: [SystemVoiceCandidate]) -> String? {
        func rank(_ candidate: SystemVoiceCandidate) -> Int {
            voice.preferredFallbackNames.firstIndex { candidate.name.hasPrefix($0) } ?? .max
        }
        return candidates
            .filter { $0.language == "de-DE" && $0.gender == voice.gender }
            .max { a, b in
                if a.quality != b.quality { return a.quality < b.quality }
                if rank(a) != rank(b) { return rank(a) > rank(b) }
                return a.name > b.name
            }?
            .identifier
    }

    static func fallbackVoice(for voice: NeuralVoice) -> AVSpeechSynthesisVoice? {
        let candidates = AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .map {
                SystemVoiceCandidate(identifier: $0.identifier, name: $0.name, language: $0.language, gender: $0.gender, quality: $0.quality.rawValue)
            }
        return fallbackVoiceIdentifier(for: voice, among: candidates).flatMap(AVSpeechSynthesisVoice.init(identifier:))
    }
}

/// Lässt genau einen von zwei konkurrierenden Pfaden eine Continuation fortsetzen.
private final class ResumeGate {
    private var claimed = false

    func claim() -> Bool {
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
