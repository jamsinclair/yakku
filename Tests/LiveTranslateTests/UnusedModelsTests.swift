import Foundation
import Testing
@testable import LiveTranslate

/// Uses small files in a temporary folder, never the real models.
final class UnusedModelsTests {
    private let root = URL.temporaryDirectory.appending(path: "UnusedModelsTests-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    private func add(_ path: String, bytes: Int = 10) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appending(path: path).path) }

    private func unused(
        speech: SpeechModel = .cohere, translator: TranslationModel = .apple, downloading: Set<ModelDownload> = []
    ) -> [UnusedModel] {
        UnusedModel.all(in: root, speech: speech, translator: translator, downloading: downloading)
    }

    private let e4B = LocalModel.gemmaE4B.file.lastPathComponent
    private let e4BHelper = LocalModel.gemmaE4B.helper!.destination.lastPathComponent
    private let plamo = LocalModel.plamo2B.file.lastPathComponent
    private let nano = "cohere-transcribe-2.0-nano/q8/vocab.json"
    private let full = "cohere-transcribe-2.0/f16/vocab.json"

    @Test func findsNothingWithoutDownloads() { #expect(unused().isEmpty) }

    @Test func leavesOutWhatIsChosen() throws {
        for path in [nano, full, e4B, plamo] { try add(path) }
        #expect(unused(translator: .local(.gemmaE4B)).map(\.name) == ["Cohere Transcribe 2", "PLaMo 2B"])
        #expect(unused(speech: .cohereFull, translator: .local(.plamo2B)).map(\.name) == ["Cohere Transcribe 2 Nano", "Gemma E4B"])
    }

    @Test func countsEverythingThatBelongsToAModel() throws {
        try add(full, bytes: 100)
        try add("cohere-transcribe-2.0/f16/encoder.mlmodelc/weights/weight.bin", bytes: 1000)
        try add(e4B, bytes: 20)
        try add(e4BHelper, bytes: 3)
        #expect(unused().map(\.bytes) == [1100, 23])
    }

    @Test func leavesOutWhatIsBeingDownloaded() throws {
        for path in [full, "\(plamo).part", e4B, "\(e4BHelper).part"] { try add(path) }
        #expect(unused(downloading: [.cohereFull, .local(.plamo2B), .localHelper(.gemmaE4B)]).isEmpty)
        #expect(unused().count == 3)
    }

    @Test func removesOnlyItsOwnFiles() throws {
        for path in [nano, full, e4B, e4BHelper, "\(plamo).part", "something-else.gguf"] { try add(path) }
        for model in unused() { try model.remove() }
        #expect(unused().isEmpty)
        #expect(exists(nano) && exists("something-else.gguf"))
        #expect(!exists("cohere-transcribe-2.0") && !exists(e4B) && !exists(e4BHelper) && !exists("\(plamo).part"))
    }
}
