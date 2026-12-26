import Foundation
import Testing
@testable import LiveTranslate

struct LanguageTests {
    private func settings(_ model: SpeechModel, apple: String = "ko-KR", main: SpokenLanguage? = nil, target: String = "en") -> SpeechSettings {
        SpeechSettings(model: model, appleLanguage: apple, spokenLanguages: SpokenLanguages(main: main, target: .init(identifier: target)))
    }

    private func codes(_ settings: SpeechSettings) -> Set<String> { Set(settings.expectedLanguages.map(\.minimalIdentifier)) }

    @Test func expectsWhatEachSpeechModelHears() {
        for cohere in [SpeechModel.cohere, .cohereFull] {
            #expect(codes(settings(cohere)).count == 14)
            #expect(codes(settings(cohere, main: .korean, target: "es")) == ["ko", "en", "es"])
        }
        #expect(codes(settings(.apple)) == ["ko"])
        #expect(codes(settings(.parakeetEnglish)) == ["en"])
        #expect(codes(settings(.parakeetEuropean)).isDisjoint(with: ["ar", "ja", "ko", "vi", "zh"]))
    }

    @Test func listsEveryLanguageParakeetHears() {
        let identified = Set(SpeechModel.parakeetEuropean.languages.map(\.minimalIdentifier))
        let others = Set(SpeechModel.parakeetEuropean.unidentifiedLanguages.map(\.minimalIdentifier))
        #expect(identified.isDisjoint(with: others))
        #expect(identified.count + others.count == 25)
    }

    /// Apple's model writes English replies in English, whichever of these it expects.
    @Test(arguments: ["ja-JP", "ko-KR", "zh-CN", "zh-TW", "yue-CN"])
    func hasItsOwnScript(identifier: String) { #expect(!Locale.Language(identifier: identifier).usesLatinAlphabet) }

    @Test(arguments: ["en-US", "de-AT", "fr-BE", "pt-BR"])
    func usesTheLatinAlphabet(identifier: String) { #expect(Locale.Language(identifier: identifier).usesLatinAlphabet) }

    @Test func recognizesLatinText() {
        for text in ["OK, thanks.", "Crème brûlée", "２０"] { #expect(text.usesLatinAlphabet) }
        for text in ["はい", "네, OK", "明白了", "Ναι"] { #expect(!text.usesLatinAlphabet) }
    }

    @Test(arguments: [TranslationModel.ollama("hf.co/pfnet/plamo-3-translate-2b"), .local(.plamo2B)])
    func onlyOffersWhatPLaMoKnows(plamo: TranslationModel) async {
        #expect(await plamo.supports(nil, into: .init(identifier: "ko")))
        #expect(await !plamo.supports(nil, into: .init(identifier: "tr")))
        #expect(await !plamo.supports(.init(identifier: "el"), into: .english))
        #expect(await TranslationModel.ollama("gemma4:12b").supports(nil, into: .init(identifier: "tr")))
    }

    @Test func speechInTheTargetLanguageNeedsNoTranslator() async {
        #expect(await TranslationModel.apple.supports(.init(identifier: "el"), into: .init(identifier: "el")))
    }

    /// The app's text decides, or a Japanese Mac would get Japanese names in English sentences.
    @Test func namesFollowTheTextOfTheApp() {
        let japaneseMac = Locale(identifier: "ja_JP")
        #expect(Locale.interface(app: "en", mac: japaneseMac).localizedString(forIdentifier: "ja") == "Japanese")
        #expect(Locale.interface(app: "ja", mac: japaneseMac) == japaneseMac)
        #expect(Locale.interface(app: "en", mac: Locale(identifier: "en_AU")).identifier == "en_AU")
    }

    @Test func namesLeaveOutTheRegionButNotTheScript() {
        #expect(Locale.Language(identifier: "ja-JP").name == "Japanese")
        #expect(Locale.Language(identifier: "zh").name == "Chinese")
        #expect(Locale.Language(identifier: "zh-TW").name == "Chinese, Traditional")
        #expect(SpokenLanguages.choices.allSatisfy { $0.language.name == $0.englishName })
    }
}
