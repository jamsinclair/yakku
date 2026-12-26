import Foundation
import Translation

/// Translates with the model chosen in Settings. Apple Translation stands in when that one cannot be used.
struct Translator: Sendable {
    struct Pair: Sendable {
        let original: String
        let translation: String
    }

    struct Result: Sendable {
        let text: String
        /// Why Apple Translation had to stand in, or nil when it did not.
        var problem: String?
    }

    enum Style { case live, polished }

    /// The last 4 to 8 pairs. It drops 5 at a time, because a model only has to read what comes after the first change,
    /// and dropping the oldest every time would change the start.
    static func recent(_ pairs: [Pair]) -> [Pair] { Array(pairs.dropFirst(max(pairs.count - 4, 0) / 5 * 5)) }

    /// Calls `partial` with the growing translation, and returns the whole one.
    func translate(
        _ original: String,
        from language: Locale.Language,
        into target: Locale.Language,
        context: [Pair],
        style: Style,
        partial: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> Result {
        let model = TranslationModel.selected
        // Room for any real translation, but not for a runaway one.
        let limit = 60 + original.count * 2
        do {
            switch model {
            case .apple:
                return Result(text: try await AppleTranslation.translate(original, from: language, into: target))
            case let .local(local):
                return Result(text: try await LlamaRunner.shared.translate(
                    original, with: local, from: language, into: target, context: context, style: style, limit: limit, partial: partial
                ))
            case let .ollama(name):
                return Result(text: try await Ollama.translate(
                    original, with: name, from: language, into: target, context: context, style: style, limit: limit, partial: partial
                ))
            }
        } catch where model != .apple && !Task.isCancelled {
            guard let text = try? await AppleTranslation.translate(original, from: language, into: target) else { throw error }
            return Result(text: text, problem: "\(error.localizedDescription) Using Apple Translation for now.")
        }
    }
}

enum AppleTranslation {
    // Asked for by name, because the default depends on how the app was built. It is more accurate, and falls back to
    // the older models on Macs without Apple Intelligence.
    static var availability: LanguageAvailability {
        if #available(macOS 26.4, *) { LanguageAvailability(preferredStrategy: .highFidelity) } else { LanguageAvailability() }
    }

    static func configuration(from source: Locale.Language, into target: Locale.Language) -> TranslationSession.Configuration {
        if #available(macOS 26.4, *) {
            .init(source: source, target: target, preferredStrategy: .highFidelity)
        } else {
            .init(source: source, target: target)
        }
    }

    private static func session(from source: Locale.Language, into target: Locale.Language) -> TranslationSession {
        if #available(macOS 26.4, *) {
            TranslationSession(installedSource: source, target: target, preferredStrategy: .highFidelity)
        } else {
            TranslationSession(installedSource: source, target: target)
        }
    }

    static func translate(_ original: String, from language: Locale.Language, into target: Locale.Language) async throws -> String {
        let session = session(from: language, into: target)
        do {
            // It would take each line for a sentence of its own.
            return try await session.translate(original.joiningLines(in: language)).targetText
        } catch TranslationError.notInstalled {
            throw NotInstalled(source: language, target: target)
        } catch TranslationError.unsupportedSourceLanguage, TranslationError.unsupportedTargetLanguage,
                TranslationError.unsupportedLanguagePairing {
            throw Unsupported(source: language, target: target)
        }
    }

    /// Whether or not the languages are downloaded yet. `source` is nil when the spoken language is detected.
    static func supports(_ source: Locale.Language?, into target: Locale.Language) async -> Bool {
        guard let source else { return await availability.supportedLanguages.contains { $0.isSameLanguage(as: target) } }
        // It knows some languages only in certain pairs, so a list of them is not enough.
        return await availability.status(from: source, to: target) != .unsupported
    }

    /// The caption window offers to download it.
    struct NotInstalled: LocalizedError, Equatable {
        let source: Locale.Language
        let target: Locale.Language
        var errorDescription: String? { "\(source.name) → \(target.name) isn’t downloaded for Apple Translation." }
    }

    private struct Unsupported: LocalizedError {
        let source: Locale.Language
        let target: Locale.Language
        var errorDescription: String? { "Apple Translation can’t translate \(source.name) into \(target.name). Choose another translation model in Settings." }
    }
}

extension String {
    /// Turns the phrases of a passage, one on each line, into running text.
    func joiningLines(in language: Locale.Language) -> String { replacing("\n", with: language.separator) }
}

extension Translator.Style {
    func instructions(from language: String, into target: String) -> String {
        switch self {
        case .live:
            """
            You are a live interpreter in a meeting. Each message is the next piece of a \(language) speech transcript. \
            It may be cut off mid-sentence or contain recognition errors. Translate only the newest message into \
            natural, concise \(target). It may include words or phrases in other languages. Words that are already \(target) stay as they are. Do not invent an ending or a missing subject. Output only the translation.
            """
        case .polished:
            """
            You translate \(language) meeting transcripts. Each message is a passage of speech from automatic \
            recognition, one phrase per line, so sentences may be split across lines and words may be misheard. \
            It may include words or phrases in other languages. Words that are already \(target) stay as they are. Join the phrases into full sentences and translate the newest message into accurate, natural \(target). \
            Keep names, numbers, negation and who did what exact. Leave out fillers. Output only the translation.
            """
        }
    }
}
