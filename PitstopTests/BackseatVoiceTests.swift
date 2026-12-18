import AVFoundation
import Foundation
import Testing
@testable import Pitstop

/// Wiedergabe, die erst endet, wenn der Test es sagt. So lässt sich prüfen, was während einer
/// laufenden Ansage passiert.
@MainActor
private final class HeldAudioOutput: NeuralAudioOutput {
    /// Länge des Texts je gestarteter Wiedergabe (siehe `FakeSpeechEngine`).
    private(set) var played: [Int] = []
    private(set) var stopCount = 0
    private(set) var isPlaying = false
    var onInterrupted: (() -> Void)?
    private var completion: (() -> Void)?

    func play(_ speech: RenderedSpeech, completion: @escaping () -> Void) throws {
        played.append(Int(speech.samples.first ?? 0))
        isPlaying = true
        self.completion = completion
    }

    /// Beendet die laufende Wiedergabe regulär.
    func finish() {
        guard isPlaying else { return }
        isPlaying = false
        let completion = self.completion
        self.completion = nil
        completion?()
    }

    func stop() {
        guard isPlaying else { return }
        stopCount += 1
        isPlaying = false
        completion = nil
    }

    func pause() {}
    func setNeedsRestart() {}
    func reset() {}
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(3), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

@MainActor
@Suite("Bemerkungen in der Sprachausgabe")
struct BackseatVoiceTests {
    private final class Memory {
        var available: Int?
    }

    private struct Setup {
        let guidance: VoiceGuidance
        let engine: FakeSpeechEngine
        let system: FakeSystemSpeech
        let audio: HeldAudioOutput
        let memory: Memory
    }

    // Unterschiedlich lange Texte, damit `played` sie unterscheidet.
    private let instruction = "In 300 Metern: Rechts abbiegen"
    private let otherInstruction = "Wenden"
    private let remark = "Ich führe Buch."

    private func makeReadyGuidance() async -> Setup {
        let engine = FakeSpeechEngine()
        let system = FakeSystemSpeech()
        let audio = HeldAudioOutput()
        let memory = Memory()
        let guidance = VoiceGuidance(
            system: system,
            audio: audio,
            makeEngine: { _ in engine },
            availableMemory: { memory.available },
            observesSystemEvents: false
        )
        await guidance.prepare(voice: .martin, directory: URL(filePath: "/tmp"))
        return Setup(guidance: guidance, engine: engine, system: system, audio: audio, memory: memory)
    }

    /// Rendert Ansagen und Bemerkungen vorab und wartet, bis alles im Cache liegt.
    private func warm(_ setup: Setup, announcements: [String], remarks: [String], reserved: String? = nil) async {
        setup.guidance.prefetch(announcements)
        setup.guidance.prefetchRemarks(remarks, reserved: reserved)
        let expected = remarks.count + (reserved == nil ? 0 : 1)
        _ = await waitUntil { setup.guidance.cachedRemarkCount == expected && !setup.guidance.isRendering }
    }

    @Test("Eine Bemerkung spielt erst nach dem Ende der Anweisung")
    func remarkFollowsInstruction() async {
        let setup = await makeReadyGuidance()
        await warm(setup, announcements: [instruction], remarks: [remark])

        setup.guidance.announce(instruction)
        #expect(setup.guidance.remark(remark))
        #expect(await waitUntil { setup.audio.played == [instruction.count] })
        try? await Task.sleep(for: .milliseconds(50))
        // Während die Anweisung läuft, wartet die Bemerkung.
        #expect(setup.audio.played == [instruction.count])

        setup.audio.finish()
        #expect(await waitUntil { setup.audio.played == [instruction.count, remark.count] })
        #expect(setup.audio.stopCount == 0)
    }

    @Test("Eine neue Ansage bricht eine laufende Bemerkung sofort ab")
    func newAnnouncementStopsRemark() async {
        let setup = await makeReadyGuidance()
        await warm(setup, announcements: [otherInstruction], remarks: [remark])

        #expect(setup.guidance.remark(remark))
        #expect(await waitUntil { setup.audio.played == [remark.count] })

        setup.guidance.announce(otherInstruction, urgency: .immediate)
        #expect(setup.audio.stopCount == 1)
        #expect(await waitUntil { setup.audio.played == [remark.count, otherInstruction.count] })
    }

