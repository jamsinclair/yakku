import SwiftUI
import Translation

/// The models for the languages asked about, what they still need, and one button that chooses and downloads them.
struct SetupCard: View {
    let plan: SetupPlan
    let recommendation: Recommendation
    let useTranslator: (TranslationModel) -> Void
    let useRecommended: () -> Void
    let customize: () -> Void

    /// Nil until it is known.
    @State private var missing: [ModelDownload]?
    @State private var hasAppleLanguage = false
    @State private var freeSpace: Int64?
    @State private var license: LicenseRequest?
    @State private var appleRequest: TranslationSession.Configuration?
    @AppStorage(SpeakerLabels.key) private var speakerLabels = true

    var body: some View {
        let needsTranslation = plan.needsTranslation()
        Section(title) {
            ModelRow(title: "Transcription model", model: plan.speech.name, downloads: missing?.filter { !$0.isTranslator && $0 != .speakerLabels })
            if needsTranslation {
                if case .local = plan.translator {
                    ModelRow(title: "Translation model", model: plan.translator.name, downloads: missing?.filter(\.isTranslator))
                } else {
                    LabeledContent("Translation model") {
                        if plan.translator == .apple, isAppleReady { ReadyLabel(plan.translator.name) } else { Text(plan.translator.name) }
                    }
                }
            } else {
                LabeledContent("Translation model", value: "Not needed")
            }
            if speakerLabels {
                ModelRow(title: "Speaker labels", model: "On", downloads: missing?.filter { $0 == .speakerLabels })
            } else {
                LabeledContent("Speaker labels", value: "Off")
            }
            // Downloads are in the rows above. This is for what only macOS or Ollama can solve.
            if isApplied, let check = Readiness.shared.check {
                if let problem = check.speech, !problem.isDownload { ReadinessRow(part: .speech) }
                if needsTranslation, let problem = check.translation, !problem.isDownload { ReadinessRow(part: .translation) }
            }
            VStack(alignment: .leading, spacing: 6) { ForEach(notes, id: \.self) { Text($0) } }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            offer
            HStack {
                Button("Customize…", action: customize)
                Spacer()
                action
            }
        }
        .task(id: Inputs(plan: plan, speakerLabels: speakerLabels, running: running)) {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .sheet(item: $license) { request in LicenseSheet(license: request.license) { start(request.downloads) } }
        .translationTask(appleRequest) { @Sendable session in
            try? await session.prepareTranslation() // Throws when the user says no.
        }
    }

    private struct Inputs: Equatable {
        let plan: SetupPlan
        let speakerLabels: Bool
        let running: Set<ModelDownload>
    }

    private func refresh() async {
        let missing = await plan.missing(speakerLabels: speakerLabels)
        var hasAppleLanguage = false
        if let source = Recommendation.source(for: plan.spoken.language, into: plan.targetLanguage) {
            hasAppleLanguage = await AppleTranslation.availability.status(from: source, to: plan.targetLanguage) == .installed
        }
        // The plan may have changed in the meantime.
        if Task.isCancelled { return }
        (self.missing, self.hasAppleLanguage, freeSpace) = (missing, hasAppleLanguage, Mac.freeSpace)
    }

    // MARK: - Texts

    private var isApplied: Bool { plan.isApplied() }
    /// With several languages, one that works is enough, which only the readiness check looks into.
    private var isAppleReady: Bool {
        hasAppleLanguage || (isApplied && Readiness.shared.check.map { $0.needsTranslation && $0.translation == nil } == true)
    }
    private var isRecommended: Bool {
        plan.speech == recommendation.speech && (plan.translator == recommendation.translator || !plan.needsTranslation())
    }

    private var title: String {
        if isRecommended { return "Recommended for this Mac (\(Mac.memoryText))" }
        return isApplied && missing?.isEmpty == true ? "In use" : "Your choice"
    }

    private var notes: [String] {
        var notes: [String] = []
        let local: LocalModel? = if plan.needsTranslation(), case let .local(model) = plan.translator { model } else { nil }
        if let local, let warning = local.memoryWarning, isRecommended {
            // Otherwise it would not be recommended.
            notes.append("Apple Translation can’t translate between these languages, but \(local.name) can. \(warning)")
        } else if let warning = local?.memoryWarning {
            notes.append(warning)
        }
        let memory = (local?.memoryUse ?? 0) + plan.speech.memoryUse
        notes.append(
            memory == 0
                ? "Uses little memory, which leaves more for your meeting."
                : "Uses about \(memory.formatted(.byteCount(style: .memory))) of memory during captions."
        )
        if let license = local?.license, missing?.contains(where: \.isTranslator) == true { notes.append("\(license.name): \(license.summary)") }
        if needsMoreSpace, let freeSpace {
            notes.append("Not enough free space. The download needs \(space.formatted(.byteCount(style: .file))), and this Mac has \(freeSpace.formatted(.byteCount(style: .file))).")
        }
        let isTranslatorComing = running.contains(where: \.isTranslator)
        let hasSpeech = missing?.allSatisfy { $0.isTranslator || $0.isOptional } == true
        if isApplied, isTranslatorComing, hasSpeech, hasAppleLanguage { notes.append("You can start now. Yakku uses Apple Translation until the download finishes.") }
        return notes
    }

    /// The way to another translator, or back to the recommended models.
    @ViewBuilder
    private var offer: some View {
        if !isRecommended {
            let names = [
                plan.speech == recommendation.speech ? nil : recommendation.speech.name,
                plan.translator == recommendation.translator || !plan.needsTranslation() ? nil : recommendation.translator.name,
            ].compactMap { $0 }.asList
            LabeledContent("Recommended: \(names)") {
                Button("Use", action: useRecommended).accessibilityLabel("Use \(names)")
            }
        } else if plan.needsTranslation(), let alternative = recommendation.alternative {
            LabeledContent {
                Button("Use") { useTranslator(alternative) }.accessibilityLabel("Use \(alternative.name)")
            } label: {
                Text("Instead: \(alternative.name)")
                Text(comparison(with: alternative))
            }
        }
    }

    /// Against the recommended translator.
    private func comparison(with alternative: TranslationModel) -> String {
        guard case let .local(model) = alternative else { return "Uses little memory, but is less accurate." }
        let memory = model.memoryUse.formatted(.byteCount(style: .memory))
        if case let .local(recommended) = recommendation.translator, recommended.memoryUse > model.memoryUse {
            return "Uses less memory, about \(memory), but is less accurate."
        }
        let accurate = "More accurate, but uses about \(memory) of memory."
        return model.memoryWarning.map { "\(accurate) \($0)" } ?? accurate
    }

    // MARK: - Downloading

    private var running: Set<ModelDownload> { Set(Downloads.shared.progress.keys) }
    private var waiting: [ModelDownload] { (missing ?? []).filter { !running.contains($0) } }
    private var space: Int64 { waiting.map(\.bytesLeft).reduce(0, +) + 1_000_000_000 } // As much as FileDownload leaves free.
    private var needsMoreSpace: Bool { !waiting.isEmpty && freeSpace.map { $0 < space } == true }

    @ViewBuilder
    private var action: some View {
        let ours = (missing ?? []).filter(running.contains)
        if !ours.isEmpty, isApplied { Button("Cancel Downloads") { Downloads.shared.cancel(ours) } }
        if !waiting.isEmpty {
            Button(downloadTitle) {
                if let request = waiting.lazy.compactMap(\.license).first {
                    license = LicenseRequest(license: request, downloads: waiting)
                } else {
                    start(waiting)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(needsMoreSpace)
        } else if missing != nil, !isApplied {
            Button("Use These Models") { start([]) }.buttonStyle(.borderedProminent)
        }
    }

    private var downloadTitle: String {
        if waiting.contains(where: { Downloads.shared.errors[$0] != nil }) { return "Try Again" }
        let bytes = waiting.compactMap(\.bytes).reduce(0, +)
        // Voice detection alone would make Apple's model look tiny.
        return bytes < 10_000_000 ? "Download" : "Download \(bytes.formatted(.byteCount(style: .file)))"
    }

    private func start(_ downloads: [ModelDownload]) {
        plan.choose()
        Downloads.shared.start(downloads)
        // macOS keeps Apple's languages, and asks before it downloads them. With several, ReadinessRow lets you choose.
        if plan.translator == .apple, plan.needsTranslation(), !hasAppleLanguage,
           let source = Recommendation.source(for: plan.spoken.language, into: plan.targetLanguage) {
            appleRequest = AppleTranslation.configuration(from: source, into: plan.targetLanguage)
        }
    }
}

/// A model with its size, its progress or a tick.
private struct ModelRow: View {
    let title: String
    let model: String
    /// What it still needs, or nil until that is known.
    let downloads: [ModelDownload]?

    var body: some View {
        LabeledContent {
            if let downloads {
                if downloads.isEmpty {
                    ReadyLabel(model)
                } else if let progress = Downloads.shared.progress(of: downloads) {
                    HStack(spacing: 8) {
                        Text(model)
                        ProgressView(value: progress).frame(width: 70)
                        Text("\(Int(progress * 100))%").monospacedDigit()
                    }
                } else {
                    Text("\(model) · \(size(of: downloads))")
                }
            } else {
                Text(model)
            }
        } label: {
            Text(title)
            if let error = downloads?.lazy.compactMap({ Downloads.shared.errors[$0] }).first { Text(error).foregroundStyle(.red) }
        }
    }

    private func size(of downloads: [ModelDownload]) -> String {
        downloads.contains { $0.bytes == nil }
            ? "managed by macOS" : downloads.compactMap(\.bytes).reduce(0, +).formatted(.byteCount(style: .file))
    }
}

private extension Problem {
    var isDownload: Bool { if case .notDownloaded = self { true } else { false } }
}

private extension ModelDownload {
    var isTranslator: Bool {
        switch self {
        case .local, .localHelper: true
        default: false
        }
    }
}

private extension SpeechModel {
    /// Only what matters beside a translator. The others showed almost nothing.
    var memoryUse: Int64 { self == .cohereFull ? 4 << 30 : 0 }
}
