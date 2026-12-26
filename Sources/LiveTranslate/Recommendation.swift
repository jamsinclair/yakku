import Foundation

/// What people speak in the meetings, as asked in setup. The speech model follows from it.
enum MeetingLanguage: Hashable, RawRepresentable, Sendable {
    /// Or not known in advance.
    case several
    /// A language code, such as "ja".
    case one(String)

    /// Parakeet is not told the language, so nothing else remembers it.
    static let key = "meetingLanguage"

    /// Every language that a speech model hears and the app can identify. Only Apple's model knows Cantonese.
    static let choices: [MeetingLanguage] = Set(
        (SpeechModel.cohere.languages + SpeechModel.parakeetEuropean.languages).compactMap(\.languageCode?.identifier) + ["yue"]
    )
    .map(one).sorted { $0.name < $1.name }

    init?(rawValue: String) { self = rawValue == "several" ? .several : .one(rawValue) }

    var rawValue: String {
        switch self {
        case .several: "several"
        case let .one(code): code
        }
    }

    /// Nil when it has to be detected.
    var language: Locale.Language? {
        switch self {
        case .several: nil
        case let .one(code): Locale.Language(identifier: code)
        }
    }

    var name: String { language?.name ?? "Several languages or not sure" }

    var speechModel: SpeechModel {
        guard case let .one(code) = self else { return .cohere }
        if SpokenLanguage(rawValue: code) != nil { return .cohere }
        return code == "yue" ? .apple : .parakeetEuropean
    }

    /// What the settings say, or nil when nobody has chosen anything yet.
    static func current(in defaults: UserDefaults = .standard) -> MeetingLanguage? {
        let isChosen = [key, SpeechModel.key, SpokenLanguages.key, TranslationModel.key].contains { defaults.object(forKey: $0) != nil }
        guard isChosen else { return nil }
        let speech = SpeechSettings.stored(in: defaults)
        if speech.model == .parakeetEuropean {
            let stored = defaults.string(forKey: key).flatMap(MeetingLanguage.init)
            return stored?.speechModel == .parakeetEuropean ? stored : .several
        }
        return speech.spokenLanguage?.languageCode.map { .one($0.identifier) } ?? .several
    }
}

/// The models that suit a Mac and its meetings. Only advice: nothing is chosen or downloaded because of it.
struct Recommendation: Equatable, Sendable {
    let speech: SpeechModel
    let translator: TranslationModel
    /// Worth offering beside it: more accurate, or lighter.
    let alternative: TranslationModel?

    init(for spoken: MeetingLanguage, into target: Locale.Language, memory: Int64 = Mac.memory, appleTranslates: Bool) {
        speech = spoken.speechModel
        let source = Self.source(for: spoken.language, into: target)
        // The best comes first.
        let able = [LocalModel.gemmaE4B, .plamo2B].filter { $0.supports(source, into: target) }
        if let best = able.first(where: { $0.fit(in: memory) == .comfortable }) {
            translator = .local(best)
        } else if appleTranslates {
            translator = .apple
        } else {
            // Nothing suits this Mac, so the lightest that knows the language.
            translator = .local(able.last ?? .gemmaE4B)
        }
        let others: [TranslationModel] = if translator == .local(.gemmaE4B) {
            able.dropFirst().map(TranslationModel.local) + (appleTranslates ? [.apple] : [])
        } else {
            able.filter { $0.fit(in: memory) != .tooLarge }.map(TranslationModel.local)
        }
        let translator = translator
        alternative = others.first { $0 != translator }
    }

    /// Asks macOS what Apple Translation knows.
    static func make(for spoken: MeetingLanguage, into target: Locale.Language, memory: Int64 = Mac.memory) async -> Recommendation {
        let appleTranslates = await AppleTranslation.supports(source(for: spoken.language, into: target), into: target)
        return Recommendation(for: spoken, into: target, memory: memory, appleTranslates: appleTranslates)
    }

    /// In a meeting held in the target language, what is left to translate is English.
    static func source(for spoken: Locale.Language?, into target: Locale.Language) -> Locale.Language? {
        spoken?.isSameLanguage(as: target) == true ? .english : spoken
    }
}

