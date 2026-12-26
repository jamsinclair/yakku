import FluidAudio
import Foundation
import NaturalLanguage

/// NVIDIA Parakeet TDT on the Neural Engine. Version 2 only knows English, and version 3 knows 25 European languages.
actor ParakeetRecognizer: SpeechRecognizer {
    /// Those that version 3 hears and Apple's language recognizer can tell apart.
    static let languages: [NLLanguage] = [
        .bulgarian, .croatian, .czech, .danish, .dutch, .english, .finnish, .french, .german, .greek, .hungarian,
        .italian, .polish, .portuguese, .romanian, .russian, .slovak, .spanish, .swedish, .ukrainian,
    ]
    /// Version 3 hears these too, but Apple's language recognizer does not know them.
    static let unidentifiedLanguages = ["et", "lv", "lt", "mt", "sl"].map { Locale.Language(identifier: $0) }
    private static let shortestPhrase = Int(0.3 * AppAudioTap.sampleRate)

    private let manager: AsrManager
    private let version: AsrModelVersion
    private var lastLanguage = Locale.Language.english

    init(version: AsrModelVersion) async throws {
        let models = try await AsrModels.downloadAndLoad(version: version)
        manager = AsrManager(models: models)
        self.version = version
        // The first run is slow, so get it out of the way before anyone speaks.
        _ = try await text([Float](repeating: 0, count: 16_000))
    }

    func transcribe(_ samples: [Float], isPreview: Bool) async throws -> Recognized {
        guard samples.count >= Self.shortestPhrase else { return Recognized(text: "", language: lastLanguage) }
        let text = try await text(samples)
        guard version == .v3, !text.isEmpty else { return Recognized(text: text, language: lastLanguage) }
        let language = text.europeanLanguage(unlessUnsure: lastLanguage)
        if !isPreview { lastLanguage = language }
        return Recognized(text: text, language: language)
    }

    private func text(_ samples: [Float]) async throws -> String {
        var state = TdtDecoderState.make(decoderLayers: version.decoderLayers)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines).collapsingRepeats()
    }
}

private extension String {
    /// Parakeet does not say which language it heard. When that is unclear, it is taken to be the same as before.
    func europeanLanguage(unlessUnsure previous: Locale.Language) -> Locale.Language {
        likelyLanguage(among: ParakeetRecognizer.languages).map { Locale.Language(identifier: $0.rawValue) } ?? previous
    }
}
