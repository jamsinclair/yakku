import Foundation
import NaturalLanguage

extension Locale.Language {
    static let english = Self(identifier: "en")

    /// Written without spaces, and with far fewer characters than an alphabet needs.
    var isCompact: Bool { [.japanese, .chinese, .cantonese].contains(languageCode) }
    var usesLatinAlphabet: Bool { Self(identifier: maximalIdentifier).script == .latin }

    /// Goes between sentences.
    var separator: String { isCompact ? "" : " " }

    /// For people to read, such as "Japanese". Without the region, which only matters when choosing one.
    var name: String {
        guard let code = languageCode?.identifier else { return "" }
        return languageName(languageCode == .chinese && script == .hanTraditional ? "\(code)-Hant" : code)
    }

    /// Always in English, for the translator and file names. Use `name` for text in the app. Chinese needs
    /// its script, or it comes out simplified.
    var englishName: String {
        let name = languageCode.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.identifier) } ?? "foreign"
        return languageCode == .chinese && script == .hanTraditional ? "Traditional \(name)" : name
    }

    /// Ignores the region and script, so British English needs no translation into English.
    func isSameLanguage(as other: Self) -> Bool { languageCode == other.languageCode }
}

extension Locale {
    /// The language of the app's own text. `current` is the Mac's, which would put 日本語 into an English sentence.
    static let interface = interface(app: Bundle.main.preferredLocalizations.first ?? "en", mac: .current)

    /// Keeps the Mac's regional habits when it is the same language.
    static func interface(app: String, mac: Locale) -> Locale {
        let app = Locale(identifier: app)
        return mac.language.isSameLanguage(as: app.language) ? mac : app
    }
}

/// With the region, such as "English (Australia)".
func languageName(_ identifier: String) -> String {
    Locale.interface.localizedString(forIdentifier: identifier) ?? identifier
}

extension Sequence<String> {
    /// Such as "A, B and C".
    var asList: String { formatted(.list(type: .and).locale(.interface)) }
}

extension String {
    /// True for English and its relatives, and for text without any letters.
    var usesLatinAlphabet: Bool { unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || Script.latin.contains($0) } }

    /// Nil when it is unsure, because a word or two can look like several languages.
    func likelyLanguage(among languages: [NLLanguage]) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = languages
        recognizer.processString(self)
        return recognizer.languageHypotheses(withMaximum: 1).first { $0.value >= 0.7 }?.key
    }
}
