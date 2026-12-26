import Foundation
import Testing
@testable import LiveTranslate

@MainActor
struct TranscriptFileTests {
    private let japanese = Locale.Language(identifier: "ja")
    private let english = Locale.Language(identifier: "en")

    @Test func writesMatchingParagraphs() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = TranscriptFile(appName: "Test", target: english, clockStart: 100, root: root)
        let spoken: [(Speaker?, Locale.Language, [String], String)] = [
            (nil, japanese, ["おっ。", "おっと。"], "Oh. Whoops."),
            (.you, english, ["Hello.", "How are you?"], "Hello. How are you?"),
            (.number(1), japanese, ["元気です。"], "I'm well."),
        ]
        let session = Session(file: file, target: english)
        var passages: [Passage] = []
        var time = 101.5
        for (speaker, language, texts, translation) in spoken {
            var passage = Passage(session: session)
            for text in texts {
                let phrase = Phrase(original: text, language: language, target: english, speaker: speaker, start: time, end: time + 1.25)
                time += 2
                passage.phrases.append(phrase)
                try file.append(phrase, to: passage)
            }
            passage.polished = translation
            passages.append(passage)
        }
        try file.writeTranslation(passages)

        #expect(try read("Original.txt", in: root) == "[time]\nおっ。おっと。\n\n[time] You\nHello. How are you?\n\n[time] Speaker 1\n元気です。")
        #expect(try read("English.txt", in: root) == "[time]\nOh. Whoops.\n\n[time] You\nHello. How are you?\n\n[time] Speaker 1\nI'm well.")
        #expect(try read("Segments.jsonl", in: root) == """
            {"end":2.75,"language":"ja","speaker":null,"start":1.5,"text":"おっ。"}
            {"end":4.75,"language":"ja","speaker":null,"start":3.5,"text":"おっと。"}
            {"end":6.75,"language":"en","speaker":"You","start":5.5,"text":"Hello."}
            {"end":8.75,"language":"en","speaker":"You","start":7.5,"text":"How are you?"}
            {"end":10.75,"language":"ja","speaker":"Speaker 1","start":9.5,"text":"元気です。"}

            """)
    }

    @Test func renamesSpeakersEverywhere() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = TranscriptFile(appName: "Test", target: english, clockStart: 100, root: root)
        let session = Session(file: file, target: english)
        var passages: [Passage] = []
        func say(_ text: String, _ speaker: Speaker, at time: Double, inNewPassage: Bool = true) throws {
            if inNewPassage { passages.append(Passage(session: session)) }
            let phrase = Phrase(original: text, language: english, target: english, speaker: speaker, start: time, end: time + 1)
            passages[passages.count - 1].phrases.append(phrase)
            try file.append(phrase, to: passages[passages.count - 1])
        }

        // Before there is a file.
        #expect(session.rename(.number(2), to: "Ben"))
        try file.rewrite(passages)
        #expect(!FileManager.default.fileExists(atPath: root.path(percentEncoded: false)))

        try say("Hello.", .number(1), at: 101)
        try say("Hi.", .number(2), at: 103)
        #expect(session.rename(.number(1), to: "  田中\n さん "))
        #expect(!session.rename(.number(1), to: "田中 さん"))
        try file.rewrite(passages)
        // Goes on in the same paragraph, and in a new one.
        try say("Bye.", .number(2), at: 105, inNewPassage: false)
        try say("Bye.", .number(1), at: 107)

        let text = "[time] 田中 さん\nHello.\n\n[time] Ben\nHi. Bye.\n\n[time] 田中 さん\nBye."
        #expect(try read("Original.txt", in: root) == text)
        #expect(try read("English.txt", in: root) == "[time] 田中 さん\nHello.\n\n[time] Ben\nHi.")
        #expect(try read("Segments.jsonl", in: root) == """
            {"end":2,"language":"en","speaker":"田中 さん","start":1,"text":"Hello."}
            {"end":4,"language":"en","speaker":"Ben","start":3,"text":"Hi."}
            {"end":6,"language":"en","speaker":"Ben","start":5,"text":"Bye."}
            {"end":8,"language":"en","speaker":"田中 さん","start":7,"text":"Bye."}

            """)

        // What was appended is what a rewrite gives.
        try file.rewrite(passages)
        #expect(try read("Original.txt", in: root) == text)
        let folder = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 3)
    }

    @Test func voicesWithOneNameAreOnePerson() {
        let session = Session(file: nil, target: english)
        #expect(session.person(.number(3)) == .number(3))
        #expect(session.rename(.number(1), to: "Aiko") && session.rename(.number(3), to: "Aiko"))
        #expect(session.person(.number(3)) == .number(1))
        #expect(session.person(.number(2)) == .number(2))
        #expect(session.person(.you) == .you)
        #expect(session.person(nil) == nil)
        #expect(session.rename(.number(3), to: " "))
        #expect(session.name(of: .number(3)) == "Speaker 3")
        #expect(session.person(.number(3)) == .number(3))
        #expect(!session.rename(.number(3), to: "Speaker 3"))
    }

    @Test func youCanHaveANameToo() {
        let session = Session(file: nil, target: english, ownName: "Jamie")
        #expect(session.name(of: .you) == "Jamie")
        // Somebody else with the same name is still somebody else.
        #expect(session.rename(.number(2), to: "Jamie"))
        #expect(session.person(.number(2)) == .number(2))
        #expect(session.person(.you) == .you)
        #expect(session.rename(.you, to: ""))
        #expect(session.name(of: .you) == "You")
        #expect([Speaker.you, .number(2), .number(1)].sorted() == [.number(1), .number(2), .you])
    }

    private func read(_ name: String, in root: URL) throws -> String {
        let folder = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        return try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            .replacing(/\[\d\d:\d\d:\d\d\]/, with: "[time]")
    }
}
