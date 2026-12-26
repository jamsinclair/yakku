import SwiftUI
import Translation

/// One line that says what the current choices still need, with a button for it. Nothing when all is well.
struct ReadinessRow: View {
    enum Part { case speech, translation }

    let part: Part
    /// Setup ticks off what is ready.
    var showsReady = false

    var body: some View {
        let check = Readiness.shared.check
        if let problem = part == .speech ? check?.speech : check?.translation {
            ProblemRow(problem: problem, suggestion: check?.suggestion)
        } else if showsReady {
            LabeledContent(part == .speech ? "Transcription" : "Translation") {
                if check != nil { ReadyLabel("Ready") }
            }
        }
    }
}

private struct ProblemRow: View {
    let problem: Problem
    let suggestion: TranslationModel?
    @AppStorage(TranslationModel.key) private var translationModel = TranslationModel.standard
    @State private var request: LicenseRequest?

    var body: some View {
        HStack(spacing: 12) {
            if running.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem.title)
                    if let error {
                        Text(error).font(.callout).foregroundStyle(.red)
                    } else if let detail {
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                action
            } else {
                ProgressView(value: progress) {
                    Text("Downloading \(ModelDownload.names(of: running))… \(Int(progress * 100))%").monospacedDigit()
                }
                Button("Cancel") { Downloads.shared.cancel(running) }
            }
        }
        .sheet(item: $request) { request in
            LicenseSheet(license: request.license) { Downloads.shared.start(request.downloads) }
        }
    }

    @ViewBuilder
    private var action: some View {
        switch problem {
        case .cannotHear: EmptyView()
        case let .notDownloaded(downloads):
            Button(error == nil ? "Download" : "Try Again") {
                if let license = downloads.lazy.compactMap(\.license).first {
                    request = LicenseRequest(license: license, downloads: downloads)
                } else {
                    Downloads.shared.start(downloads)
                }
            }
        case let .noAppleLanguage(sources, target): AppleLanguageButton(sources: sources, target: target)
        case .cannotTranslate:
            // Only chooses it. If it is not downloaded, this line asks next.
            if let suggestion { Button("Use \(suggestion.name)") { translationModel = suggestion } }
        case .ollamaIsClosed:
            if let ollama = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") {
                Button("Open Ollama") { NSWorkspace.shared.open(ollama) }
            } else {
                Link("Get Ollama", destination: URL(string: "https://ollama.com/download")!)
            }
        case .notInOllama: EmptyView()
        }
    }

    /// Warns before a translator that this Mac has little memory for.
    private var detail: String? {
        guard case .cannotTranslate = problem, case let .local(model) = suggestion, let warning = model.memoryWarning else { return problem.detail }
        return [problem.detail, warning].compactMap { $0 }.joined(separator: " ")
    }

    private var downloads: [ModelDownload] { if case let .notDownloaded(downloads) = problem { downloads } else { [] } }
    private var running: [ModelDownload] { downloads.filter { Downloads.shared.progress[$0] != nil } }
    private var error: String? { downloads.lazy.compactMap { Downloads.shared.errors[$0] }.first }

    private var progress: Double { Downloads.shared.progress(of: running) ?? 0 }
}

extension Problem {
    var title: String {
        switch self {
        case let .cannotHear(language):
            "Apple can’t transcribe \(languageName(language)) on this Mac"
        case let .notDownloaded(downloads):
            // The first three would start with a small letter.
            switch ModelDownload.named(downloads) {
            case [.speakerLabels]: "Speaker labels aren’t downloaded"
            case [.voiceDetection]: "Voice detection isn’t downloaded"
            case [.speakerLabels, .voiceDetection]: "Speaker labels and voice detection aren’t downloaded"
            case let named where named.count == 1: "\(named[0].name) isn’t downloaded"
            default: "\(ModelDownload.names(of: downloads)) aren’t downloaded"
            }
        case let .noAppleLanguage(sources, target):
            sources.count == 1
                ? "\(sources[0].name) → \(target.name) isn’t downloaded"
                : "No languages are downloaded for \(target.name)"
        case let .cannotTranslate(model, source?, target): "\(model.name) can’t translate \(source.name) into \(target.name)"
        case let .cannotTranslate(model, nil, target): "\(model.name) can’t translate into \(target.name)"
        case .ollamaIsClosed: "Ollama isn’t running"
        case let .notInOllama(name): "Ollama doesn’t have \(TranslationModel.ollama(name).name)"
        }
    }