enum Mac {
    static var memory: Int64 {
        #if DEBUG
        // To see what setup says on another Mac: `-pretendMemory 8`.
        let pretend = UserDefaults.standard.integer(forKey: "pretendMemory")
        if pretend > 0 { return Int64(pretend) << 30 }
        #endif
        return Int64(ProcessInfo.processInfo.physicalMemory)
    }

    /// Such as "16 GB".
    static var memoryText: String { memory.formatted(.byteCount(style: .memory)) }

    /// Nil when macOS does not say.
    static var freeSpace: Int64? {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

enum MemoryFit { case comfortable, tight, tooLarge }

extension LocalModel {
    /// Leaves room for macOS, a browser and the meeting itself, which is a judgement rather than a measurement. It makes
    /// Gemma E4B tight up to 18 GB, and too large for 8 GB.
    func fit(in memory: Int64 = Mac.memory) -> MemoryFit {
        if memory >= memoryUse + 14_500_000_000 { return .comfortable }
        return memory >= memoryUse + 6_000_000_000 ? .tight : .tooLarge
    }

    /// A sentence of its own. Nil when it fits.
    var memoryWarning: String? {
        switch fit() {
        case .comfortable: nil
        case .tight: "\(name) may slow down this Mac with other apps open."
        case .tooLarge: "\(name) may make this Mac very slow with other apps open."
        }
    }
}

/// What setup is about to choose. Nothing is stored until `apply`.
struct SetupPlan: Equatable, Sendable {
    let spoken: MeetingLanguage
    let target: String
    var speech: SpeechModel
    var translator: TranslationModel

    var targetLanguage: Locale.Language { Locale.Language(identifier: target) }

    func settings(in defaults: UserDefaults = .standard) -> SpeechSettings {
        let current = SpeechSettings.stored(in: defaults)
        let isCohere = speech == .cohere || speech == .cohereFull
        let main = if isCohere, case let .one(code) = spoken { SpokenLanguage(rawValue: code) } else { SpokenLanguage?.none }
        // Keeps a regional choice, such as British English.
        let keepsApple = speech != .apple || spoken.language?.isSameLanguage(as: Locale.Language(identifier: current.appleLanguage)) != false
        return SpeechSettings(
            model: speech,
            appleLanguage: keepsApple ? current.appleLanguage : (spoken == .one("yue") ? "yue-CN" : spoken.rawValue),
            spokenLanguages: SpokenLanguages(main: isCohere ? main : current.spokenLanguages.main, target: targetLanguage)
        )
    }

    func needsTranslation(in defaults: UserDefaults = .standard) -> Bool { settings(in: defaults).needsTranslation(into: targetLanguage) }

    func isApplied(in defaults: UserDefaults = .standard) -> Bool {
        settings(in: defaults) == SpeechSettings.stored(in: defaults)
            && MeetingLanguage.current(in: defaults) == spoken
            && TargetLanguage.stored(in: defaults) == target
            && (!needsTranslation(in: defaults) || TranslationModel.stored(in: defaults) == translator)
    }

    func apply(to defaults: UserDefaults = .standard) {
        let settings = settings(in: defaults)
        let translates = needsTranslation(in: defaults)
        defaults.set(spoken.rawValue, forKey: MeetingLanguage.key)
        defaults.set(target, forKey: TargetLanguage.key)
        defaults.set(settings.model.rawValue, forKey: SpeechModel.key)
        if speech == .apple { defaults.set(settings.appleLanguage, forKey: SpeechModel.appleLanguageKey) }
        if let main = settings.spokenLanguages.main {
            defaults.set(main.rawValue, forKey: SpokenLanguages.key)
        } else {
            defaults.removeObject(forKey: SpokenLanguages.key)
        }
        if translates { defaults.set(translator.rawValue, forKey: TranslationModel.key) }
    }

    @MainActor
    func choose() {
        let previous = TranslationModel.selected
        apply()
        // These take a lot of memory, so none stays for a translator that is no longer used.
        if TranslationModel.selected != previous { Task { await LlamaRunner.shared.unload() } }
    }

    /// What still has to be downloaded for it. Apple Translation is left to macOS.
    @MainActor
    func missing(speakerLabels: Bool = SpeakerLabels.isOn) async -> [ModelDownload] {
        var missing = await ModelDownload.missing(for: settings(), speakerLabels: speakerLabels)
        if needsTranslation(), case let .local(model) = translator, let download = ModelDownload.missing(for: model) { missing.append(download) }
        return missing
    }
}
