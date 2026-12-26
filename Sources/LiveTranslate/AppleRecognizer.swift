import AVFoundation
import Speech

/// The speech model built into macOS. It hears one language at a time, chosen in advance.
actor AppleRecognizer: SpeechRecognizer {
    private struct Unavailable: LocalizedError {
        let errorDescription: String? =
            "Apple’s speech model isn’t available for this language on this Mac. Choose another in Settings."
    }

    private let locale: Locale
    private let format: AVAudioFormat

    /// The languages it can transcribe, whether or not they are downloaded yet.
    static func languages() async -> [String] {
        guard SpeechTranscriber.isAvailable else { return [] }
        return await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }
    }

    private static func locale(for language: String) async throws -> Locale {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
        else { throw Unavailable() }
        return locale
    }

    static func isAvailable(language: String) async -> Bool { await (try? locale(for: language)) != nil }

    /// Also true for a language it cannot transcribe, because downloading would not help.
    static func isInstalled(language: String) async -> Bool {
        guard let locale = try? await locale(for: language) else { return true }
        // The status below only counts languages this app has claimed, which `init` does without downloading anything.
        if await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) { return true }
        return await AssetInventory.status(forModules: [SpeechTranscriber(locale: locale, preset: .transcription)]) == .installed
    }

    static func install(language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        let locale = try await locale(for: language)
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        // macOS only lets an app hold on to a few languages, so let go of any used before.
        for old in await AssetInventory.reservedLocales where old.identifier(.bcp47) != locale.identifier(.bcp47) {
            await AssetInventory.release(reservedLocale: old)
        }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            let reporting = Task {
                while !Task.isCancelled {
                    progress(request.progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            defer { reporting.cancel() }
            try await request.downloadAndInstall()
        }
    }

    init(language: String) async throws {
        try await Self.install(language: language) { _ in } // Claims the language for this app if it is already there.
        let locale = try await Self.locale(for: language)
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let formats = await transcriber.availableCompatibleAudioFormats
        guard let format = formats.first(where: {
            $0.sampleRate == AppAudioTap.sampleRate && $0.channelCount == 1 && $0.commonFormat == .pcmFormatInt16
        }) else { throw Unavailable() }
        self.locale = locale
        self.format = format
        // The first run is slow, so get it out of the way before anyone speaks.
        _ = try await text([Float](repeating: 0, count: 16_000))
    }

    func transcribe(_ samples: [Float], isPreview _: Bool) async throws -> Recognized {
        let text = try await text(samples)
        // English names and short replies can still come out in English when it expects a language such as Japanese or Korean.
        let isEnglish = !locale.language.usesLatinAlphabet && text.usesLatinAlphabet
        return Recognized(text: text, language: isEnglish ? .english : Locale.Language(identifier: locale.identifier(.bcp47)))
    }

    /// An analyzer cannot be used again once its audio has ended, but the model behind it stays loaded.
    private func text(_ samples: [Float]) async throws -> String {
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(
            modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        async let results = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        let (input, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation.yield(AnalyzerInput(buffer: try buffer(samples)))
        continuation.finish()
        do {
            _ = try await analyzer.analyzeSequence(input)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow() // Otherwise the results would never end.
            throw error
        }
        return try await results.trimmingCharacters(in: .whitespacesAndNewlines).collapsingRepeats()
    }

    private func buffer(_ samples: [Float]) throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1))),
              let channel = buffer.int16ChannelData?[0]
        else { throw Unavailable() }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() { channel[index] = Int16(max(-1, min(1, sample)) * 32_767) }
        return buffer
    }
}