    @Test("Eine neue Ansage verwirft eine wartende Bemerkung")
    func newAnnouncementDropsPendingRemark() async {
        let setup = await makeReadyGuidance()
        await warm(setup, announcements: [instruction, otherInstruction], remarks: [remark])

        setup.guidance.announce(instruction)
        #expect(setup.guidance.remark(remark))
        setup.guidance.announce(otherInstruction)
        #expect(await waitUntil { setup.audio.played.last == otherInstruction.count })
        setup.audio.finish()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!setup.audio.played.contains(remark.count))
    }

    @Test("Ohne Cache-Treffer entfällt die Bemerkung, ohne zu rendern")
    func uncachedRemarkIsRejected() async {
        let setup = await makeReadyGuidance()
        #expect(!setup.guidance.remark(remark))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await setup.engine.rendered.isEmpty)
        #expect(setup.audio.played.isEmpty)
        #expect(setup.system.spoken.isEmpty)
    }

    @Test("Ohne Neural-Stimme entfällt die Bemerkung statt über die Systemstimme zu kommen")
    func noSystemVoiceForRemarks() async {
        let guidance = VoiceGuidance(
            system: FakeSystemSpeech(),
            audio: HeldAudioOutput(),
            makeEngine: { _ in nil },
            availableMemory: { nil },
            observesSystemEvents: false
        )
        #expect(!VoiceGuidance.remarksUseSystemVoice)
        #expect(!guidance.remark(remark))
    }

    @Test("Stumm: keine Bemerkung")
    func mutedRejectsRemark() async {
        let setup = await makeReadyGuidance()
        await warm(setup, announcements: [], remarks: [remark])
        setup.guidance.isMuted = true
        #expect(!setup.guidance.remark(remark))
    }

    @Test("Aufheben der Stummschaltung meldet sich")
    func unmuteCallsBack() async {
        let setup = await makeReadyGuidance()
        var calls = 0
        setup.guidance.onUnmute = { calls += 1 }
        setup.guidance.isMuted = false
        #expect(calls == 0)
        setup.guidance.isMuted = true
        setup.guidance.isMuted = false
        #expect(calls == 1)
    }

    @Test("Bemerkungen rendern erst nach allen Ansagen")
    func remarksHaveLowerPriority() async {
        let setup = await makeReadyGuidance()
        // Wie in der Navigation: erst Ansagen melden, dann Bemerkungen. Stehen beide in der
        // Warteschlange, kommen alle Ansagen zuerst dran.
        setup.guidance.prefetch([instruction, otherInstruction])
        setup.guidance.prefetchRemarks([remark], reserved: nil)
        _ = await waitUntil { setup.guidance.cachedRemarkCount == 1 && !setup.guidance.isRendering }
        #expect(await setup.engine.rendered == [instruction, otherInstruction, remark])
    }

    @Test("Der reservierte Platz bleibt, auch wenn weitere Bemerkungen kommen")
    func reservedSlotSurvives() async {
        let setup = await makeReadyGuidance()
        let reserved = "Einfach so. Ohne Abschied."
        await warm(setup, announcements: [], remarks: ["Eins.", "Zwei!", "Drei?"], reserved: reserved)
        #expect(setup.guidance.cachedRemarkCount == VoiceGuidance.remarkCacheLimit + 1)

        await warm(setup, announcements: [], remarks: ["Vier.", "Fünf!", "Sechs?"], reserved: reserved)
        #expect(setup.guidance.cachedRemarkCount == VoiceGuidance.remarkCacheLimit + 1)
        #expect(await setup.engine.rendered.filter { $0 == reserved }.count == 1)
        #expect(setup.guidance.remark(reserved))
        #expect(!setup.guidance.remark("Eins."))
    }

    @Test("Unter der Prefetch-Schwelle werden Bemerkungen als Erstes verworfen")
    func lowMemoryDropsRemarksFirst() async {
        let setup = await makeReadyGuidance()
        await warm(setup, announcements: [instruction], remarks: [remark], reserved: "Einfach so.")
        #expect(setup.guidance.cachedRemarkCount == 2)

        setup.memory.available = VoiceGuidance.prefetchFloor - 1
        setup.guidance.prefetch([otherInstruction])
        #expect(setup.guidance.cachedRemarkCount == 0)
        #expect(!setup.guidance.remark(remark))
        // Bereits gerenderte Ansagen bleiben und spielen weiter neural.
        #expect(setup.guidance.neuralState == .ready)
        setup.guidance.announce(instruction)
        #expect(await waitUntil { setup.audio.played == [instruction.count] })
    }
}
