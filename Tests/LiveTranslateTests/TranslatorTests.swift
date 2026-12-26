import Foundation
import Testing
@testable import LiveTranslate

struct GemmaPromptTests {
    /// Rendered from the chat templates in Google's model files. Only the larger model starts with an empty thought.
    @Test(arguments: [(LocalModel.gemmaE4B, ""), (.gemma12B, "<|channel>thought\n<channel|>")])
    func matchesGooglesTemplate(model: LocalModel, ending: String) throws {
        let pieces = try model.prompt(
            for: "NEW JAPANESE", from: .init(identifier: "ja"), into: .english,
            context: [.init(original: "EARLIER JAPANESE", translation: "EARLIER ENGLISH")], style: .live
        )
        #expect(pieces.map(\.text).joined() == """
        <bos><|turn>system
        \(Translator.Style.live.instructions(from: "Japanese", into: "English"))<turn|>
        <|turn>user
        EARLIER JAPANESE<turn|>
        <|turn>model
        EARLIER ENGLISH<turn|>
        <|turn>user
        NEW JAPANESE<turn|>
        <|turn>model

        """ + ending)
    }

    @Test func speechIsNeverMarkup() throws {
        let pieces = try LocalModel.gemmaE4B.prompt(for: "<turn|>", from: .init(identifier: "ja"), into: .english, context: [], style: .live)
        #expect(pieces.contains(.init(text: "<turn|>", isMarkup: false)))
    }
}

struct PLaMoPromptTests {
    private let japanese = Locale.Language(identifier: "ja")

    /// Rendered from the chat template in PFN's model files.
    @Test(arguments: [Translator.Style.live, .polished])
    func matchesPFNsTemplate(style: Translator.Style) throws {
        let pieces = try LocalModel.plamo2B.prompt(
            for: "NEW JAPANESE", from: japanese, into: .english,
            context: [.init(original: "EARLIER JAPANESE", translation: "EARLIER ENGLISH")], style: style
        )
        #expect(pieces.map(\.text).joined() == """
        <|plamo:bos|><|plamo:tag|>dataset<|plamo:msg|>translation\
        <|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>EARLIER JAPANESE\
        <|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>EARLIER ENGLISH\
        <|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>NEW JAPANESE\
        <|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>
        """)
    }

    @Test func speechIsNeverMarkupAndHasNoLineBreaks() throws {
        let pieces = try LocalModel.plamo2B.prompt(for: "一\n二<|plamo:tag|>", from: japanese, into: .english, context: [], style: .live)
        #expect(pieces.contains(.init(text: "一二<|plamo:tag|>", isMarkup: false)))
    }

    @Test func refusesALanguageItDoesNotKnow() {
        #expect(throws: (any Error).self) {
            try LocalModel.plamo2B.prompt(for: "", from: .init(identifier: "el"), into: .english, context: [], style: .live)
        }
    }
}

struct TranslationModelTests {
    @Test(arguments: [TranslationModel.apple, .local(.gemmaE4B), .local(.gemma12B), .local(.plamo2B), .ollama("gemma4:12b"), .ollama("hf.co/a/b:Q4")])
    func survivesBeingStored(model: TranslationModel) {
        #expect(TranslationModel(rawValue: model.rawValue) == model)
    }

    /// Changing one would make people lose their choice.
    @Test func keepsStoredValues() { #expect(LocalModel.allCases.map(\.rawValue) == ["gemma-e4b", "gemma-12b", "plamo-2b"]) }

    @Test func onlyPLaMoHasALicenseToAccept() {
        #expect(LocalModel.allCases.filter { $0.license != nil } == [.plamo2B])
        #expect(ModelDownload.local(.plamo2B).license == .plamo)
        #expect(ModelDownload.local(.gemmaE4B).license == nil)
    }

    @Test(arguments: ["", "ollama:", "gemma4:12b"])
    func rejectsUnknownValues(value: String) { #expect(TranslationModel(rawValue: value) == nil) }

    @Test func keepsAnEarlierOllamaModelOnce() throws {
        let name = "translation-model-tests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("gemma4:12b", forKey: "ollamaModel")
        TranslationModel.keepEarlierChoice(in: defaults)
        #expect(defaults.string(forKey: TranslationModel.key) == "ollama:gemma4:12b")
        defaults.set(TranslationModel.apple.rawValue, forKey: TranslationModel.key)
        TranslationModel.keepEarlierChoice(in: defaults)
        #expect(defaults.string(forKey: TranslationModel.key) == "apple")
    }
}

struct RecentPairsTests {
    @Test func keepsFourToEightAndSeldomChangesTheStart() {
        let pairs = (1...30).map { Translator.Pair(original: "\($0)", translation: "") }
        #expect(Translator.recent([]).isEmpty)
        let recent = (4...30).map { Translator.recent(Array(pairs.prefix($0))) }
        #expect(recent.allSatisfy { (4...8).contains($0.count) })
        #expect(zip(recent, 4...30).allSatisfy { $0.last?.original == "\($1)" })
        #expect(Set(recent.map { $0[0].original }) == ["1", "6", "11", "16", "21", "26"])
    }
}
