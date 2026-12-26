import SwiftUI

/// How many languages the speech model hears, with a button that lists them.
struct SupportedLanguagesRow: View {
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere
    @State private var showsList = false

    var body: some View {
        LabeledContent("Supported languages") {
            switch speechModel {
            case .apple: Text("One at a time")
            case .parakeetEnglish: Text("English")
            case .cohere, .cohereFull, .parakeetEuropean:
                Button { showsList.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("\(speechModel.languages.count + speechModel.unidentifiedLanguages.count) languages")
                        Image(systemName: "info.circle").accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Show the languages")
                .popover(isPresented: $showsList, arrowEdge: .bottom) { SupportedLanguagesList(model: speechModel) }
            }
        }
    }
}

struct SupportedLanguagesList: View {
    let model: SpeechModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.name).font(.headline)
            columns(model.languages)
            if !model.unidentifiedLanguages.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Transcription only").font(.headline)
                    Text("Yakku can’t identify these, so translations may be wrong.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                columns(model.unidentifiedLanguages)
            }
        }
        .frame(width: 300, alignment: .leading)
        .padding(16)
    }

    /// Alphabetical from top to bottom, then across.
    private func columns(_ languages: [Locale.Language]) -> some View {
        let names = languages.map(\.name).sorted()
        let height = (names.count + 2) / 3
        return HStack(alignment: .top, spacing: 0) {
            ForEach(0..<3, id: \.self) { column in
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(names.dropFirst(column * height).prefix(height), id: \.self) { Text($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
