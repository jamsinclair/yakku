import Foundation

enum SpeechModel: String {
    case cohere, cohereFull, apple, parakeetEnglish, parakeetEuropean

    static let key = "speechModel"
    /// Apple's model has to be told which language to expect. The others work it out, or only know one.
    static let appleLanguageKey = "appleSpeechLanguage"
    static let defaultAppleLanguage = "en-US"

    /// Those that are heard and identified. Empty for Apple's model, whose languages depend on the Mac.
    var languages: [Locale.Language] {
        switch self {
        case .cohere, .cohereFull: SpokenLanguage.allCases.map(\.language)
        case .apple: []
        case .parakeetEnglish: [.english]
        case .parakeetEuropean: ParakeetRecognizer.languages.map { Locale.Language(identifier: $0.rawValue) }
        }
    }

    /// Those that are written down correctly, but taken for another language when translated.
    var unidentifiedLanguages: [Locale.Language] {
        self == .parakeetEuropean ? ParakeetRecognizer.unidentifiedLanguages : []
    }
}

/// The speech settings a recognizer was loaded with, to notice when they have changed.
struct SpeechSettings: Equatable {
    let model: SpeechModel
    let appleLanguage: String
    let spokenLanguages: SpokenLanguages

    static var current: SpeechSettings { stored() }

    static func stored(in defaults: UserDefaults = .standard) -> SpeechSettings {
        SpeechSettings(
            model: defaults.string(forKey: SpeechModel.key).flatMap(SpeechModel.init) ?? .cohere,
            appleLanguage: defaults.string(forKey: SpeechModel.appleLanguageKey) ?? SpeechModel.defaultAppleLanguage,
            spokenLanguages: SpokenLanguages(
                main: defaults.string(forKey: SpokenLanguages.key).flatMap(SpokenLanguage.init),
                target: Locale.Language(identifier: TargetLanguage.stored(in: defaults))
            )
        )
    }

    /// False when everything will already be in the target language, so there is no reason to load the translator.
    func needsTranslation(into target: Locale.Language) -> Bool {
        expectedLanguages.contains { !$0.isSameLanguage(as: target) }
    }

    /// Nil when it is detected.
    var spokenLanguage: Locale.Language? {
        switch model {
        case .cohere, .cohereFull: spokenLanguages.main?.language
        case .apple: Locale.Language(identifier: appleLanguage)
        case .parakeetEnglish: .english
        case .parakeetEuropean: nil
        }
    }

    /// Every language that may turn up.
    var expectedLanguages: [Locale.Language] {
        switch model {
        case .cohere, .cohereFull: spokenLanguages.expected.map(\.language)
        case .apple, .parakeetEnglish: spokenLanguage.map { [$0] } ?? []
        case .parakeetEuropean: model.languages
        }
    }

    /// The model has to be downloaded already.
    func load() async throws -> any SpeechRecognizer {
        switch model {
        case .cohere: try await CohereRecognizer(.transcribe2Nano, spoken: spokenLanguages)
        case .cohereFull: try await CohereRecognizer(.transcribe2, spoken: spokenLanguages)
        case .apple: try await AppleRecognizer(language: appleLanguage)
        case .parakeetEnglish: try await ParakeetRecognizer(version: .v2)
        case .parakeetEuropean: try await ParakeetRecognizer(version: .v3)
        }
    }
}
