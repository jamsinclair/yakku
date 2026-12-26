import Foundation

/// PLaMo 3 Translate only translates. It takes settings where other models take instructions.
enum PLaMo {
    static let stopMarkers = ["<|plamo:tag|>", "<|plamo:bos|>"]

    private static let languages: Set = [
        "ja", "en", "zh-hans", "zh-hant", "ko", "ar", "az", "be", "bg", "bn", "ca", "ceb", "de", "es", "et", "eu", "fa", "fr",
        "gu", "he", "hi", "hr", "hu", "hy", "id", "it", "jv", "ka", "kk", "km", "lt", "lv", "ml", "mr", "ms", "my", "ne", "nl",
        "pa", "pl", "ru", "si", "sk", "sl", "sr", "sw", "ta", "te", "th", "tl", "ur", "uz", "vi",
    ]

    static func matches(_ model: String) -> Bool { model.lowercased().contains("plamo-3-translate") }

    /// `source` is nil when the spoken language is detected.
    static func supports(_ source: Locale.Language?, into target: Locale.Language) -> Bool {
        [source, target].compactMap { $0 }.allSatisfy { code($0) != nil }
    }

    /// For Ollama, whose template for PLaMo turns these into its markers.
    static func settings(from source: Locale.Language, into target: Locale.Language) throws -> String {
        guard let source = code(source), let target = code(target) else { throw UnknownLanguage() }
        return "[plamo-translate]\nsource_lang=\(source)\ntarget_lang=\(target)"
    }

    /// Follows the chat template in PFN's own model files (PFML3), which has no line breaks between the parts.
    static func prompt(
        for original: String, from source: Locale.Language, into target: Locale.Language, context: [Translator.Pair]
    ) throws -> [PromptPiece] {
        guard let sourceCode = code(source), let targetCode = code(target) else { throw UnknownLanguage() }
        var pieces = [PromptPiece(text: "<|plamo:bos|><|plamo:tag|>dataset<|plamo:msg|>translation", isMarkup: true)]
        func add(_ part: String, _ code: String, _ content: String?) {
            pieces.append(PromptPiece(text: "<|plamo:tag|>\(part)<|plamo:key|>lang<|plamo:val|>\(code)<|plamo:msg|>", isMarkup: true))
            guard let content else { return }
            pieces.append(PromptPiece(text: content.trimmingCharacters(in: .whitespacesAndNewlines), isMarkup: false))
        }
        // PLaMo cannot be told that a sentence may continue on the next line.
        for pair in context {
            add("input", sourceCode, pair.original.joiningLines(in: source))
            add("output", targetCode, pair.translation)
        }
        add("input", sourceCode, original.joiningLines(in: source))
        add("output", targetCode, nil)
        return pieces
    }

    private struct UnknownLanguage: LocalizedError {
        var errorDescription: String? { "PLaMo doesn’t know this language." }
    }

    private static func code(_ language: Locale.Language) -> String? {
        guard var code = language.languageCode?.identifier else { return nil }
        if code == "zh" { code = language.script == .hanTraditional ? "zh-hant" : "zh-hans" }
        return languages.contains(code) ? code : nil
    }
}
