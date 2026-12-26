import FluidAudio
import Foundation
import Observation

/// A model that has to be downloaded before it can be used. Only `fetch` downloads, and only after the user agreed.
enum ModelDownload: Hashable, Sendable {
    case cohere, cohereFull, parakeetEnglish, parakeetEuropean
    case apple(language: String)
    case speakerLabels
    case voiceDetection
    case local(LocalModel)
    /// For a model that was downloaded before it had one.
    case localHelper(LocalModel)

    /// Where FluidAudio looks by default. Other apps that use it share this folder.
    private static let sharedFolder = URL.applicationSupportDirectory.appending(path: "FluidAudio/Models")
    private static let unfinishedKey = "unfinishedDownloads"

    /// The speech models that still have to be downloaded, including optional ones.
    static func missing(for settings: SpeechSettings = .current, speakerLabels: Bool = SpeakerLabels.isOn) async -> [ModelDownload] {
        var needed: [ModelDownload] = switch settings.model {
        case .cohere: [.cohere]
        case .cohereFull: [.cohereFull]
        case .apple: [.apple(language: settings.appleLanguage)]
        case .parakeetEnglish: [.parakeetEnglish]
        case .parakeetEuropean: [.parakeetEuropean]
        }
        if speakerLabels { needed.append(.speakerLabels) }
        needed.append(.voiceDetection)
        var missing: [ModelDownload] = []
        for download in needed where await !download.isInstalled { missing.append(download) }
        return missing
    }

    /// What a translator still needs. Its helper comes last, and is still part of the same download.
    @MainActor
    static func missing(for model: LocalModel) -> ModelDownload? {
        if model.missingFiles.isEmpty { return nil }
        let isComing = Downloads.shared.progress[.local(model)] != nil
        return model.isInstalled && !isComing ? .localHelper(model) : .local(model)
    }

    /// For the command-line diagnostics, where there is no window to ask in.
    static func fetchMissing(speakerLabels: Bool = SpeakerLabels.isOn) async throws {
        var downloads = await missing(speakerLabels: speakerLabels)
        if case let .local(model) = TranslationModel.selected, !model.missingFiles.isEmpty {
            if model.license != nil { throw NeedsLicense(model: model) }
            downloads.append(.local(model))
        }
        for download in downloads {
            print("downloading", download.name)
            try await download.fetch { _ in }
        }
    }

    private struct NeedsLicense: LocalizedError {
        let model: LocalModel
        var errorDescription: String? { "\(model.name) has a license to accept first. Download it in the app instead." }
    }

    /// Has to be accepted before `fetch`.
    var license: ModelLicense? { if case let .local(model) = self { model.license } else { nil } }

    var name: String {
        switch self {
        case .cohere: "Cohere Transcribe 2 Nano"
        case .cohereFull: "Cohere Transcribe 2"
        case .parakeetEnglish, .parakeetEuropean: "NVIDIA Parakeet"
        case let .apple(language):
            "Apple’s model for \(languageName(language))"
        case .speakerLabels: "speaker labels"
        case .voiceDetection: "voice detection"
        case let .local(model): model.name
        case let .localHelper(model): "\(model.name) speed-up"
        }
    }

    /// Captions work without it.
    var isOptional: Bool {
        switch self {
        case .speakerLabels, .localHelper: true
        default: false
        }
    }

    /// Leaves out voice detection, which is tiny and means nothing to most people, unless it is all that a start needs.
    static func named(_ downloads: [ModelDownload]) -> [ModelDownload] {
        downloads.filter { $0 != .voiceDetection || !downloads.contains { $0 != .voiceDetection && !$0.isOptional } }
    }

    static func names(of downloads: [ModelDownload]) -> String { named(downloads).map(\.name).asList }

    /// Nil when only macOS knows.
    var bytes: Int64? {
        switch self {
        case .cohere: 510_000_000
        case .cohereFull: 4_260_000_000
        case .parakeetEnglish: 465_000_000
        case .parakeetEuropean: 485_000_000
        case .apple: nil
        case .speakerLabels: 200_000_000
        case .voiceDetection: 1_000_000
        case let .local(model), let .localHelper(model): model.missingFiles.map(\.bytes).reduce(0, +)
        }
    }

    /// The space that the rest of it takes. Zero when only macOS knows.
    var bytesLeft: Int64 {
        switch self {
        case let .local(model), let .localHelper(model): model.missingFiles.map(\.bytesLeft).reduce(0, +)
        default: bytes ?? 0
        }
    }

