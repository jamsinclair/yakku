import SwiftUI

struct SpeechModelPicker: View {
    /// Marked in the menu.
    var recommended: SpeechModel?
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere

    var body: some View {
        Picker(selection: $speechModel) {
            choice(.cohere, "Fast and accurate")
            choice(.cohereFull, "More accurate, but slower")
            choice(.apple, "Built into macOS, one language at a time")
            choice(.parakeetEuropean, "Very fast")
            choice(.parakeetEnglish, "Very fast")
        } label: {
            Text("Transcription model")
            Text(speechModel.summary)
        }
    }

    /// Only a button's second line becomes the subtitle of a menu item. The closed picker shows just the name.
    private func choice(_ model: SpeechModel, _ subtitle: String) -> some View {
        Button {} label: {
            Text(model.name)
            Text(model == recommended ? "Recommended. \(subtitle)" : subtitle)
        }
        .tag(model)
    }
}

extension SpeechModel {
    var name: String {
        switch self {
        case .cohere: "Cohere Transcribe 2 Nano"
        case .cohereFull: "Cohere Transcribe 2"
        case .apple: "Apple"
        case .parakeetEnglish: "NVIDIA Parakeet, English"
        case .parakeetEuropean: "NVIDIA Parakeet, European"
        }
    }

    var summary: String {
        switch self {
        case .cohere: "Fast and accurate. 0.5 GB download."
        case .cohereFull: "More accurate than Nano, but captions appear later. Uses about 4 GB of memory."
        case .apple: "Fast and built into macOS. Less accurate than Cohere in Japanese."
        case .parakeetEnglish, .parakeetEuropean: "Very fast. 0.5 GB download."
        }
    }
}

struct SpeakerLabelsToggle: View {
    @AppStorage(SpeakerLabels.key) private var isOn = true

    var body: some View {
        Toggle(isOn: $isOn) {
            Text("Speaker labels")
            Text("Tells up to 8 people apart by voice. Not used for videos.")
        }
    }
}
