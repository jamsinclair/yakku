import Foundation
import Observation
import Translation

/// Everything chosen that decides what is needed.
struct Choices: Equatable, Sendable {
    let speech: SpeechSettings
    let speakerLabels: Bool
    let translator: TranslationModel
    let target: Locale.Language

    static var current: Choices {
        Choices(speech: .current, speakerLabels: SpeakerLabels.isOn, translator: .selected, target: TargetLanguage.current)
    }
}

/// Why the current choices do not work, or not as well as they could.
enum Problem: Equatable, Sendable {
    /// Apple's speech model cannot hear this language on this Mac.
    case cannotHear(String)
    case notDownloaded([ModelDownload])
    /// None of the languages that may be spoken is downloaded. macOS downloads these itself.
    case noAppleLanguage([Locale.Language], into: Locale.Language)
    /// The source is nil when the spoken language is detected.
    case cannotTranslate(TranslationModel, Locale.Language?, into: Locale.Language)
    case ollamaIsClosed
    case notInOllama(String)

    /// Apple Translation stands in for Ollama, and some models are optional.
    var preventsStart: Bool {
        switch self {
        case .cannotHear, .noAppleLanguage: true
        case let .notDownloaded(downloads): downloads.contains { !$0.isOptional }
        case let .cannotTranslate(model, _, _): model == .apple
        case .ollamaIsClosed, .notInOllama: false
        }
    }

    /// With several languages, one that works is enough. The caption window offers another once somebody speaks it.
    static func apple(_ statuses: [Locale.Language: LanguageAvailability.Status], source: Locale.Language?, into target: Locale.Language) -> Problem? {
        if statuses.isEmpty || statuses.values.contains(.installed) { return nil }
        let missing = statuses.filter { $0.value == .supported }.keys.sorted { $0.name < $1.name }
        return missing.isEmpty ? .cannotTranslate(.apple, source, into: target) : .noAppleLanguage(missing, into: target)
    }
}

/// The one answer to "will this work?", for every window and for Start.
struct ReadinessCheck: Equatable, Sendable {
    let speech: Problem?
    let translation: Problem?
    /// A translator that knows the languages, when the chosen one does not.
    let suggestion: TranslationModel?
    /// False when all speech will already be in the target language. The translator then never gets in the way of a start.
    let needsTranslation: Bool
    let canStart: Bool

    @MainActor
    init(_ choices: Choices = .current) async {
        speech = await Self.speechProblem(choices)
        needsTranslation = choices.speech.needsTranslation(into: choices.target)
        translation = await Self.translationProblem(choices, isNeeded: needsTranslation)
        suggestion = if case let .cannotTranslate(_, source, target) = translation { await Self.suggestion(from: source, into: target) } else { nil }
        // Apple Translation stands in while a model downloads, so that a meeting does not have to wait for it.
        let isLocalComing = if case let .local(model) = choices.translator { Downloads.shared.progress[.local(model)] != nil } else { false }
        canStart = speech?.preventsStart != true && (!needsTranslation || isLocalComing || translation?.preventsStart != true)
    }

    private static func suggestion(from source: Locale.Language?, into target: Locale.Language) async -> TranslationModel {
        let spoken = source?.languageCode.map { MeetingLanguage.one($0.identifier) } ?? .several
        let suggestion = await Recommendation.make(for: spoken, into: target).translator
        // Saves a large download for whoever has the other Gemma.
        if suggestion == .local(.gemmaE4B), !LocalModel.gemmaE4B.isInstalled, LocalModel.gemma12B.isInstalled { return .local(.gemma12B) }
        return suggestion
    }

    private static func speechProblem(_ choices: Choices) async -> Problem? {
        let language = choices.speech.appleLanguage
        if choices.speech.model == .apple, await !AppleRecognizer.isAvailable(language: language) { return .cannotHear(language) }
        let missing = await ModelDownload.missing(for: choices.speech, speakerLabels: choices.speakerLabels)
        return missing.isEmpty ? nil : .notDownloaded(missing)
    }

    @MainActor
    private static func translationProblem(_ choices: Choices, isNeeded: Bool) async -> Problem? {
        let (speech, target) = (choices.speech, choices.target)
        switch choices.translator {
        // Only a model that has to be downloaded matters before it is needed, because Settings offers that once it is chosen.
        case .apple where !isNeeded, .ollama where !isNeeded: return nil
        case .apple:
            let sources = speech.spokenLanguage.map { [$0] } ?? speech.expectedLanguages
            var statuses: [Locale.Language: LanguageAvailability.Status] = [:]
            for source in sources where !source.isSameLanguage(as: target) {
                statuses[source] = await AppleTranslation.availability.status(from: source, to: target)
            }
            return .apple(statuses, source: speech.spokenLanguage, into: target)
        case let .local(model):
            // Asked first, so that nobody downloads a model they cannot use.
            if await !choices.translator.supports(speech.spokenLanguage, into: target) {
                return .cannotTranslate(choices.translator, speech.spokenLanguage, into: target)
            }
            return ModelDownload.missing(for: model).map { .notDownloaded([$0]) }
        case let .ollama(name):
            guard let models = await Ollama.installedModels() else { return .ollamaIsClosed }
            if !models.contains(name) { return .notInOllama(name) }
            if await choices.translator.supports(speech.spokenLanguage, into: target) { return nil }
            return .cannotTranslate(choices.translator, speech.spokenLanguage, into: target)
        }
    }
}

/// The latest check, shared by every window that shows it.
@MainActor
@Observable
final class Readiness {
    static let shared = Readiness()

    /// Nil until it is known.
    private(set) var check: ReadinessCheck?

    func refresh() async {
        let choices = Choices.current
        let check = await ReadinessCheck(choices)
        // Something else may have been chosen in the meantime.
        if choices == .current, check != self.check { self.check = check }
    }
}