    var isInstalled: Bool {
        get async {
            switch self {
            case let .apple(language): return await AppleRecognizer.isInstalled(language: language)
            case let .local(model): return model.isInstalled
            case let .localHelper(model): return model.missingFiles.isEmpty
            default: break
            }
            // Files arrive one by one, so an interrupted download can look complete.
            guard !Self.unfinished.contains(key) else { return false }
            switch self {
            case .parakeetEnglish: return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v2), version: .v2)
            case .parakeetEuropean: return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v3), version: .v3)
            case .speakerLabels where !Self.isNemotronCurrent: return false
            default: return files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
            }
        }
    }

    /// Continues where an interrupted download stopped. `progress` goes from 0 to 1.
    func fetch(progress: @escaping @Sendable (Double) -> Void) async throws {
        // FluidAudio keeps the second half for compiling, which only happens on loading.
        let half: ProgressHandler = { progress(min($0.fractionCompleted * 2, 1)) }
        Self.changeUnfinished { $0.insert(key) }
        switch self {
        case .cohere:
            try await ModelHub.download(.cohereTranscribe2NanoCoreml, to: CohereRecognizer.root, progressHandler: half)
        case .cohereFull:
            // "base" leaves out the word timestamps, which are not used.
            try await ModelHub.download(.cohereTranscribe2Coreml, to: CohereRecognizer.root, variant: "base", progressHandler: half)
        case .parakeetEnglish:
            try await ModelHub.download(.parakeetV2, to: Self.sharedFolder, progressHandler: half)
        case .parakeetEuropean:
            try await ModelHub.download(.parakeetV3, to: Self.sharedFolder, progressHandler: half)
        case let .apple(language):
            try await AppleRecognizer.install(language: language, progress: progress)
        case .speakerLabels:
            // Loading it is the only way to have FluidAudio record the version, without which it downloads again.
            try await NemotronSpeakers.load { progress($0.fractionCompleted) }
        case .voiceDetection:
            try await ModelHub.download(.vad, to: Self.sharedFolder, progressHandler: half)
        case let .local(model), let .localHelper(model):
            let files = model.missingFiles
            let total = Double(files.map(\.bytes).reduce(0, +))
            var done = 0.0
            for file in files {
                let before = done
                try await file.run { progress((before + Double($0)) / total) }
                done += Double(file.bytes)
            }
            await LlamaRunner.shared.unload() // So that it loads again with its helper.
        }
        Self.changeUnfinished { $0.remove(key) }
    }

    // MARK: - Files

    private static let nemotronFolder = sharedFolder.appending(path: Repo.nemotron3Diarization.folderName)
    /// FluidAudio replaces files from an earlier version while loading, without asking.
    private static var isNemotronCurrent: Bool {
        let version = try? String(contentsOf: nemotronFolder.appending(path: ModelNames.Nemotron3.weightsVersionFile), encoding: .utf8)
        return version?.trimmingCharacters(in: .whitespacesAndNewlines) == ModelNames.Nemotron3.weightsVersion
    }

    private var files: [URL] {
        switch self {
        case .cohere: CohereRecognizer.files(of: .transcribe2Nano)
        case .cohereFull: CohereRecognizer.files(of: .transcribe2)
        case .speakerLabels:
            [
                "\(NemotronSpeakers.config.hubSubdirectory)/\(NemotronSpeakers.config.modelFileName)/coremldata.bin",
                ModelNames.Nemotron3.silenceEmbeddingFile,
            ].map { Self.nemotronFolder.appending(path: $0) }
        case .voiceDetection:
            [Self.sharedFolder.appending(path: Repo.vad.folderName).appending(path: ModelNames.VAD.sileroVadFile)]
        case .parakeetEnglish, .parakeetEuropean, .apple, .local, .localHelper: []
        }
    }

    private var key: String { "\(self)" }
    private static var unfinished: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: unfinishedKey) ?? [])
    }

    private static let unfinishedLock = NSLock()
    /// Several downloads can start or end at the same moment.
    private static func changeUnfinished(_ change: (inout Set<String>) -> Void) {
        unfinishedLock.withLock {
            var keys = unfinished
            change(&keys)
            UserDefaults.standard.set(keys.sorted(), forKey: unfinishedKey)
        }
    }
}
