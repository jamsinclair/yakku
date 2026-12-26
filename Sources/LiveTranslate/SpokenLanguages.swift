import FluidAudio
import Foundation
import NaturalLanguage

typealias SpokenLanguage = CohereAsrConfig.Language

/// The languages Cohere may hear. It does not say which one it heard, so that is worked out from the text.
struct SpokenLanguages: Equatable {
    static let key = "spokenLanguage"
    static let choices = SpokenLanguage.allCases.sorted { $0.language.name < $1.language.name }

    /// The one chosen in Settings, or nil to detect any of them.
    let main: SpokenLanguage?
    let expected: [SpokenLanguage]
    /// What to assume before anything has been heard.
    var initial: Locale.Language { main?.language ?? .english }

    /// Choosing a language still leaves room for English, and for the language being translated into.
    init(main: SpokenLanguage?, target: Locale.Language) {
        self.main = main
        expected = SpokenLanguage.allCases.filter {
            main == nil || $0 == main || $0 == .english || $0.language.isSameLanguage(as: target)
        }
    }

    /// `previous` is the language of the phrase before, which decides when the text could be in several.
    func identify(_ text: String, previous: Locale.Language) -> Locale.Language {
        // One letter is enough, because names and loanwords often stay in the Latin alphabet.
        var candidates = expected.filter { $0.script != .latin && $0.script.appears(in: text) }
        // Only Japanese uses kana, but it shares its other characters with Chinese.
        if candidates.contains(.japanese), Script.kana.appears(in: text) { candidates.removeAll { $0 == .chinese } }
        if candidates.isEmpty { candidates = expected.filter { $0.script == .latin } }
        if candidates.count > 1 {
            let likely = text.likelyLanguage(among: candidates.flatMap(\.recognizerLanguages))
            if let match = candidates.first(where: { likely.map($0.recognizerLanguages.contains) == true }) { return match.language }
            if candidates.contains(where: { $0.language == previous }) { return previous }
            if let main, candidates.contains(main) { return main.language }
            if candidates.contains(.english) { return .english }
        }
        return candidates.first?.language ?? .english
    }

    /// Automatic detection occasionally hears another language entirely, such as Korean in a Japanese meeting.
    func hasUnexpectedScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.properties.isAlphabetic && !Script.latin.contains(scalar) && !expected.contains { $0.script.contains(scalar) }
        }
    }
}

extension SpokenLanguage {
    var language: Locale.Language { Locale.Language(identifier: rawValue) }
}

private extension SpokenLanguage {
    var recognizerLanguages: [NLLanguage] {
        self == .chinese ? [.simplifiedChinese, .traditionalChinese] : [NLLanguage(rawValue)]
    }

    var script: Script {
        switch self {
        case .japanese: .japanese
        case .chinese: .han
        case .korean: .hangul
        case .greek: .greek
        case .arabic: .arabic
        default: .latin
        }
    }
}

enum Script {
    case latin, japanese, kana, han, hangul, greek, arabic

    func appears(in text: String) -> Bool { text.unicodeScalars.contains(where: contains) }

    func contains(_ scalar: Unicode.Scalar) -> Bool {
        let ranges: [ClosedRange<UInt32>] = switch self {
        case .latin: [0...0x024F, 0x1E00...0x1EFF, 0xFF21...0xFF5A]
        case .japanese: [0x3041...0x30FF, 0xFF66...0xFF9F, 0x3005...0x3005, 0x3400...0x9FFF, 0xF900...0xFAFF]
        case .kana: [0x3041...0x30FF, 0xFF66...0xFF9F]
        case .han: [0x3005...0x3005, 0x3400...0x9FFF, 0xF900...0xFAFF]
        case .hangul: [0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF]
        case .greek: [0x0370...0x03FF, 0x1F00...0x1FFF]
        case .arabic: [0x0600...0x06FF, 0x0750...0x077F, 0xFB50...0xFDFF, 0xFE70...0xFEFC]
        }
        return ranges.contains { $0.contains(scalar.value) }
    }
}
