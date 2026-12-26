import Foundation
import Testing
@testable import LiveTranslate

struct ReadinessTests {
    private let polish = Locale.Language(identifier: "pl")
    private let greek = Locale.Language(identifier: "el")
    private let english = Locale.Language.english

    @Test func oneInstalledLanguageIsEnough() {
        #expect(Problem.apple([polish: .supported, greek: .unsupported, .init(identifier: "ja"): .installed], source: nil, into: english) == nil)
    }

    @Test func offersOnlyWhatCanBeDownloaded() {
        #expect(Problem.apple([polish: .supported, greek: .unsupported], source: nil, into: english) == .noAppleLanguage([polish], into: english))
    }

    @Test func saysWhenAppleCannotTranslate() {
        let problem = Problem.apple([greek: .unsupported], source: greek, into: english)
        #expect(problem == .cannotTranslate(.apple, greek, into: english))
        #expect(problem?.title == "Apple Translation can’t translate Greek into English")
        #expect(Problem.cannotTranslate(.apple, nil, into: greek).title == "Apple Translation can’t translate into Greek")
        #expect(problem?.preventsStart == true)
    }

    @Test func nothingToTranslateIsNoProblem() { #expect(Problem.apple([:], source: english, into: english) == nil) }

    @Test func onlyRequiredModelsPreventStart() {
        #expect(!Problem.notDownloaded([.speakerLabels]).preventsStart)
        #expect(!Problem.notDownloaded([.localHelper(.gemmaE4B)]).preventsStart)
        #expect(Problem.notDownloaded([.speakerLabels, .voiceDetection]).preventsStart)
        #expect(!Problem.ollamaIsClosed.preventsStart)
    }

    /// Nobody should download a model they cannot use.
    @Test func checksTheLanguageBeforeTheDownload() async {
        let turkish = Locale.Language(identifier: "tr")
        let speech = SpeechSettings(model: .cohere, appleLanguage: "ja-JP", spokenLanguages: SpokenLanguages(main: nil, target: turkish))
        let check = await ReadinessCheck(Choices(speech: speech, speakerLabels: false, translator: .local(.plamo2B), target: turkish))
        #expect(check.translation == .cannotTranslate(.local(.plamo2B), nil, into: turkish))
        // Which one depends on the Mac.
        #expect(check.suggestion != nil && check.suggestion != .local(.plamo2B))
    }

    /// Someone who hears only English can still choose a translator, and has to be told that it is missing.
    @Test func offersAChosenModelBeforeItIsNeeded() async {
        let speech = SpeechSettings(model: .apple, appleLanguage: "en-US", spokenLanguages: SpokenLanguages(main: nil, target: english))
        let check = await ReadinessCheck(Choices(speech: speech, speakerLabels: false, translator: .local(.plamo2B), target: english))
        // It may be on this Mac already.
        #expect(check.translation == (LocalModel.plamo2B.isInstalled ? nil : .notDownloaded([.local(.plamo2B)])))
        #expect(!check.needsTranslation)
        #expect(check.canStart == (check.speech?.preventsStart != true))
    }

    /// Choosing a language still leaves room for English, so only English into English leaves nothing to translate.
    @Test func needsNoTranslatorForEnglishIntoEnglish() {
        func needsTranslation(_ model: SpeechModel, _ spoken: SpokenLanguage?, into target: Locale.Language) -> Bool {
            SpeechSettings(model: model, appleLanguage: "en-US", spokenLanguages: SpokenLanguages(main: spoken, target: target))
                .needsTranslation(into: target)
        }
        let japanese = Locale.Language(identifier: "ja")
        for model in [SpeechModel.cohere, .cohereFull] {
            #expect(!needsTranslation(model, .english, into: english))
            #expect(needsTranslation(model, nil, into: english))
            #expect(needsTranslation(model, .japanese, into: english))
            #expect(needsTranslation(model, .japanese, into: japanese))
        }
        #expect(!needsTranslation(.apple, nil, into: english))
        #expect(needsTranslation(.apple, nil, into: japanese))
        #expect(!needsTranslation(.parakeetEnglish, nil, into: english))
        #expect(needsTranslation(.parakeetEnglish, nil, into: japanese))
        #expect(needsTranslation(.parakeetEuropean, nil, into: english))
    }

    @Test func namesWhatIsMissing() {
        #expect(Problem.notDownloaded([.cohere, .voiceDetection]).title == "Cohere Transcribe 2 Nano isn’t downloaded")
        #expect(Problem.notDownloaded([.cohere, .speakerLabels, .voiceDetection]).title == "Cohere Transcribe 2 Nano and speaker labels aren’t downloaded")
        #expect(Problem.notDownloaded([.voiceDetection]).title == "Voice detection isn’t downloaded")
        #expect(Problem.notDownloaded([.speakerLabels]).title == "Speaker labels aren’t downloaded")
        #expect(Problem.notDownloaded([.speakerLabels, .voiceDetection]).title == "Speaker labels and voice detection aren’t downloaded")
    }
}

@MainActor
struct DownloadsTests {
    private struct Failed: LocalizedError { var errorDescription: String? { "No connection" } }

    @Test func eachDownloadKeepsItsOwnProgressAndError() async throws {
        let downloads = Downloads(fetch: { download, _ in
            if download == .local(.gemma12B) { throw Failed() }
            try await Task.sleep(for: .seconds(60))
        })
        downloads.start([.local(.gemma12B), .cohere])
        while downloads.progress[.local(.gemma12B)] != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(downloads.errors == [.local(.gemma12B): "No connection"])
        #expect(downloads.progress == [.cohere: 0])
        #expect(downloads.progress(of: [.cohere, .speakerLabels]) == 0)
        #expect(downloads.progress(of: [.speakerLabels]) == nil)

        downloads.cancel([.cohere])
        while downloads.progress[.cohere] != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(downloads.errors[.cohere] == nil)
    }
}
