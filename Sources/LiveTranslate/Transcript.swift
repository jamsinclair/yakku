import Foundation
import Observation

struct Phrase: Identifiable {
    /// Stands in for a translation that failed.
    static let notTranslated = "[not translated]"

    let id = UUID()
    let original: String
    let language: Locale.Language
    /// Nil for the app, when it is not known who.
    let speaker: Speaker?
    /// When it was spoken, in seconds since the Mac started.
    let start: Double
    let end: Double
    /// The last preview, shown until the translation is ready so the line never goes blank.
    let draft: String?
    /// The same as the original when it was already in the target language.
    var translation: String?

    init(
        original: String, language: Locale.Language, target: Locale.Language, speaker: Speaker?,
        start: Double, end: Double, draft: String? = nil
    ) {
        self.original = original
        self.language = language
        self.speaker = speaker
        self.start = start
        self.end = end
        self.draft = draft
        translation = language.isSameLanguage(as: target) ? original : nil
    }
}

/// From one start to the next, with any pauses in between. Speech can still be on its way when the next session begins, so it carries
/// the session it belongs to.
@MainActor
@Observable
final class Session {
    /// Where it is saved, or nil when saving is off.
    let file: TranscriptFile?
    let target: Locale.Language
    private var names: [Speaker: String] = [:]

    init(file: TranscriptFile?, target: Locale.Language, ownName: String? = nil) {
        self.file = file
        self.target = target
        names[.you] = ownName
    }

    func name(of speaker: Speaker) -> String { names[speaker] ?? speaker.name }

    /// Without a name it is "Speaker 1" or "You" again. False when nothing changed.
    func rename(_ speaker: Speaker, to text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let name = words.isEmpty || words == speaker.name ? nil : String(words.prefix(60))
        guard name != names[speaker] else { return false }
        names[speaker] = name
        return true
    }

    /// The speaker model sometimes hears one person as two, so voices with the same name count as the first of them.
    func person(_ speaker: Speaker?) -> Speaker? {
        guard let speaker, speaker != .you, let name = names[speaker] else { return speaker }
        return names.filter { $0.key != .you && $0.value == name }.keys.min()
    }
}

/// A few phrases by one person in one language. Each phrase is translated on its own as it arrives; once the passage is
/// complete it is translated again as a whole, and that version replaces the live one in the history.
@MainActor
struct Passage: Identifiable {
    let id = UUID()
    let start = Date()
    let session: Session
    var phrases: [Phrase] = []
    var polished: String?
    var isComplete = false
    var polishAttempts = 0

    init(session: Session) { self.session = session }

    var file: TranscriptFile? { session.file }
    var target: Locale.Language { session.target }
    var speaker: Speaker? { phrases.first?.speaker }
    var speakerName: String? { speaker.map(session.name) }
    var person: Speaker? { session.person(speaker) }
    var language: Locale.Language { phrases.first?.language ?? target }
    var original: String { phrases.map(\.original).joined(separator: "\n") }
    /// On one line, for the captions. Japanese and Chinese have no spaces between sentences.
    var joinedOriginal: String { phrases.map(\.original).joined(separator: language.separator) }
    var liveTranslation: String { phrases.compactMap(\.translation).joined(separator: target.separator) }
    var translation: String { polished ?? liveTranslation }
    /// The previews of phrases that are still being translated, to show after the translation. Phrases are translated in
    /// order, so these are always the last ones.
    var draft: String {
        polished == nil ? phrases.filter { $0.translation == nil }.compactMap(\.draft).joined(separator: target.separator) : ""
    }
    var needsTranslation: Bool { !language.isSameLanguage(as: target) }
    var isTranslated: Bool { phrases.allSatisfy { $0.translation != nil } }
    var needsPolish: Bool { needsTranslation && isComplete && isTranslated && polished == nil && polishAttempts < 3 }

    func accepts(_ phrase: Phrase) -> Bool {
        !isComplete && phrase.speaker == speaker && phrase.language == language
    }

    /// Long enough to give the translator context, and not in the middle of a sentence unless it runs on.
    var shouldEnd: Bool {
        let length = original.count
        let endsSentence = original.last.map { "。？！?!.؟;".contains($0) } ?? false
        return language.isCompact ? (length >= 80 && endsSentence) || length >= 200 : (length >= 200 && endsSentence) || length >= 500
    }
}
