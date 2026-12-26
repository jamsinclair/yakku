import Foundation

/// The models that can be downloaded and run inside the app. Gemma 4 is as Google publishes it for llama.cpp
/// (Apache 2.0), and PLaMo 3 Translate as PFN does, under a license of its own.
enum LocalModel: String, CaseIterable, Sendable {
    // Stored in people's settings, so these must not change.
    case gemmaE4B = "gemma-e4b"
    case gemma12B = "gemma-12b"
    case plamo2B = "plamo-2b"

    var name: String {
        switch self {
        case .gemmaE4B: "Gemma E4B"
        case .gemma12B: "Gemma 12B"
        case .plamo2B: "PLaMo 2B"
        }
    }

    var bytes: Int64 {
        switch self {
        case .gemmaE4B: 5_154_941_280
        case .gemma12B: 6_975_879_296
        case .plamo2B: 1_807_203_040
        }
    }

    /// A small model that guesses the next words, which the model then checks several at a time. The text stays the same.
    /// Google only publishes it in another format, so this is Unsloth's conversion. It has only been tried with E4B.
    var helper: FileDownload? {
        guard self == .gemmaE4B else { return nil }
        let address = URL(string: "https://huggingface.co/unsloth/gemma-4-E4B-it-qat-GGUF/resolve/8c5a9e4fd5482e2be20fe0bf013b4c262a8f4265/MTP/mtp-gemma-4-E4B-it-Q4_0.gguf")!
        return FileDownload(
            source: address, destination: CohereRecognizer.root.appending(path: address.lastPathComponent), bytes: 59_678_016,
            sha256: "423074e537504b4f9ec5eafed5c639fac82c96631626efccacdd3c4039b20605"
        )
    }

    /// A model works without its helper, only slower.
    var missingFiles: [FileDownload] {
        [download, helper].compactMap { $0 }.filter { !FileManager.default.fileExists(atPath: $0.destination.path) }
    }

    /// How much of a prompt is read at once. A cancelled translation has to finish its batch before it makes way, and the
    /// larger model takes four times as long over one. With 32, E4B reads at less than half the speed on an M6.
    var batchSize: Int {
        switch self {
        case .gemmaE4B: 128
        case .gemma12B: 32
        case .plamo2B: 128 // Not measured yet.
        }
    }

    /// Roughly, while translating.
    var memoryUse: Int64 {
        switch self {
        case .gemmaE4B: 5 << 30
        case .gemma12B: 8 << 30
        case .plamo2B: 2 << 30
        }
    }

    var file: URL { CohereRecognizer.root.appending(path: address.lastPathComponent) }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: file.path) }

    var download: FileDownload { FileDownload(source: address, destination: file, bytes: bytes, sha256: sha256) }

    /// Fixed to one version, so that the size and hash stay right.
    private var address: URL {
        switch self {
        case .gemmaE4B:
            URL(string: "https://huggingface.co/google/gemma-4-E4B-it-qat-q4_0-gguf/resolve/4b4a2c1d584be7264f87aac328a1bc739ce81b6c/gemma-4-E4B_q4_0-it.gguf")!
        case .gemma12B:
            URL(string: "https://huggingface.co/google/gemma-4-12B-it-qat-q4_0-gguf/resolve/29d097773436b69ff9feafd636ab4cf873786537/gemma-4-12b-it-qat-q4_0.gguf")!
        case .plamo2B:
            URL(string: "https://huggingface.co/pfnet/plamo-3-translate-2b-GGUF/resolve/784723518cc5a92bdca184a79b4b9934c9543b2d/plamo-3-translate-2b-Q4_K_M.gguf")!
        }
    }

    private var sha256: String {
        switch self {
        case .gemmaE4B: "676c35070db6dbe52f93e9c864ee0fba4eddea94b9c875d9cb10daff453fbaee"
        case .gemma12B: "93567e57a8fe10b23569b9d9ec38cd005deedf71e29477c421a4b83f418a538b"
        case .plamo2B: "1ffd9073afcc70e35ccc942428aa2b73d7aa2b9ea779bf504b775369e0276c13"
        }
    }

    /// Shown and accepted before the download. Nil when nothing needs accepting.
    var license: ModelLicense? {
        switch self {
        case .gemmaE4B, .gemma12B: nil
        case .plamo2B: .plamo
        }
    }

    /// `source` is nil when the spoken language is detected.
    func supports(_ source: Locale.Language?, into target: Locale.Language) -> Bool {
        switch self {
        case .gemmaE4B, .gemma12B: true // Tried with every language in `TargetLanguage`.
        case .plamo2B: PLaMo.supports(source, into: target)
        }
    }

    // MARK: - Prompt

    /// Markers that end a translation, where the model file does not already say so.
    var stopMarkers: [String] {
        switch self {
        case .gemmaE4B, .gemma12B: []
        case .plamo2B: PLaMo.stopMarkers
        }
    }

    /// Throws when the model does not know a language.
    func prompt(
        for original: String, from language: Locale.Language, into target: Locale.Language,
        context: [Translator.Pair], style: Translator.Style
    ) throws -> [PromptPiece] {
        switch self {
        case .gemmaE4B, .gemma12B:
            GemmaPrompt.pieces(
                instructions: style.instructions(from: language.englishName, into: target.englishName),
                context: context, message: original, skipsThinking: self == .gemma12B
            )
        case .plamo2B: try PLaMo.prompt(for: original, from: language, into: target, context: context)
        }
    }
}

struct PromptPiece: Equatable {
    let text: String
    /// Speech is not, so that nothing said can pass for one of the model's markers.
    let isMarkup: Bool
}
