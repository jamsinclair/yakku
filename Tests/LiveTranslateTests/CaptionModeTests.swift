import Foundation
import Testing
@testable import LiveTranslate

struct CaptionModeTests {
    @Test func meetingHearsAnAppAndTheMicrophoneIfYouLike() {
        #expect(CaptionMode.meeting.sourceKey != nil)
        #expect(CaptionMode.meeting.microphone == .optional)
        #expect(CaptionMode.meeting.tellsSpeakersApart)
    }

    @Test func inPersonHearsOnlyTheMicrophone() {
        #expect(CaptionMode.inPerson.sourceKey == nil)
        #expect(CaptionMode.inPerson.savedSource == nil)
        #expect(CaptionMode.inPerson.microphone == .required)
        #expect(CaptionMode.inPerson.tellsSpeakersApart)
    }

    @Test func videoHearsOnlyTheApp() {
        #expect(CaptionMode.video.sourceKey != nil)
        #expect(CaptionMode.video.microphone == .never)
        #expect(!CaptionMode.video.tellsSpeakersApart)
    }

    @Test func meetingAndVideoRememberTheirOwnApp() {
        #expect(CaptionMode.meeting.sourceKey != CaptionMode.video.sourceKey)
    }

    /// Chosen in versions without modes, which only had meetings.
    @Test func meetingKeepsTheEarlierSource() { #expect(CaptionMode.meeting.sourceKey == "selectedAppID") }
}

@MainActor
struct DraftTests {
    private let japanese = Locale.Language(identifier: "ja")

    private func phrase(_ original: String, draft: String?, translation: String? = nil) -> Phrase {
        var phrase = Phrase(original: original, language: japanese, target: .english, speaker: nil, start: 0, end: 1, draft: draft)
        phrase.translation = translation
        return phrase
    }

    @Test func onlyShowsDraftsOfWhatIsNotTranslated() {
        var passage = Passage(session: Session(file: nil, target: .english))
        passage.phrases = [phrase("はい。", draft: "Yeah.", translation: "Yes."), phrase("行きます。", draft: "I go.")]
        #expect(passage.translation == "Yes.")
        #expect(passage.draft == "I go.")
        passage.phrases[1].translation = "I will go."
        #expect(passage.translation == "Yes. I will go.")
        #expect(passage.draft.isEmpty)
    }
}
