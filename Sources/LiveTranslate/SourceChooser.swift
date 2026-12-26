import AVFoundation
import SwiftUI

/// Everything to decide before a start: what the captions are for, what to listen to, and the languages.
struct SourceChooser: View {
    @Bindable var listener: Listener
    let start: () -> Void
    @AppStorage(Microphone.includedKey) private var includesMicrophone = false
    @State private var microphoneWasDenied = false
    @State private var microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)

    var body: some View {
        // The button stays in view when the window is too short for everything, and so does the reason it is disabled.
        ViewThatFits(in: .vertical) {
            VStack(spacing: 20) {
                choices
                problems
                VStack(spacing: 10) {
                    startButton
                    ModelsLine()
                    UpdateLine()
                }
            }
            .padding(.vertical, 16)
            VStack(spacing: 0) {
                ScrollView { choices.padding(.vertical, 8) }
                VStack(spacing: 10) {
                    problems
                    startButton
                    ModelsLine()
                    UpdateLine()
                }
                .padding(.vertical, 10)
            }
        }
        .checksReadiness()
        .task(id: listener.mode) { await checkMicrophoneAccess() }
        .frame(maxWidth: 420)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var choices: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Picker("Captions for", selection: $listener.mode) {
                    ForEach(CaptionMode.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                note(modeNote).multilineTextAlignment(.center)
            }
            rows
        }
    }

    private var rows: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 14) {
            if listener.mode.sourceKey != nil {
                row("Listen to") {
                    SourcePicker(listener: listener).buttonSizing(.flexible)
                    if let sourceNote { note(sourceNote) }
                }
            }
            if listener.mode.microphone != .never {
                row("Microphone") {
                    MicrophonePicker(isRequired: needsMicrophone, wasDenied: $microphoneWasDenied).buttonSizing(.flexible)
                    if needsMicrophone ? [.denied, .restricted].contains(microphoneAccess) : microphoneWasDenied {
                        HStack(spacing: 4) {
                            note("Microphone access is off.")
                            Link("Open System Settings", destination: Microphone.privacySettings).font(.callout)
                        }
                    } else {
                        note(microphoneNote)
                    }
                }
            }
            row("Spoken language") {
                SpokenLanguagePicker().buttonSizing(.flexible)
                SpokenLanguageNote().modifier(NoteStyle())
            }
            row("Translate into") {
                TargetLanguagePicker().buttonSizing(.flexible)
            }
        }
        .labelsHidden()
    }

    /// Shown before Start, rather than after pressing it.
    @ViewBuilder
    private var problems: some View {
        let check = Readiness.shared.check
        let showsTranslation = check?.needsTranslation == true && check?.translation != nil
        if check?.speech != nil || showsTranslation {
            VStack(spacing: 12) {
                ReadinessRow(part: .speech)
                if showsTranslation { ReadinessRow(part: .translation) }
            }
            .padding(12)
            .background(.quaternary, in: .rect(cornerRadius: 10))
        }
    }

    private var startButton: some View {
        Button(action: start) {
            Text("Start Captions").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.extraLarge)
        .keyboardShortcut(.defaultAction)
        // Until the first check is done, the listener checks for itself.
        .disabled(!hasSomethingToHear || Readiness.shared.check?.canStart == false)
    }

    private var needsMicrophone: Bool { listener.mode.microphone == .required }
    private var hasSomethingToHear: Bool { needsMicrophone ? microphoneAccess == .authorized : listener.source != nil }

    /// Asks as soon as the mode needs it, rather than when people have started talking.
    private func checkMicrophoneAccess() async {
        microphoneWasDenied = false
        guard needsMicrophone else { return }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        // It can be changed in System Settings, and macOS does not say when.
        while !Task.isCancelled {
            microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private var modeNote: String {
        switch listener.mode {
        case .meeting: "Calls and online meetings."
        case .inPerson: "A conversation in the room."
        case .video: "Videos, streams and podcasts."
        }
    }

    private var microphoneNote: String {
        if needsMicrophone { return "Yakku transcribes everyone near the microphone." }
        return includesMicrophone
            ? "Yakku transcribes your voice too, even while you’re muted in a meeting. Works best with headphones."
            : "Yakku doesn’t transcribe your voice."
    }

    private var sourceNote: String? {
        switch listener.source {
        case nil: nil
        case .everything: "Everything this Mac plays, including notifications."
        case .app: listener.selectedApp == nil ? "Not using sound yet. Captions begin when it does." : nil
        }
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).modifier(NoteStyle())
    }
}

private struct NoteStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Which models the captions will come from. They are rarely changed, so that happens in Settings.
private struct ModelsLine: View {
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere
    @AppStorage(SpeechModel.appleLanguageKey) private var appleLanguage = SpeechModel.defaultAppleLanguage
    @AppStorage(TargetLanguage.key) private var targetLanguage = TargetLanguage.standard
    @AppStorage(TranslationModel.key) private var translationModel = TranslationModel.standard
    @AppStorage(SettingsTab.key) private var settingsTab = SettingsTab.general
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 6) {
            Text(names)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(names)
                .accessibilityLabel("Models: \(names)")
            Button("Change…") {
                settingsTab = .models
                NSApp.activate()
                openSettings()
            }
            .buttonStyle(.link)
            .fixedSize()
            .accessibilityLabel("Change models…")
        }
        .font(.callout)
    }

    /// Leaves out the translator when everything will already be in the target language.
    private var names: String {
        // Only read so that the view follows it.
        _ = appleLanguage
        let translates = SpeechSettings.current.needsTranslation(into: Locale.Language(identifier: targetLanguage))
        // "Apple" alone would not say what it is, without the label it has in Settings.
        let speech = speechModel == .apple ? "Apple Speech" : speechModel.name
        return translates ? "\(speech) · \(translationModel.name)" : speech
    }
}
