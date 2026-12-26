import Foundation

/// What translates. Stored as one string, such as "apple", "gemma-e4b" or "ollama:gemma4:12b".
enum TranslationModel: RawRepresentable, Hashable, Sendable {
    case apple
    /// Runs inside the app, once it has been downloaded.
    case local(LocalModel)
    /// Any model the user has in Ollama, which has to be running.
    case ollama(String)

    static let key = "translationModel"
    static let standard = apple

    static var selected: TranslationModel { stored() }

    static func stored(in defaults: UserDefaults = .standard) -> TranslationModel {
        defaults.string(forKey: key).flatMap(TranslationModel.init) ?? standard
    }

    private static let ollamaPrefix = "ollama:"

    init?(rawValue: String) {
        if rawValue == "apple" {
            self = .apple
        } else if let model = LocalModel(rawValue: rawValue) {
            self = .local(model)
        } else if rawValue.hasPrefix(Self.ollamaPrefix), rawValue.count > Self.ollamaPrefix.count {
            self = .ollama(String(rawValue.dropFirst(Self.ollamaPrefix.count)))
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .apple: "apple"
        case let .local(model): model.rawValue
        case let .ollama(name): Self.ollamaPrefix + name
        }
    }

    var name: String {
        switch self {
        case .apple: "Apple Translation"
        case let .local(model): model.name
        // Models from Hugging Face have the whole address as their name.
        case let .ollama(name): name.split(separator: "/").last.map(String.init) ?? name
        }
    }

    /// `source` is nil when the spoken language is detected.
    func supports(_ source: Locale.Language?, into target: Locale.Language) async -> Bool {
        if source?.isSameLanguage(as: target) == true { return true } // Shown as it is.
        return switch self {
        case .apple: await AppleTranslation.supports(source, into: target)
        case let .local(model): model.supports(source, into: target)
        case let .ollama(name): Ollama.supports(source, into: target, with: name)
        }
    }

    /// Ollama used to be the default. Someone who chose a model there keeps it, rather than getting a weaker translator.
    static func keepEarlierChoice(in defaults: UserDefaults = .standard) {
        let oldKey = "ollamaModel"
        guard let name = defaults.string(forKey: oldKey) else { return }
        if defaults.string(forKey: key) == nil { defaults.set(ollama(name).rawValue, forKey: key) }
        defaults.removeObject(forKey: oldKey)
    }
}
