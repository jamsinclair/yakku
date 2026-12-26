import FluidAudio
import SwiftUI

/// A downloaded model that is not chosen, including what an interrupted download left behind. Only those in Yakku's own
/// folder, because other apps may need what is in FluidAudio's.
struct UnusedModel: Equatable, Sendable {
    let name: String
    let files: [URL]
    let bytes: Int64

    /// Leaves out what is being downloaded. Files that Yakku does not know are never included.
    static func all(
        in root: URL = CohereRecognizer.root, speech: SpeechModel, translator: TranslationModel, downloading: Set<ModelDownload>
    ) -> [UnusedModel] {
        let speechModels: [(SpeechModel, ModelDownload, CohereAsrConfig.Model)] = [
            (.cohere, .cohere, .transcribe2Nano), (.cohereFull, .cohereFull, .transcribe2),
        ]
        let translators = LocalModel.allCases.filter {
            translator != .local($0) && downloading.isDisjoint(with: [.local($0), .localHelper($0)])
        }
        return speechModels.filter { speech != $0.0 && !downloading.contains($0.1) }.compactMap { model, _, config in
            // The model is in a folder for its precision, inside its own.
            config.repo.folderName.split(separator: "/").first.flatMap {
                UnusedModel(name: model.name, candidates: [root.appending(path: String($0))])
            }
        } + translators.compactMap { model in
            let files = [model.download, model.helper].compactMap { $0?.destination.lastPathComponent }
            return UnusedModel(name: model.name, candidates: files.flatMap { [root.appending(path: $0), root.appending(path: "\($0).part")] })
        }
    }

    /// Nil when none of them exists.
    private init?(name: String, candidates: [URL]) {
        files = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty { return nil }
        self.name = name
        bytes = files.map(Self.size).reduce(0, +)
    }

    /// Not to the Trash, which would not free any space. They can be downloaded again.
    func remove() throws {
        for file in files { try FileManager.default.removeItem(at: file) }
    }

    private static func size(of file: URL) -> Int64 {
        let inside = FileManager.default.enumerator(at: file, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
        return ([file] + inside).map { Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }.reduce(0, +)
    }
}

extension [UnusedModel] {
    var names: String { map(\.name).asList }
    var size: String { map(\.bytes).reduce(0, +).formatted(.byteCount(style: .file)) }
}

/// Offers to remove the models that are not used. Nothing when there are none.
struct UnusedModelsSection: View {
    let models: [UnusedModel]
    /// Looks again, right after some were removed.
    let refresh: () -> Void
    @State private var isAsking = false
    /// What the question is about, which stays the same while it is open.
    @State private var asked: [UnusedModel] = []
    @State private var error: String?

    var body: some View {
        if !models.isEmpty {
            Section("Storage") {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Unused models")
                        if let error {
                            Text(error).font(.callout).foregroundStyle(.red)
                        } else {
                            Text("\(models.size) in \(models.names).").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Remove…") {
                        asked = models
                        isAsking = true
                    }
                }
                .alert("Remove \(asked.names)?", isPresented: $isAsking) {
                    Button("Remove", role: .destructive, action: remove)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(
                        asked.count == 1
                            ? "This frees up \(asked.size). You can download it again later."
                            : "This frees up \(asked.size). You can download them again later."
                    )
                }
            }
        }
    }

    private func remove() {
        do {
            // One may have been chosen in another window since the question was asked.
            let unused = UnusedModel.current.map(\.name)
            for model in asked where unused.contains(model.name) { try model.remove() }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        refresh()
    }
}

extension UnusedModel {
    @MainActor
    static var current: [UnusedModel] {
        all(speech: SpeechSettings.current.model, translator: .selected, downloading: Set(Downloads.shared.progress.keys))
    }
}
