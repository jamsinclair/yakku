import SwiftUI

/// The language to listen for. Only text when the speech model leaves nothing to choose.
struct SpokenLanguagePicker: View {
    /// Explains the choice under the label, where there is room for it.
    var showsNote = false
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere
    /// Nil to detect it.
    @AppStorage(SpokenLanguages.key) private var spokenLanguage: SpokenLanguage?
    @AppStorage(SpeechModel.appleLanguageKey) private var appleLanguage = SpeechModel.defaultAppleLanguage
    @State private var appleLanguages: [String] = []

    var body: some View {
        switch speechModel {
        case .cohere, .cohereFull:
            Picker(selection: $spokenLanguage) {
                Text("Automatic").tag(SpokenLanguage?.none)
                Divider()
                ForEach(SpokenLanguages.choices, id: \.self) { Text($0.language.name).tag(SpokenLanguage?.some($0)) }
            } label: {
                Text("Spoken language")
                if showsNote { SpokenLanguageNote() }
            }
            .help("Spoken language")
        case .apple:
            Picker(selection: $appleLanguage) {
                if !appleLanguages.contains(appleLanguage) { Text(languageName(appleLanguage)).tag(appleLanguage) }
                ForEach(appleLanguages, id: \.self) { Text(languageName($0)) }
            } label: {
                Text("Spoken language")
                if showsNote { SpokenLanguageNote() }
            }
            .help("Spoken language")
            .task {
                appleLanguages = await AppleRecognizer.languages().sorted { languageName($0) < languageName($1) }
            }
        case .parakeetEnglish:
            LabeledContent("Spoken language") { Text("English only") }
        case .parakeetEuropean:
            LabeledContent("Spoken language") { Text("European languages, detected") }
        }
    }
}

/// What choosing the spoken language does. Nothing when there is no choice, or Cohere already has one.
struct SpokenLanguageNote: View {
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere
    @AppStorage(SpokenLanguages.key) private var spokenLanguage: SpokenLanguage?

    var body: some View {
        switch speechModel {
        case .cohere, .cohereFull:
            if spokenLanguage == nil { Text("If you mostly hear one language, choose it to avoid some mistakes.") }
        case .apple: Text("Apple’s model hears one language at a time.")
        case .parakeetEnglish, .parakeetEuropean: EmptyView()
        }
    }
}

/// The language to translate into. Only offers what the translator can make of the spoken language.
struct TargetLanguagePicker: View {
    @AppStorage(TargetLanguage.key) private var targetLanguage = TargetLanguage.standard
    @AppStorage(TranslationModel.key) private var translationModel = TranslationModel.standard
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere
    @AppStorage(SpeechModel.appleLanguageKey) private var appleLanguage = SpeechModel.defaultAppleLanguage
    @AppStorage(SpokenLanguages.key) private var spokenLanguage: SpokenLanguage?
    /// Empty until it is known.
    @State private var unsupported: Set<String> = []

    private struct Inputs: Equatable {
        let translationModel: TranslationModel
        let spokenLanguage: Locale.Language?
    }

    private var inputs: Inputs {
        // The stored properties are only read so that the view follows them.
        _ = (speechModel, appleLanguage, spokenLanguage)
        return Inputs(translationModel: translationModel, spokenLanguage: SpeechSettings.current.spokenLanguage)
    }

    var body: some View {
        Picker("Translate into", selection: $targetLanguage) {
            ForEach(choices, id: \.self) { language in
                Text(languageName(language))
            }
        }
        .help("Translate into")
        .task(id: inputs) {
            let inputs = inputs
            var unsupported: Set<String> = []
            for language in TargetLanguage.choices {
                let target = Locale.Language(identifier: language)
                if await !inputs.translationModel.supports(inputs.spokenLanguage, into: target) { unsupported.insert(language) }
            }
            if !Task.isCancelled { self.unsupported = unsupported }
        }
    }

    /// Keeps the chosen one, so that switching to another model never changes the language by itself.
    private var choices: [String] {
        TargetLanguage.choices
            .filter { !unsupported.contains($0) || $0 == targetLanguage }
            .sorted { languageName($0) < languageName($1) }
    }
}
