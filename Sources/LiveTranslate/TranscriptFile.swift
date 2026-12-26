import Foundation

/// One listening session on disk: `Original.txt`, written as each phrase is recognised, and the translation in a
/// file named after its language, such as `English.txt`.
/// Both have a paragraph for each passage, under its time and the speaker if known.
/// `Segments.jsonl` has the original again for other programs, with a line and the exact times for each phrase.
/// The original never depends on translation, so it can be translated again later.
@MainActor
final class TranscriptFile {
    static let root = URL.applicationSupportDirectory.appending(path: "Yakku/Transcripts")

    private let folder: URL
    private let target: Locale.Language
    private let clockStart: Double
    private var original: FileHandle?
    private var segments: FileHandle?
    private var lastPassage: Passage.ID?

    /// Nothing is created until there is something to save.
    /// `clockStart` is the same moment as `start`, on the clock that phrases are timed by.
    init(
        appName: String, target: Locale.Language, start: Date = Date(),
        clockStart: Double = CapturedAudio.now, root: URL = TranscriptFile.root
    ) {
        self.target = target
        self.clockStart = clockStart
        let safeName = appName.replacing("/", with: "-").replacing(":", with: "-")
        folder = root.appending(path: "\(Self.format(start, "yyyy-MM-dd HH.mm.ss")) \(safeName)")
    }

    func append(_ phrase: Phrase, to passage: Passage) throws {
        if original == nil {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            original = try create("Original.txt")
            segments = try create("Segments.jsonl")
        }
        let lead = if lastPassage == passage.id {
            passage.language.separator
        } else {
            (lastPassage == nil ? "" : "\n\n") + Self.heading(passage)
        }
        try original?.write(contentsOf: Data((lead + phrase.original).utf8))
        lastPassage = passage.id
        try segments?.write(contentsOf: segment(phrase, in: passage))
    }

    /// Writes everything again, after somebody got another name. Takes all passages of the session.
    func rewrite(_ passages: [Passage]) throws {
        guard original != nil else { return }
        let text = passages.map { passage in
            Self.heading(passage) + passage.phrases.map(\.original).joined(separator: passage.language.separator)
        }
        original = try replace("Original.txt", with: Data(text.joined(separator: "\n\n").utf8))
        segments = try replace("Segments.jsonl", with: passages.reduce(into: Data()) { data, passage in
            for phrase in passage.phrases { try data.append(segment(phrase, in: passage)) }
        })
        if passages.contains(where: { !$0.translation.isEmpty }) { try writeTranslation(passages) }
    }

    /// Moved into place last, so that the old file is still there and still written to if anything fails.
    private func replace(_ name: String, with data: Data) throws -> FileHandle {
        let new = folder.appending(path: ".\(name).new")
        try data.write(to: new)
        let handle = try FileHandle(forWritingTo: new)
        try handle.seekToEnd()
        guard rename(new.path(percentEncoded: false), folder.appending(path: name).path(percentEncoded: false)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return handle
    }

    private func segment(_ phrase: Phrase, in passage: Passage) throws -> Data {
        try Self.encoder.encode(Segment(phrase, speaker: passage.speakerName, since: clockStart)) + Data("\n".utf8)
    }

    private func create(_ name: String) throws -> FileHandle {
        let file = folder.appending(path: name)
        try Data().write(to: file, options: .withoutOverwriting)
        return try FileHandle(forWritingTo: file)
    }

    /// Replaces the whole file, because polishing changes earlier passages.
    func writeTranslation(_ passages: [Passage]) throws {
        guard original != nil else { return }
        let text = passages.filter { !$0.translation.isEmpty }
            .map { Self.heading($0) + $0.translation }
            .joined(separator: "\n\n")
        try Data(text.utf8).write(to: folder.appending(path: "\(target.englishName).txt"), options: .atomic)
    }

    private static let encoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static func heading(_ passage: Passage) -> String {
        "[\(time(passage.start))]\(passage.speakerName.map { " \($0)" } ?? "")\n"
    }

    private static func time(_ date: Date) -> String { format(date, "HH:mm:ss") }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// One phrase in `Segments.jsonl`. Times are in seconds since the session started.
private struct Segment: Encodable {
    let start: Double
    let end: Double
    let speaker: String?
    let language: String
    let text: String

    private enum CodingKeys: CodingKey { case start, end, speaker, language, text }

    init(_ phrase: Phrase, speaker: String?, since clockStart: Double) {
        func elapsed(_ time: Double) -> Double { (max(time - clockStart, 0) * 100).rounded() / 100 }
        start = elapsed(phrase.start)
        end = elapsed(phrase.end)
        self.speaker = speaker
        language = phrase.language.minimalIdentifier
        text = phrase.original
    }

    /// Writes an unknown speaker as null, so that every line has the same fields.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(speaker, forKey: .speaker)
        try container.encode(language, forKey: .language)
        try container.encode(text, forKey: .text)
    }
}
