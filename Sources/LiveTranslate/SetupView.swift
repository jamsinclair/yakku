import SwiftUI

/// Asks what the meetings are like, and recommends models for them and for this Mac. Opens by itself the first time,
/// and whenever Start needs a model that has not been downloaded.
struct SetupView: View {
    static let id = "setup"
    private static let shownKey = "hasShownSetup"

    /// Nil until chosen, because the app favours no language.
    @State private var spoken: MeetingLanguage?
    @State private var target = TargetLanguage.suggested()
    /// What was chosen instead of the recommendation.
    @State private var speech: SpeechModel?
    @State private var translator: TranslationModel?
    @State private var recommendation: Recommendation?
    @State private var isCustomizing = false
    @State private var hearsCantonese = false
    @Environment(\.dismissWindow) private var dismissWindow

    // Only read so that the view follows them.
    @AppStorage(SpeechModel.key) private var storedSpeech = SpeechModel.cohere
    @AppStorage(SpeechModel.appleLanguageKey) private var storedAppleLanguage = SpeechModel.defaultAppleLanguage
    @AppStorage(SpokenLanguages.key) private var storedSpoken: SpokenLanguage?
    @AppStorage(TargetLanguage.key) private var storedTarget = TargetLanguage.standard
    @AppStorage(TranslationModel.key) private var storedTranslator = TranslationModel.standard

    /// True once, and only if something is missing.
    static func shouldOpenAtLaunch() async -> Bool {
        guard !UserDefaults.standard.bool(forKey: shownKey) else { return false }
        let canStart = await ReadinessCheck().canStart
        return !canStart || [.denied, .notAsked].contains(AudioPermission.current)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Set Up Yakku").font(.title2.weight(.semibold))
                Text("The models run on this Mac. Nothing downloads until you agree.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding([.horizontal, .top], 20)
            Form {
                if isCustomizing { customChoices } else { questions }
                Section("Permission") { AudioPermissionRow() }
            }
            .formStyle(.grouped)
            .checksReadiness()
            // Scrolls when the screen is too short for all of it. The rest is for the texts around it.
            .frame(maxHeight: SettingsView.availableHeight - 140)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("You can change all of this later in Settings.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismissWindow(id: Self.id) }
                    // Until then, downloading is what to do next.
                    .keyboardShortcut(isReady ? .defaultAction : nil)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .toolbar(removing: .title)
        .background(FloatingWindow())
        .onAppear {
            showStored()
            UserDefaults.standard.set(true, forKey: Self.shownKey)
        }
        .task { hearsCantonese = await AppleRecognizer.languages().contains { $0.hasPrefix("yue") } }
        .task(id: questionsAsked) {
            guard let spoken = questionsAsked.spoken else { return }
            let new = await Recommendation.make(for: spoken, into: Locale.Language(identifier: questionsAsked.target))
            if !Task.isCancelled { recommendation = new }
        }
    }

    @ViewBuilder
    private var questions: some View {
        Section {
            Picker("Spoken language", selection: Binding { spoken } set: { spoken = $0; forgetChoices() }) {
                if spoken == nil { Text("Choose…").tag(MeetingLanguage?.none) }
                Text(MeetingLanguage.several.name).tag(MeetingLanguage?.some(.several))
                Divider()
                ForEach(languages, id: \.self) { Text($0.name).tag(MeetingLanguage?.some($0)) }
            }
            Picker("Translate into", selection: Binding { target } set: { target = $0; forgetChoices() }) {
                ForEach(TargetLanguage.sortedChoices, id: \.self) { Text(languageName($0)).tag($0) }
            }
        } footer: {
            if spoken == nil { Text("Choose the spoken language to see what suits this Mac.") }
        }
        if let plan, let recommendation {
            SetupCard(plan: plan, recommendation: recommendation) { translator = $0 } useRecommended: { forgetChoices() } customize: {
                // The menus show what is stored, so they start from what the card says.
                plan.choose()
                isCustomizing = true
            }
        }
    }

    @ViewBuilder
    private var customChoices: some View {
        Section("Speech") { SpeechRows(isSetup: true, recommended: recommendation?.speech) }
        Section("Translation") {
            TargetLanguagePicker()
            if SpeechSettings.current.needsTranslation(into: TargetLanguage.current) {
                TranslatorRows(isSetup: true, recommended: recommendation?.translator)
            }
            Button("Back to Overview") { showStored() }
        }
    }

    /// Nil until the languages are chosen.
    private var plan: SetupPlan? {
        guard let spoken, let recommendation else { return nil }
        return SetupPlan(
            spoken: spoken, target: target, speech: speech ?? recommendation.speech, translator: translator ?? recommendation.translator
        )
    }

    private var isReady: Bool { Readiness.shared.check?.canStart == true && (isCustomizing || plan?.isApplied() == true) }

    private struct Questions: Equatable {
        let spoken: MeetingLanguage?
        let target: String
    }

    private var questionsAsked: Questions {
        _ = (storedSpeech, storedAppleLanguage, storedSpoken, storedTarget, storedTranslator)
        return isCustomizing ? Questions(spoken: .current(), target: TargetLanguage.stored()) : Questions(spoken: spoken, target: target)
    }

    private var languages: [MeetingLanguage] {
        MeetingLanguage.choices.filter { $0.speechModel != .apple || hearsCantonese || $0 == spoken }
    }

    /// Starts from the settings, unless nobody has chosen anything yet.
    private func showStored() {
        isCustomizing = false
        guard let stored = MeetingLanguage.current() else { return }
        (spoken, target, speech, translator) = (stored, TargetLanguage.stored(), SpeechSettings.current.model, .selected)
    }

    /// Other languages may need other models.
    private func forgetChoices() { (speech, translator) = (nil, nil) }
}

private struct AudioPermissionRow: View {
    @State private var permission = AudioPermission.current

    var body: some View {
        LabeledContent {
            switch permission {
            case .granted: ReadyLabel("Allowed")
            case .denied: Link("Open System Settings", destination: AudioPermission.privacySettings)
            case .notAsked:
                Button("Allow…") {
                    Task {
                        await AudioPermission.request()
                        permission = .current
                    }
                }
            case nil: EmptyView()
            }
        } label: {
            Text("System audio recording")
            Text(explanation)
        }
        .task {
            while !Task.isCancelled {
                permission = .current
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var explanation: String {
        switch permission {
        case .granted, .notAsked: "To hear what you choose to translate. It doesn’t record your screen."
        case .denied: "Turn on Yakku under System Audio Recording Only."
        case nil: "macOS asks the first time you start."
        }
    }
}

/// Keeps the captions from covering this window, but only while the app is active, so it never covers other apps.
struct FloatingWindow: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                NotificationCenter.default.removeObserver(self, name: name, object: nil)
                if window != nil { NotificationCenter.default.addObserver(self, selector: #selector(updateLevel), name: name, object: nil) }
            }
            updateLevel()
        }

        @objc private func updateLevel() { window?.level = NSApp.isActive ? .floating : .normal }
    }

    func makeNSView(context _: Context) -> NSView { Probe() }
    func updateNSView(_: NSView, context _: Context) {}
}
