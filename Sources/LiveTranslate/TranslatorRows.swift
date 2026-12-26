import SwiftUI

/// The choice of translator, and whatever that one still needs.
struct TranslatorRows: View {
    /// Setup ticks off what is ready. Settings only shows what is missing.
    var isSetup = false
    /// Marked in the menu.
    var recommended: TranslationModel?
    @AppStorage(TranslationModel.key) private var model = TranslationModel.standard
    /// Nil when Ollama is not running.
    @State private var ollamaModels: [String]?

    var body: some View {
        Group {
            Picker(selection: $model) {
                choice(.apple)
                ForEach(LocalModel.allCases, id: \.self) { choice(.local($0)) }
                if !ollamaChoices.isEmpty {
                    Section("Ollama") {
                        ForEach(ollamaChoices, id: \.self) { Text(TranslationModel.ollama($0).name).tag(TranslationModel.ollama($0)) }
                    }
                }
            } label: {
                Text("Translation model")
                Text(model.summary)
            }
            ReadinessRow(part: .translation, showsReady: isSetup)
        }
        // These take a lot of memory, so none stays for a translator that is no longer used.
        .onChange(of: model) { Task { await LlamaRunner.shared.unload() } }
        .task {
            while !Task.isCancelled {
                ollamaModels = await Ollama.installedModels()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Only a button's second line becomes the subtitle of a menu item. The closed picker shows just the name.
    private func choice(_ model: TranslationModel) -> some View {
        Button {} label: {
            Text(model.name)
            if model == recommended { Text("Recommended for this Mac") }
        }
        .tag(model)
    }

    /// Includes the chosen one while Ollama is closed.
    private var ollamaChoices: [String] {
        guard case let .ollama(name) = model, ollamaModels?.contains(name) != true else { return ollamaModels ?? [] }
        return [name] + (ollamaModels ?? [])
    }
}

extension TranslationModel {
    var summary: String {
        switch self {
        case .apple: "Built into macOS. Fine for simple sentences, but weaker in meetings."
        case let .local(model): model.summary
        case .ollama: "Runs in Ollama, which has to be open."
        }
    }
}

extension LocalModel {
    var summary: String {
        let summary = switch self {
        case .gemmaE4B: "More accurate than Apple."
        case .gemma12B: "The most accurate, but slower."
        case .plamo2B: "Fast and small. Gemma copes better with misheard words."
        }
        let memory = "Uses about \(memoryUse.formatted(.byteCount(style: .memory))) of memory while translating."
        return [summary, memory, memoryWarning].compactMap { $0 }.joined(separator: " ")
    }
}
