import Foundation
import Testing
@testable import LiveTranslate

struct RecommendationTests {
    private func recommend(_ spoken: String?, into target: String = "en", gigabytes: Int64, apple: Bool = true) -> Recommendation {
        Recommendation(
            for: spoken.map(MeetingLanguage.one) ?? .several, into: Locale.Language(identifier: target), memory: gigabytes << 30, appleTranslates: apple
        )
    }

    @Test(arguments: [nil, "ja", "de"] as [String?])
    func suitsTheMemory(spoken: String?) {
        #expect(recommend(spoken, gigabytes: 8).translator == .apple)
        #expect(recommend(spoken, gigabytes: 8).alternative == .local(.plamo2B))
        for gigabytes: Int64 in [16, 18] {
            #expect(recommend(spoken, gigabytes: gigabytes).translator == .local(.plamo2B))
            #expect(recommend(spoken, gigabytes: gigabytes).alternative == .local(.gemmaE4B))
        }
        for gigabytes: Int64 in [24, 32, 64] {
            #expect(recommend(spoken, gigabytes: gigabytes).translator == .local(.gemmaE4B))
            #expect(recommend(spoken, gigabytes: gigabytes).alternative == .local(.plamo2B))
        }
    }

    @Test func usesAppleWherePLaMoLacksTheLanguage() {
        #expect(recommend("pt", gigabytes: 8).translator == .apple)
        #expect(recommend("pt", gigabytes: 8).alternative == nil)
        #expect(recommend("pt", gigabytes: 16).translator == .apple)
        #expect(recommend("pt", gigabytes: 16).alternative == .local(.gemmaE4B))
        #expect(recommend("ja", into: "uk", gigabytes: 16).translator == .apple)
        #expect(recommend("pt", gigabytes: 24).alternative == .apple)
    }

    /// Apple Translation knows neither Bulgarian nor Greek.
    @Test func fallsBackToTheLightestThatKnowsTheLanguage() {
        #expect(recommend("bg", gigabytes: 8, apple: false).translator == .local(.plamo2B))
        #expect(recommend("bg", gigabytes: 8, apple: false).alternative == nil)
        for gigabytes: Int64 in [8, 16] {
            #expect(recommend("el", gigabytes: gigabytes, apple: false).translator == .local(.gemmaE4B))
            #expect(recommend("el", gigabytes: gigabytes, apple: false).alternative == nil)
        }
    }

    @Test func choosesTheSpeechModelByLanguage() {
        for language in SpokenLanguage.allCases { #expect(MeetingLanguage.one(language.rawValue).speechModel == .cohere) }
        for code in ["ru", "uk", "cs", "da", "sv", "fi", "hu", "ro", "bg", "hr", "sk"] {
            #expect(MeetingLanguage.one(code).speechModel == .parakeetEuropean)
        }
        #expect(MeetingLanguage.one("yue").speechModel == .apple)
        #expect(MeetingLanguage.several.speechModel == .cohere)
        #expect(MeetingLanguage.choices.count == 26)
        #expect(!MeetingLanguage.choices.contains(.one("et"))) // Heard, but not identified.
    }

    @Test func translatesTheEnglishInAMeetingHeldInTheTargetLanguage() {
        let greek = Locale.Language(identifier: "el")
        #expect(Recommendation.source(for: greek, into: greek) == .english)
        #expect(Recommendation.source(for: nil, into: greek) == nil)
    }

    @Test func suggestsTheLanguageOfTheMac() {
        #expect(TargetLanguage.suggested(for: ["ja-JP", "en-US"]) == "ja")
        #expect(TargetLanguage.suggested(for: ["zh-TW"]) == "zh-Hant")
        #expect(TargetLanguage.suggested(for: ["zh-Hans-CN"]) == "zh-Hans")
        #expect(TargetLanguage.suggested(for: ["pt-BR"]) == "pt")
        #expect(TargetLanguage.suggested(for: ["fi-FI"]) == "en") // Not offered.
    }
}

struct SetupPlanTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "SetupPlanTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func nothingIsChosenAtFirst() throws { try withDefaults { #expect(MeetingLanguage.current(in: $0) == nil) } }

    @Test(arguments: [MeetingLanguage.several, .one("ja"), .one("en"), .one("ru"), .one("yue")])
    func remembersWhatWasApplied(spoken: MeetingLanguage) throws {
        try withDefaults { defaults in
            let plan = SetupPlan(spoken: spoken, target: "de", speech: spoken.speechModel, translator: .local(.plamo2B))
            #expect(!plan.isApplied(in: defaults))
            plan.apply(to: defaults)
            #expect(plan.isApplied(in: defaults))
            #expect(MeetingLanguage.current(in: defaults) == spoken)
            #expect(TranslationModel.stored(in: defaults) == .local(.plamo2B))
        }
    }

    @Test func anotherLanguageReplacesTheEarlierOne() throws {
        try withDefaults { defaults in
            for spoken in [MeetingLanguage.one("ja"), .one("ru"), .one("uk"), .several] {
                let plan = SetupPlan(spoken: spoken, target: "en", speech: spoken.speechModel, translator: .apple)
                #expect(!plan.isApplied(in: defaults))
                plan.apply(to: defaults)
                #expect(MeetingLanguage.current(in: defaults) == spoken)
            }
        }
    }

    @Test func keepsTheTranslatorWhenNoneIsNeeded() throws {
        try withDefaults { defaults in
            defaults.set("gemma-12b", forKey: TranslationModel.key)
            let plan = SetupPlan(spoken: .one("en"), target: "en", speech: .cohere, translator: .apple)
            #expect(!plan.needsTranslation(in: defaults))
            plan.apply(to: defaults)
            #expect(TranslationModel.stored(in: defaults) == .local(.gemma12B))
            #expect(plan.isApplied(in: defaults))
        }
    }

    @Test func keepsTheRegionOfAppleSpeech() throws {
        try withDefaults { defaults in
            defaults.set("apple", forKey: SpeechModel.key)
            defaults.set("en-GB", forKey: SpeechModel.appleLanguageKey)
            let plan = SetupPlan(spoken: .one("en"), target: "ja", speech: .apple, translator: .apple)
            #expect(plan.settings(in: defaults).appleLanguage == "en-GB")
            let cantonese = SetupPlan(spoken: .one("yue"), target: "ja", speech: .apple, translator: .apple)
            #expect(cantonese.settings(in: defaults).appleLanguage == "yue-CN")
        }
    }
}
