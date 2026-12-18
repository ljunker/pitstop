import SwiftUI

struct NavigationSettingsView: View {
    @Bindable private var settings = AppSettings.shared
    private var store = NeuralVoiceStore.shared
    /// Eigene Ausgabe für den Probesatz, unabhängig von einer laufenden Fahrt. Es ist immer
    /// nur eine Stimme zum Probehören geladen.
    @State private var preview: (voice: NeuralVoice, guidance: VoiceGuidance)?
    @State private var previewLoading: NeuralVoice?
    /// Systemstimme zum Probehören, wenn keine Neural-Stimme geladen ist.
    @State private var systemPreview: VoiceGuidance?
    /// Zieht Probesätze, ohne die Shuffle-Bags der Fahrten zu verbrauchen.
    @State private var remarkSampler = BackseatDriver(defaults: nil)

    var body: some View {
        Form {
            Section {
                Toggle("Maut meiden", isOn: $settings.avoidTolls)
                Toggle("Autobahnen meiden", isOn: $settings.avoidHighways)
            } header: {
                Text("Route")
            } footer: {
                Text("Gilt für Zeitpläne und die Live-Navigation, auch in CarPlay. Berechnete Zeitpläne werden danach als veraltet markiert.")
            }

            Section {
                Toggle("Sprachansagen", isOn: $settings.voiceEnabled)
                Picker("Andere Wiedergabe", selection: $settings.audioMixMode) {
                    ForEach(AudioMixMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .disabled(!settings.voiceEnabled)
                Toggle("Bissiger Beifahrer", isOn: $settings.backseatDriverEnabled)
                    .disabled(!settings.voiceEnabled)
                remarkPreviewRow
            } header: {
                Text("Ansagen")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Legt fest, ob Musik und Podcasts während einer Ansage leiser werden oder pausieren. Während der Fahrt lassen sich Ansagen jederzeit stumm schalten.")
                    Text("Bissiger Beifahrer: Gelegentliche freche Kommentare. Anweisungen bleiben unverändert.")
                }
            }

            neuralVoiceSections

            Section {
                Picker("Schnellere Route", selection: $settings.fasterRoutePolicy) {
                    ForEach(FasterRoutePolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            } footer: {
                Text("Pitstop prüft unterwegs regelmäßig den Verkehr. Eine Alternative muss außerdem mindestens 10 % der Restfahrzeit sparen. Änderungen gelten ab der nächsten Fahrt.")
            }
        }
        .navigationTitle("Navigation")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: endPreview)
    }

    // MARK: - Natürliche Stimme

    @ViewBuilder
    private var neuralVoiceSections: some View {
        Section {
            Toggle("Natürliche Stimme", isOn: $settings.prefersNeuralVoice)
        } header: {
            Text("Natürliche Stimme")
        } footer: {
            Text("Wird der Speicher während der Fahrt knapp, übernimmt automatisch eine ähnliche Systemstimme.")
        }
        .disabled(!settings.voiceEnabled)

        Section {
            ForEach(NeuralVoice.allCases) { voice in
                voiceRow(voice)
            }
        } header: {
            Text("Stimmen")
        } footer: {
            Text("Tippe auf eine geladene Stimme, um sie für Ansagen zu wählen. Zum Löschen nach links wischen. Stimmen werden einmalig von Hugging Face geladen, am besten im WLAN; lass Pitstop bis zum Ende geöffnet. Danach funktionieren sie komplett offline auf dem iPhone.")
        }
        .disabled(!settings.voiceEnabled)
    }

    private func voiceRow(_ voice: NeuralVoice) -> some View {
        let state = store.state(of: voice)
        let isInstalled = store.installedDirectory(for: voice) != nil
        let isSelected = settings.neuralVoice == voice
        return HStack(spacing: 12) {
            Button {
                if isInstalled { settings.neuralVoice = voice }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .opacity(isSelected ? 1 : 0)
                    voiceDescription(voice, state: state)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(isInstalled ? "Für Ansagen wählen" : "Noch nicht geladen")

            voiceAction(voice, state: state)
                .buttonStyle(.borderless)
                .font(.title2)
        }
        .swipeActions {
            if isInstalled {
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    delete(voice)
                }
            }
        }
    }

    @ViewBuilder
    private func voiceDescription(_ voice: NeuralVoice, state: NeuralVoiceStore.State) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(voice.title)
            Text("ca. \(NeuralVoiceStore.megabytes(voice.manifest.totalSize)) MB")
                .font(.caption)
                .foregroundStyle(.secondary)
            switch state {
            case .downloading(let progress):
                ProgressView(value: progress)
                    .accessibilityLabel("Wird geladen")
            case .failed(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            case .updateAvailable:
                Text("Aktualisierung verfügbar")
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .notInstalled, .installed:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func voiceAction(_ voice: NeuralVoice, state: NeuralVoiceStore.State) -> some View {
        switch state {
        case .notInstalled, .failed:
            Button("\(voice.title) laden", systemImage: state == .notInstalled ? "arrow.down.circle" : "arrow.clockwise.circle") {
                store.download(voice)
            }
            .labelStyle(.iconOnly)
        case .downloading:
            Button("Laden abbrechen", systemImage: "stop.circle") {
                store.cancelDownload(voice)
            }
            .labelStyle(.iconOnly)
        case .installed, .updateAvailable:
            HStack(spacing: 16) {
                if state == .updateAvailable {
                    Button("\(voice.title) aktualisieren", systemImage: "arrow.down.circle") {
                        store.download(voice)
                    }
                    .labelStyle(.iconOnly)
                }
                if previewLoading == voice {
                    ProgressView()
                } else {
                    Button("\(voice.title) probehören", systemImage: "play.circle") {
                        playPreview(voice)
                    }
                    .labelStyle(.iconOnly)
                    .disabled(previewLoading != nil)
                }
            }
        }
    }

    private func delete(_ voice: NeuralVoice) {
        if preview?.voice == voice { endPreview() }
        // Eine laufende Fahrt mit dieser Stimme wechselt damit zur Systemstimme.
        if NavigationSession.shared.voice.activeVoice == voice {
            NavigationSession.shared.voice.release()
        }
        store.delete(voice)
    }

    // MARK: - Bissiger Beifahrer

    private var remarkPreviewRow: some View {
        Button {
            playRemarkPreview()
        } label: {
            HStack {
                Label("Probehören", systemImage: "play.circle")
                Spacer()
                if previewLoading != nil {
                    ProgressView()
                }
            }
        }
        .disabled(!settings.voiceEnabled || previewLoading != nil)
        .accessibilityHint("Spricht eine zufällige Bemerkung des Beifahrers")
    }

    /// Spricht einen zufälligen Satz mit der gewählten natürlichen Stimme. Ist keine geladen, ausnahmsweise
    /// mit der Systemstimme, damit man überhaupt etwas hört; während der Fahrt entfallen Bemerkungen dann.
    private func playRemarkPreview() {
        guard let sample = remarkSampler.sample() else { return }
        let voice = settings.neuralVoice
        if settings.prefersNeuralVoice, store.installedDirectory(for: voice) != nil {
            playPreview(voice, sample: sample)
            return
        }
        let guidance = systemPreview ?? VoiceGuidance()
        systemPreview = guidance
        guidance.announce(sample)
    }

    private func playPreview(_ voice: NeuralVoice, sample: String = "In 300 Metern rechts abbiegen auf die Hauptstraße.") {
        guard let directory = store.installedDirectory(for: voice) else { return }
        if let preview, preview.voice == voice, preview.guidance.neuralState == .ready {
            Task { await preview.guidance.speakPreview(sample) }
            return
        }
        // Immer nur ein Modell zum Probehören im Speicher halten.
        endPreview()
        let guidance = VoiceGuidance()
        preview = (voice, guidance)
        previewLoading = voice
        Task {
            await guidance.prepare(voice: voice, directory: directory)
            guard preview?.guidance === guidance else { return }
            previewLoading = nil
            await guidance.speakPreview(sample)
        }
    }

    private func endPreview() {
        preview?.guidance.release()
        preview = nil
        previewLoading = nil
        systemPreview = nil
    }
}

#Preview {
    NavigationStack {
        NavigationSettingsView()
    }
}
