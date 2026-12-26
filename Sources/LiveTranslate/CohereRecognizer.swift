import FluidAudio
import Foundation

/// Cohere Transcribe 2.0, full size or Nano, on the Neural Engine, which leaves the GPU free for the translation model.
actor CohereRecognizer: SpeechRecognizer {
    private let pipeline = CoherePipeline()
    private let models: CoherePipeline.LoadedModels
    private let spoken: SpokenLanguages
    private var lastLanguage: Locale.Language

    static let root = URL.applicationSupportDirectory.appending(path: "Yakku/Models")

    static func folder(of model: CohereAsrConfig.Model) -> URL { root.appending(path: model.repo.folderName) }

    static func files(of model: CohereAsrConfig.Model) -> [URL] {
        ["cohere_encoder_v3.mlmodelc", "cohere_cross_kv.mlmodelc", model.defaultDecoderVariant.compiledFileName, "vocab.json"]
            .map { folder(of: model).appending(path: $0) }
    }

    init(_ model: CohereAsrConfig.Model, spoken: SpokenLanguages) async throws {
        self.spoken = spoken
        lastLanguage = spoken.initial
        let folder = Self.folder(of: model)
        models = try await CoherePipeline.loadModels(
            encoderDir: folder, decoderDir: folder, vocabDir: folder, model: model, wordTimestamps: false
        )
        // The first run is slow, so get it out of the way before anyone speaks.
        _ = try await pipeline.transcribe(audio: [Float](repeating: 0, count: 16_000), models: models, language: spoken.main)
    }

    /// With nothing chosen, the last language of the session before is still the best guess.
    func beginSession() {
        if spoken.main != nil { lastLanguage = spoken.initial }
    }

    func transcribe(_ samples: [Float], isPreview: Bool) async throws -> Recognized {
        let text = try await text(samples, isPreview: isPreview)
        guard !text.isEmpty else { return Recognized(text: text, language: lastLanguage) }
        let language = spoken.identify(text, previous: lastLanguage)
        if !isPreview { lastLanguage = language }
        return Recognized(text: text, language: language)
    }

    /// Returns an empty string for a preview that only repeats itself. A finished phrase gets a second try instead.
    private func text(_ samples: [Float], isPreview: Bool) async throws -> String {
        var first = try await run(samples)
        if let main = spoken.main, spoken.hasUnexpectedScript(first.text) { first = try await run(samples, language: main) }
        guard first.isLooping else { return first.text }
        if isPreview { return "" }
        return try await run(samples, language: nil, repetitionPenalty: 1.1, noRepeatNgram: 3).text
    }

    private func run(
        _ samples: [Float], language: CohereAsrConfig.Language? = nil,
        repetitionPenalty: Float? = nil, noRepeatNgram: Int? = nil
    ) async throws -> (text: String, isLooping: Bool) {
        // Fast Japanese is about 7 tokens a second. Anything far beyond that is the model repeating itself.
        let limit = min(Int(Double(samples.count) / AppAudioTap.sampleRate * 10) + 16, 250)
        let result = try await pipeline.transcribe(
            audio: samples, models: models, language: language,
            maxNewTokens: limit, repetitionPenalty: repetitionPenalty, noRepeatNgram: noRepeatNgram
        )
        let raw = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = raw.collapsingRepeats()
        return (text, result.cappedWindows > 0 || raw.count - text.count > 12)
    }
}