    var detail: String? {
        switch self {
        case .cannotHear: return "Choose another transcription model."
        case let .notDownloaded(downloads):
            let known = downloads.compactMap(\.bytes).reduce(0, +)
            // Voice detection alone would make Apple's model look tiny.
            let size = known.formatted(.byteCount(style: .file))
            if downloads.contains(where: { $0.bytes == nil }) {
                return known < 10_000_000 ? "The download is managed by macOS." : "\(size), plus Apple’s model."
            }
            switch downloads {
            case [.speakerLabels]: return "\(size). Captions work without them."
            case _ where downloads.allSatisfy(\.isOptional): return "\(size). Translation works without it, but slower."
            default: return "\(size)."
            }
        case let .noAppleLanguage(sources, _): return sources.count == 1 ? nil : "Choose one you expect to hear."
        case let .cannotTranslate(model, _, _): return model == .apple ? nil : "Yakku uses Apple Translation where it can."
        case .ollamaIsClosed, .notInOllama: return "Yakku uses Apple Translation instead."
        }
    }
}

/// Asks macOS for a language, or lets you choose which. macOS keeps Apple's languages, and asks before it downloads them.
struct AppleLanguageButton: View {
    let sources: [Locale.Language]
    let target: Locale.Language
    @State private var request: TranslationSession.Configuration?

    var body: some View {
        Group {
            if sources.count == 1 {
                Button("Download…") { download(sources[0]) }
            } else {
                Menu("Download…") {
                    ForEach(sources, id: \.self) { source in Button(source.name) { download(source) } }
                }
            }
        }
        .fixedSize()
        .translationTask(request) { @Sendable session in
            try? await session.prepareTranslation() // Throws when the user says no.
        }
    }

    private func download(_ source: Locale.Language) {
        if request == nil {
            request = AppleTranslation.configuration(from: source, into: target)
        } else {
            request?.source = source
            request?.target = target
            request?.invalidate()
        }
    }
}

struct ReadyLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
    }
}

extension View {
    /// Keeps `ReadinessRow` up to date. Goes on the view around it, because a row that shows nothing would not check.
    func checksReadiness() -> some View { modifier(ReadinessChecks()) }
}

private struct ReadinessChecks: ViewModifier {
    // Only read so that the check runs again at once when one changes.
    @AppStorage(SpeechModel.key) private var speechModel = SpeechModel.cohere
    @AppStorage(SpeechModel.appleLanguageKey) private var appleLanguage = SpeechModel.defaultAppleLanguage
    @AppStorage(SpokenLanguages.key) private var spokenLanguage: SpokenLanguage?
    @AppStorage(SpeakerLabels.key) private var speakerLabels = true
    @AppStorage(CaptionMode.key) private var captionMode = CaptionMode.meeting
    @AppStorage(TargetLanguage.key) private var targetLanguage = TargetLanguage.standard
    @AppStorage(TranslationModel.key) private var translationModel = TranslationModel.standard

    func body(content: Content) -> some View {
        _ = (speechModel, appleLanguage, spokenLanguage, speakerLabels, captionMode, targetLanguage, translationModel)
        // Keeps checking, because macOS does not say when a language has arrived, nor Ollama when it opens.
        return content.task(id: Choices.current) {
            while !Task.isCancelled {
                await Readiness.shared.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
