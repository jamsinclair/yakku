import Foundation
import Testing
@testable import LiveTranslate

/// Decides which speech is translated, and which is shown as it is.
struct SpokenLanguagesTests {
    private func identify(_ text: String, main: SpokenLanguage? = nil, target: String = "en", after previous: String) -> String? {
        SpokenLanguages(main: main, target: .init(identifier: target))
            .identify(text, previous: .init(identifier: previous)).languageCode?.identifier
    }

    @Test(arguments: ["Okay.", "No.", "Sounds good.", "I think we should ship this on Friday."], [nil, SpokenLanguage.japanese])
    func hearsEnglishRepliesInAJapaneseMeeting(text: String, main: SpokenLanguage?) {
        #expect(identify(text, main: main, after: "ja") == "en")
    }

    @Test(arguments: ["はい。", "来週リリースします。", "SharePointのmigrationについてdiscussionします。"], [nil, SpokenLanguage.japanese])
    func hearsJapaneseAfterEnglish(text: String, main: SpokenLanguage?) {
        #expect(identify(text, main: main, after: "en") == "ja")
    }

    @Test(arguments: [("I think we should ship this on Friday.", "en"), ("Creo que deberíamos lanzarlo el viernes.", "es")], [nil, SpokenLanguage.spanish])
    func tellsLanguagesWithTheSameAlphabetApart(phrase: (text: String, language: String), main: SpokenLanguage?) {
        for previous in ["en", "es"] { #expect(identify(phrase.text, main: main, after: previous) == phrase.language) }
    }

    /// The same word in both languages.
    @Test(arguments: ["en", "es"])
    func staysWithThePreviousLanguageWhenUnsure(previous: String) {
        #expect(identify("No.", main: .spanish, after: previous) == previous)
    }

    @Test func startsFromTheChosenLanguage() {
        #expect(SpokenLanguages(main: .spanish, target: .init(identifier: "fr")).initial == .init(identifier: "es"))
        #expect(SpokenLanguages(main: nil, target: .init(identifier: "fr")).initial == .english)
    }

    /// The previous phrase was Japanese, so it cannot decide between two languages in the Latin alphabet.
    @Test func prefersTheChosenLanguageToEnglishWhenUnsure() {
        #expect(identify("No.", main: .spanish, target: "ja", after: "ja") == "es")
    }

    @Test func kanaIsAlwaysJapanese() {
        // Without the kana, Apple's language recognizer is unsure about this one.
        #expect(identify("多分ね。", after: "zh") == "ja")
        #expect(identify("我们下周开会讨论预算。", after: "ja") == "zh")
    }

    /// Translating it turns 田中さん into Mr. Tanaka, which reads better than leaving it.
    @Test func englishWithJapaneseCharactersIsTranslated() {
        #expect(identify("I talked to 田中さん about the budget yesterday.", after: "en") == "ja")
    }

    @Test func onlyAChosenLanguageMakesAScriptUnexpected() {
        #expect(SpokenLanguages(main: .japanese, target: .english).hasUnexpectedScript("감사합니다"))
        #expect(!SpokenLanguages(main: .japanese, target: .english).hasUnexpectedScript("はい, OK."))
        #expect(!SpokenLanguages(main: nil, target: .english).hasUnexpectedScript("감사합니다"))
    }

    @Test(arguments: [("en-GB", "en"), ("es", "es-MX")])
    func speechInTheTargetLanguageIsShownAsItIs(spoken: String, target: String) {
        #expect(phrase(spoken, into: target).translation == "Hello")
    }

    @Test(arguments: [("ja", "en"), ("en", "ja")])
    func otherSpeechWaitsForATranslation(spoken: String, target: String) {
        #expect(phrase(spoken, into: target).translation == nil)
    }

    private func phrase(_ language: String, into target: String) -> Phrase {
        Phrase(original: "Hello", language: .init(identifier: language), target: .init(identifier: target), speaker: nil, start: 0, end: 1)
    }
}
