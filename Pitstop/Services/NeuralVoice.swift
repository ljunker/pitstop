import AVFoundation
import Foundation

/// Die deutschen Kokoro-Stimmen, die Pitstop laden kann. Mehrere lassen sich parallel
/// installieren und vergleichen.
nonisolated enum NeuralVoice: String, CaseIterable, Identifiable, Sendable {
    case martin
    case victoria

    var id: String { rawValue }

    var title: String {
        switch self {
        case .martin: "Martin"
        case .victoria: "Victoria"
        }
    }

    /// Voice-ID im Kokoro-Bundle.
    var voiceId: String {
        switch self {
        case .martin: "dm_martin"
        case .victoria: "df_victoria"
        }
    }

    var manifest: ModelManifest {
        switch self {
        case .martin: .martin
        case .victoria: .victoria
        }
    }

    /// Geschlecht für die passende Systemstimme, wenn die Neural-Stimme ausfällt.
    var gender: AVSpeechSynthesisVoiceGender {
        switch self {
        case .martin: .male
        case .victoria: .female
        }
    }

    /// Bevorzugte Systemstimmen bei gleicher Qualität, damit der Wechsel kaum auffällt.
    var preferredFallbackNames: [String] {
        switch self {
        case .martin: ["Markus", "Yannick"]
        case .victoria: ["Anna", "Helena"]
        }
    }
}

/// Fester Stand eines Modell-Repos bei Hugging Face: Commit und Dateien samt SHA-256.
///
/// Erzeugt mit `Scripts/generate_voice_manifest.py`. Weil Revision und Hashes im Code stehen,
/// bekommen alle Nutzer genau dieses Modell, auch wenn das Repo später geändert wird.
nonisolated struct ModelManifest: Sendable, Equatable {
    struct File: Sendable, Equatable {
        var path: String
        var size: Int64
        var sha256: String
    }

    var repo: String
    var revision: String
    var files: [File]

    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    enum PathError: LocalizedError, Equatable {
        case unsafePath(String)

        var errorDescription: String? {
            switch self {
            case .unsafePath(let path): "Unzulässiger Dateipfad im Modell: \(path)"
            }
        }
    }

    /// Zielort eines Repo-relativen Pfads unterhalb von `directory`.
    ///
    /// Lehnt absolute Pfade, `.`/`..`-Komponenten und Null-Bytes ab und prüft zusätzlich,
    /// dass der aufgelöste Pfad im Zielordner bleibt (Schutz vor Path Traversal).
    static func destination(for path: String, in directory: URL) throws -> URL {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PathError.unsafePath(path)
        }
        let root = directory.standardizedFileURL
        let target = root.appending(path: path).standardizedFileURL
        guard target.path.hasPrefix(root.path + "/") else { throw PathError.unsafePath(path) }
        return target
    }
}

nonisolated extension ModelManifest {
    static let martin = ModelManifest(
        repo: "aufklarer/Kokoro-82M-German-Martin-CoreML",
        revision: "24f436844047900c13b525e3848acd48c6fc4914",
        files: [
            .init(path: "config.json", size: 2, sha256: "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"),
            .init(path: "dict_de.json", size: 1403333, sha256: "e0a7ad99f40ccf78854c386e1d5d6f55a1f57ad839450f4912053290df068039"),
            .init(path: "kokoro_5s.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "041fd9e9659549731a4a97760b3fdf28fca95623a19f968998c8bd92ec9a6f95"),
            .init(path: "kokoro_5s.mlmodelc/coremldata.bin", size: 478, sha256: "32dcff80bb2ac2596172c870141d2e141814903e81a2d1a82516326f38c274f4"),
            .init(path: "kokoro_5s.mlmodelc/model.mil", size: 2212780, sha256: "c21483d65094c432809005e3d523fc75c21ece80404a927f60f4560668489262"),
            .init(path: "kokoro_5s.mlmodelc/weights/weight.bin", size: 324585344, sha256: "b57b0004e63fadf3570ff068b3e229d9fd1bef0376312238d8f4e209caebcbb6"),
            .init(path: "pipeline_config.json", size: 317, sha256: "129f048bb8d670c9659f276f689f75c2da9e89b408b8161bfceb558b63c86072"),
            .init(path: "vocab_index.json", size: 1842, sha256: "085b753f40080164896d7cb04355222c3e3118391014355bb28e8d06ece62e0a"),
            .init(path: "voices/dm_martin.json", size: 5524, sha256: "955691cc08ba356c8695c0e4668890e3c93d2df1ebcd1d947c6e666e20cbca6e"),
        ]
    )

    static let victoria = ModelManifest(
        repo: "aufklarer/Kokoro-82M-German-Victoria-CoreML",
        revision: "adc0dc63776bf523986337873c0e223310d379e9",
        files: [
            .init(path: "config.json", size: 2, sha256: "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"),
            .init(path: "dict_de.json", size: 1403333, sha256: "e0a7ad99f40ccf78854c386e1d5d6f55a1f57ad839450f4912053290df068039"),
            .init(path: "kokoro_5s.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "fcda4d7f446c092c1c157a6d1d656e2450e08d02440a83c24bba433ccec66955"),
            .init(path: "kokoro_5s.mlmodelc/coremldata.bin", size: 478, sha256: "c177e635173de37545490ea0b431274816491e77bb187ac197ab63ad6a9b902d"),
            .init(path: "kokoro_5s.mlmodelc/model.mil", size: 2212782, sha256: "36dd8fb47fc55898e5fb4b82aebb75e7ab8467f49017cb3c39ebbd97449dc8dd"),
            .init(path: "kokoro_5s.mlmodelc/weights/weight.bin", size: 324585344, sha256: "32ab35d72e0bbbb9f8238119f90be4148bb437857ef5edf47dba9c7703c2ca95"),
            .init(path: "pipeline_config.json", size: 317, sha256: "129f048bb8d670c9659f276f689f75c2da9e89b408b8161bfceb558b63c86072"),
            .init(path: "vocab_index.json", size: 1842, sha256: "085b753f40080164896d7cb04355222c3e3118391014355bb28e8d06ece62e0a"),
            .init(path: "voices/df_victoria.json", size: 5591, sha256: "988ecb108c41d368d44ea77fce9321b2b289c5c4d206a52e8fee00731f4ccf04"),
        ]
    )
}
