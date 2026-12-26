import Foundation

/// The language captions are translated into. Speech already in it is shown as it is.
enum TargetLanguage {
    static let key = "targetLanguage"
    static let standard = "en"
    static let choices = [
        "ar", "zh-Hans", "zh-Hant", "nl", "en", "fr", "de", "el", "hi", "id", "it", "ja", "ko", "pl", "pt", "ru", "es",
        "th", "tr", "uk", "vi",
    ]

    static var sortedChoices: [String] { choices.sorted { languageName($0) < languageName($1) } }

    static var current: Locale.Language { Locale.Language(identifier: stored()) }

    static func stored(in defaults: UserDefaults = .standard) -> String { defaults.string(forKey: key) ?? standard }

    /// What setup suggests at first: the language this Mac is used in.
    static func suggested(for languages: [String] = Locale.preferredLanguages) -> String {
        guard let first = languages.first.map(Locale.Language.init(identifier:)) else { return standard }
        func script(_ language: Locale.Language) -> Locale.Script? { Locale.Language(identifier: language.maximalIdentifier).script }
        return choices.first {
            let choice = Locale.Language(identifier: $0)
            return choice.isSameLanguage(as: first) && script(choice) == script(first)
        } ?? standard
    }
}
