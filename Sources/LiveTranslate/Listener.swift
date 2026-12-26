import CoreAudio
import Foundation
import Observation

/// Runs the whole chain: audio, phrases, original text, translation.
@MainActor
@Observable
final class Listener {
    private(set) var apps: [AudioApp] = []
    /// From a start until the session ends, also while paused.
    private(set) var isListening = false
    /// Nothing is captured, but the session can go on. This is also how it is left at the end of a meeting: it only
    /// ends when new captions start.
    private(set) var isPaused = false
    /// Loading, or waiting for the app for the first time. There is nothing to pause yet, so it can only be cancelled.
    var isStarting: Bool { isListening && !hasOpenedAudio }
    private var hasOpenedAudio = false
    var savesTranscript: Bool { session.file != nil }
    /// The settings have changed since a paused session started, which only matters for new captions.
    private(set) var hasNewSettings = false
    private var settings: SessionSettings?
    /// Shown while the models load.
    private(set) var status: String?
    /// True once the app has been playing for a few seconds, or the microphone has been on for longer, and we have still
    /// only received silence.
    private(set) var hearsNothing = false
    private(set) var errorMessage: String?
    /// Why Apple Translation is standing in for the chosen translator.
    private(set) var translatorProblem: String?
    @ObservationIgnored private var lastTranslatorProblem: String?
    /// Somebody spoke a language that Apple Translation has not downloaded. The caption window offers it.
    private(set) var missingLanguage: AppleTranslation.NotInstalled?
    @ObservationIgnored private var dismissedLanguages: [AppleTranslation.NotInstalled] = []
    /// Nil when the microphone is not included.
    private(set) var microphoneState: Microphone.State?
    /// Why the chosen microphone is not in use, until dismissed.
    private(set) var microphoneProblem: String?
    /// Another input than before the pause, shown for a few seconds because nobody chose it.
    private(set) var replacementInput: String?
    @ObservationIgnored private var inputBeforePause: InputBeforePause?
    @ObservationIgnored private var replacementInputTask: Task<Void, Never>?
    /// Set when it could not start because a model has not been downloaded. The caption window then opens setup.
    var needsSetup = false

    /// Everything since the app opened. Hidden passages stay, because their translations may still be on the way, and
    /// each translation file is written again from all of its passages.
    private(set) var passages: [Passage] = [] { didSet { updateIsEmpty(); updateSpeakers() } }
    /// What the window shows: the passages since captions were last started.
    var captions: [Passage] { passages.filter { $0.session === session } }
    /// Whether there is nothing to read. Stored, so that the toolbar is not made again for every new word: a menu that
    /// is open at the time would lose what is being chosen.
    private(set) var isEmpty = true
    /// Who can be named in the window. Stored for the same reason.
    private(set) var speakers: [Speaker] = []
    /// True after the session has ended, until the last words have been recognised.
    private(set) var isFinishing = false
    /// The phrase being spoken right now. Both parts change until it finishes.
    private(set) var previewOriginal = "" { didSet { updateIsEmpty() } }
    private(set) var previewTranslation = ""
    private(set) var previewLanguage = Locale.Language.english
    var previewNeedsTranslation: Bool { !previewLanguage.isSameLanguage(as: target) }
    private(set) var session = Session(file: nil, target: TargetLanguage.current) { didSet { updateIsEmpty(); updateSpeakers() } }
    private var target: Locale.Language { session.target }
    /// What goes between two sentences of the translation.
    var targetSeparator: String { target.separator }

    /// Asks what to listen to even though there are captions to read. Without any, the caption window always asks.
    private(set) var isChoosingSource = false
    /// What the paused session listens to, while something else may be chosen for the next one.
    @ObservationIgnored private var pausedChoice: (mode: CaptionMode, source: AudioSource?)?
    /// What the captions are for, or what the next ones will be for. Does not change while something is heard.
    var mode = CaptionMode.current {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: CaptionMode.key) }
    }
    private var sources = Dictionary(uniqueKeysWithValues: CaptionMode.allCases.compactMap { mode in
        mode.savedSource.map { (mode, $0) }
    })
    /// What it is listening to, or what is selected to listen to next. Each mode has its own.
    /// Does not change while something is heard.
    var source: AudioSource? {
        get { sources[mode] }
        set {
            guard let key = mode.sourceKey else { return }
            sources[mode] = newValue
            UserDefaults.standard.set(newValue?.rawValue, forKey: key)
        }
    }

    /// Nil when listening to everything, or when the app has not used sound yet.
    var selectedApp: AudioApp? {
        guard case let .app(id) = source else { return nil }
        return apps.first { $0.id == id }
    }

    var sourceName: String? {
        if mode == .inPerson { return mode.name }
        return switch source {
        case .everything: AudioSource.everythingName
        case let .app(id): selectedApp?.name ?? AudioApp.name(of: id)
        case nil: nil
        }
    }

    static let savesTranscriptsKey = "savesTranscripts"
    private static let ownNameKey = "ownName"

    private let translator = Translator()
    private var recognizer: (any SpeechRecognizer)?
    private var recognizerSettings: SpeechSettings?
    /// The one the recognizer last heard. The end of a session can still be waiting when the next begins.
    private weak var recognizedSession: Session?
    private var tap: AppAudioTap?
    private var microphone: Microphone?
    /// Keeps the display on. A video or a call does that by itself, but nothing else does for people in a room.
    @ObservationIgnored private var wakefulness: (any NSObjectProtocol)?
    private var microphoneTask: Task<Void, Never>?
    private var microphoneStateTask: Task<Void, Never>?
    private var listenTask: Task<Void, Never>?
    /// A stopped session that is still working through its last words.
    private var finishingTask: Task<Void, Never>?
    private var silentSince: Date?
    /// Whether the app's sound has arrived since the last check. Silence counts too.
    private var receivedAudio = false
    private var lastSpeech = Date()

    private var finishedSpeech: [(speech: SpeechSource.Speech, session: Session)] = []
    private var previewAudio: [Float]?
    private var isRecognizing = false

    private var isTranslatingLive = false
    private var backgroundTranslation: Task<Void, Never>?
    private var previewIsStale = false

    init() {
        UserDefaults.standard.register(defaults: [Self.savesTranscriptsKey: true])
        refreshApps()
        Task { [weak self] in
            while let self {
                refreshApps()
                checkForNewSettings()
                endPassageAfterSilence()
                translateNext() // Polishing may have been waiting for a pause.
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Asked every time, so that nobody listens to something by accident.
    func chooseSource() {
        guard isPaused || !isListening else { return }
        if isPaused, !isChoosingSource { pausedChoice = (mode, source) }
        isChoosingSource = true
    }

    /// Goes back to the captions, which can still be resumed if they were paused.
    func cancelChoosing() {
        isChoosingSource = false
        guard let choice = pausedChoice else { return }
        pausedChoice = nil
        mode = choice.mode
        source = choice.source
        checkForNewSettings()
    }

    private func checkForNewSettings() {
        // What is being chosen for other captions says nothing about these.
        guard !isChoosingSource else { return }
        let hasNew = isPaused && settings != .current
        if hasNew != hasNewSettings { hasNewSettings = hasNew }
    }

    /// Listens to the selected source, in an empty window. The source and languages stay as they are now until the next
    /// start, and the microphone until a pause. Ends a paused session.
    func start() {
        guard isPaused || !isListening, let name = sourceName else { return }
        if isPaused { stop() }
        isChoosingSource = false
        pausedChoice = nil
        inputBeforePause = nil
        hasOpenedAudio = false
        settings = .current
        errorMessage = nil
        report(translatorProblem: nil)
        missingLanguage = nil
        dismissedLanguages = []
        endPassage()
        clearPreview()
        isFinishing = false
        isListening = true
        let target = TargetLanguage.current
        let isSaved = UserDefaults.standard.bool(forKey: Self.savesTranscriptsKey)
        let session = Session(
            file: isSaved ? TranscriptFile(appName: name, target: target) : nil, target: target,
            ownName: UserDefaults.standard.string(forKey: Self.ownNameKey)
        )
        self.session = session
        listenTask = Task { [weak self] in
            await self?.listen(to: name, in: session)
        }
    }

    /// Lets go of the app's sound and the microphone. The words being spoken are still recognised.
    func pause() {
        guard isListening, !isPaused, !isStarting else { return }
        isPaused = true
        status = nil
        if let input = microphoneState?.input {
            inputBeforePause = InputBeforePause(input: input, chosen: InputDevice.storedUID)
        }
        closeAudio()
        checkForNewSettings()
    }

    /// Goes on in the same window and transcript, with the same speakers.
    func resume() {
        guard isPaused else { return }
        cancelChoosing()
        errorMessage = nil
        isPaused = false
        checkForNewSettings()
    }

    func cancelStart() {
        if isStarting { stop() }
    }

    /// For when the caption window closes or is hidden, so that nothing is ever heard unseen. A start that is still
    /// waiting would otherwise begin later, with nothing to show for it.
    func stopHearing() {
        if isStarting { cancelStart() } else { pause() }
    }

    /// Ends the session. The words being spoken are still recognised and saved.
    private func stop() {
        if isPaused || tap != nil || (mode == .inPerson && microphone != nil) {
            // Without audio the task ends, once everything captured so far has been through.
            isFinishing = true
            finishingTask = listenTask
        } else {
            listenTask?.cancel()
            clearPreview()
            endPassage()
        }
        listenTask = nil
        closeAudio()
        isListening = false
        isPaused = false
        status = nil
    }

    private func closeAudio() {
        tap?.stop()
        tap = nil
        microphoneTask = nil
        microphoneStateTask?.cancel()
        microphoneStateTask = nil
        microphoneState = nil
        microphoneProblem = nil
        replacementInputTask?.cancel()
        replacementInput = nil
        microphone?.stop()
        microphone = nil
        wakefulness.map(ProcessInfo.processInfo.endActivity)
        wakefulness = nil
        hearsNothing = false
        silentSince = nil
        previewAudio = nil
    }

    /// Loads its model before the first phrase needs it.
    private func warmUpTranslator(_ settings: SpeechSettings) {
        guard settings.needsTranslation(into: target) else { return }
        let translator = translator
        let target = target
        let language = settings.spokenLanguage ?? .english
        Task { _ = try? await translator.translate("Hello", from: language, into: target, context: [], style: .live) }
    }

    private func updateIsEmpty() {
        let isEmpty = previewOriginal.isEmpty && !passages.contains { $0.session === session }
        if isEmpty != self.isEmpty { self.isEmpty = isEmpty }
    }

    private func updateSpeakers() {
        let current = Set(captions.compactMap(\.speaker)).sorted()
        if current != speakers { speakers = current }
    }

    /// In every caption and in the saved transcript, also for what was said before. Voices are numbered again in the next
    /// session, but you stay the same person.
    func rename(_ speaker: Speaker, to name: String) {
        guard session.rename(speaker, to: name) else { return }
        if speaker == .you {
            let name = session.name(of: .you)
            UserDefaults.standard.set(name == speaker.name ? nil : name, forKey: Self.ownNameKey)
        }
        if let file = session.file { save { try file.rewrite(captions) } }
    }

    func dismissError() { errorMessage = nil }
    func dismissTranslatorProblem() { translatorProblem = nil }

    /// Stays away until the next start.
    func dismissMissingLanguage() {
        if let missingLanguage { dismissedLanguages.append(missingLanguage) }
        missingLanguage = nil
    }

    /// Goes back to what could not be translated.
    func missingLanguageArrived() {
        missingLanguage = nil
        for index in passages.indices where passages[index].polished == nil { passages[index].polishAttempts = 0 }
        translateNext()
    }

    func dismissMicrophoneProblem() { microphoneProblem = nil }

    // MARK: - Audio

    private func listen(to name: String, in session: Session) async {
        let previous = finishingTask
        do {
            status = "Loading speech model…"
            let settings = SpeechSettings.current
            // Downloads only happen in setup or Settings, where the user is asked first.
            let canStart = await ReadinessCheck().canStart
            // Optional, so captions do not wait for them.
            let hasSpeakerLabels = await ModelDownload.speakerLabels.isInstalled
            try Task.checkCancellation()
            guard canStart else {
                stop()
                needsSetup = true
                return
            }
            warmUpTranslator(settings)
            if recognizer == nil || recognizerSettings != settings { try await loadRecognizer(settings, after: previous) }
            let speakers = SpeakerLabels.isOn && hasSpeakerLabels ? try await SpeakerTracker() : nil
            let speech = try await SpeechSource(splitter: PhraseSplitter(), speakers: speakers)
            var ownVoice: OwnVoice?
            repeat {
                // In person, everyone comes through the microphone, so there is no voice to tell from an app's.
                // Asked again after a pause, when it can be changed.
                let includesOwnVoice = mode.microphone == .optional && UserDefaults.standard.bool(forKey: Microphone.includedKey)
                if includesOwnVoice, ownVoice == nil { ownVoice = try await OwnVoice() }
                guard let audio = try await openAudio(of: name, in: session) else { continue }
                if includesOwnVoice, let ownVoice { startMicrophone(through: ownVoice, in: session) }
                let microphoneTask = microphoneTask
                for await audio in audio { try await receive(audio, through: speech, ownVoice: ownVoice, in: session) }
                // Only a pause or the end of the session ends the audio.
                await microphoneTask?.value
            } while try await resumes(speech, ownVoice: ownVoice, in: session)
            await finish(speech, ownVoice: ownVoice, in: session)
            await waitForRecognition()
            finished(session)
        } catch {
            guard !Task.isCancelled else { return }
            if session === self.session, isListening { stop() }
            finished(session)
            errorMessage = error.localizedDescription
        }
    }

    private func isHearing(_ session: Session) -> Bool { session === self.session && isListening && !isPaused }

    /// Nil when it was paused before there was anything to hear, or could not be resumed, which leaves it paused.
    private func openAudio(of name: String, in session: Session) async throws -> AsyncStream<CapturedAudio>? {
        do {
            guard isHearing(session) else { return nil }
            guard let audio = mode == .inPerson ? try hearRoom() : try await hearApp(name, in: session) else { return nil }
            status = nil
            hasOpenedAudio = true
            return audio
        } catch {
            guard !Task.isCancelled, isHearing(session), !isStarting else { throw error }
            pause()
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func hearApp(_ name: String, in session: Session) async throws -> AsyncStream<CapturedAudio>? {
        // An app only shows up once it has used sound, so you can press Start before the meeting begins.
        while source != .everything, selectedApp == nil {
            status = "Waiting for \(name) to play sound…"
            try await Task.sleep(for: .milliseconds(500))
            guard isHearing(session) else { return nil }
        }
        try Task.checkCancellation()
        let tap = try AppAudioTap(processes: source == .everything ? nil : selectedApp?.processes ?? [])
        self.tap = tap
        return tap.audio
    }

    private func hearRoom() throws -> AsyncStream<CapturedAudio> {
        try Task.checkCancellation()
        let microphone = try openMicrophone(isOnlySource: true)
        wakefulness = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Captions of people in the room"
        )
        return microphone.audio
    }

    /// Waits while paused. False once the session has ended.
    private func resumes(_ speech: SpeechSource, ownVoice: OwnVoice?, in session: Session) async throws -> Bool {
        guard session === self.session, isListening else { return false }
        for event in try await speech.rest() { handle(event, in: session) }
        if let ownVoice { finishedSpeech += try await ownVoice.rest().map { ($0, session) } }
        recognizeNext()
        var isSettled = false
        while session === self.session, isPaused {
            if !isSettled, finishedSpeech.isEmpty, !isRecognizing {
                isSettled = true
                clearPreview()
                endPassage()
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        return session === self.session && isListening
    }

    /// Takes what was cut off by the end of the session.
    private func finish(_ speech: SpeechSource, ownVoice: OwnVoice?, in session: Session) async {
        finishedSpeech += await speech.finish().map { ($0, session) }
        if let voice = await ownVoice?.finish() { finishedSpeech.append((voice, session)) }
        recognizeNext()
    }

    private func waitForRecognition() async {
        while recognizer != nil, isRecognizing || !finishedSpeech.isEmpty, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Does nothing if another session has begun.
    private func finished(_ session: Session) {
        guard session === self.session, !isListening else { return }
        isFinishing = false
        clearPreview()
        endPassage()
    }

    /// The last words of the `previous` session need the model they were spoken for.
    private func loadRecognizer(_ settings: SpeechSettings, after previous: Task<Void, Never>? = nil) async throws {
        await previous?.value
        await waitForRecognition()
        try Task.checkCancellation()
        recognizer = nil // Frees the old model first.
        recognizerSettings = settings
        let loaded = try await settings.load()
        // The settings may have changed, and another model started loading, in the meantime.
        if recognizerSettings == settings { recognizer = loaded }
        try Task.checkCancellation()
    }

    /// Captions of other people matter most, so they carry on if the microphone cannot be used.
    private func startMicrophone(through ownVoice: OwnVoice, in session: Session) {
        do {
            let microphone = try openMicrophone(isOnlySource: false)
            microphoneTask = Task { [weak self] in
                do {
                    for await audio in microphone.audio { try await self?.receiveOwnVoice(audio, through: ownVoice, in: session) }
                } catch {
                    if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
                }
            }
        } catch {
            microphoneChanged(to: Microphone.State(notAllowed: error.localizedDescription))
        }
    }

    private func openMicrophone(isOnlySource: Bool) throws -> Microphone {
        let microphone = try Microphone(isOnlySource: isOnlySource)
        self.microphone = microphone
        microphoneStateTask = Task { [weak self] in
            for await state in microphone.states where !Task.isCancelled { self?.microphoneChanged(to: state) }
        }
        return microphone
    }

    private func microphoneChanged(to state: Microphone.State) {
        // Only when it changes, so that a dismissed one stays away.
        if state.problem != microphoneState?.problem { microphoneProblem = state.problem }
        microphoneState = state
        guard state.input != nil, let before = inputBeforePause else { return }
        inputBeforePause = nil
        guard let replacement = before.replacement(in: state, chosen: InputDevice.storedUID) else { return }
        replacementInput = replacement
        replacementInputTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.replacementInput = nil }
        }
    }

    /// Runs a recording through everything except the audio capture, at the speed it would arrive live.
    func replay(_ samples: [Float], microphone: [Float] = [], savingTo folder: URL) async throws {
        isListening = true
        let session = Session(file: TranscriptFile(appName: "Replay", target: target, clockStart: 0, root: folder), target: target)
        self.session = session
        try await loadRecognizer(.current)
        let source = try await SpeechSource(splitter: PhraseSplitter(), speakers: SpeakerLabels.isOn ? SpeakerTracker() : nil)
        let ownVoice = microphone.isEmpty ? nil : try await OwnVoice()
        let clock = ContinuousClock()
        let start = clock.now
        for offset in stride(from: 0, to: samples.count, by: 1_600) {
            try await clock.sleep(until: start + .milliseconds(offset / 16))
            let range = offset..<min(offset + 1_600, samples.count)
            let end = Double(range.upperBound) / AppAudioTap.sampleRate
            try await receive(CapturedAudio(samples: Array(samples[range]), end: end), through: source, ownVoice: ownVoice, in: session)
            if let ownVoice, range.upperBound <= microphone.count {
                try await receiveOwnVoice(CapturedAudio(samples: Array(microphone[range]), end: end), through: ownVoice, in: session)
            }
        }
        await finish(source, ownVoice: ownVoice, in: session)
        await waitForRecognition()
        endPassage()
        while isTranslatingLive || backgroundTranslation != nil || passages.contains(where: \.needsPolish) { try await clock.sleep(for: .milliseconds(100)) }
        isListening = false
    }

    private func receive(
        _ audio: CapturedAudio, through source: SpeechSource, ownVoice: OwnVoice?, in session: Session
    ) async throws {
        if session === self.session, isListening {
            receivedAudio = true
            checkForSilence(audio.samples)
        }
        await ownVoice?.echo.played(audio)
        for event in try await source.add(audio) { handle(event, in: session) }
    }

    private func receiveOwnVoice(_ audio: CapturedAudio, through ownVoice: OwnVoice, in session: Session) async throws {
        for phrase in try await ownVoice.add(audio) {
            finishedSpeech.append((phrase, session))
            recognizeNext()
        }
    }

    private func refreshApps() {
        // Only when something changed, so an open menu is not rebuilt every second.
        let current = AudioApp.all()
        if current != apps { apps = current }
        if mode == .inPerson {
            guard isListening else { return }
            // Longer than for an app, because some microphones send silence until somebody speaks.
            let isSilent = silentSince.map { $0.timeIntervalSinceNow < -10 } == true
            // Without an input there is already a warning.
            hearsNothing = isSilent && microphoneState?.input != nil
            return
        }
        guard let tap else { return }
        let isSilent = silentSince.map { $0.timeIntervalSinceNow < -4 } == true
        if source == .everything {
            // Some app often holds the output open without a sound, so silence alone does not mean a problem.
            hearsNothing = isSilent && AudioPermission.current != .granted && apps.contains(where: \.isPlaying)
            return
        }
        do {
            // An app that has quit keeps an empty tap, so listening resumes when it plays again.
            try tap.update(processes: selectedApp?.processes ?? [])
        } catch {
            errorMessage = error.localizedDescription
        }
        // A tap that has stopped sends nothing at all, not even silence.
        if selectedApp?.isPlaying == true, !receivedAudio, silentSince == nil { silentSince = Date() }
        receivedAudio = false
        // Without permission macOS sends silence instead of an error.
        hearsNothing = selectedApp?.isPlaying == true && isSilent
    }

    private func checkForSilence(_ samples: [Float]) {
        if samples.contains(where: { $0 != 0 }) {
            silentSince = nil
            // Only when it changes, because this runs many times a second and the window depends on it.
            if hearsNothing { hearsNothing = false }
        } else if silentSince == nil {
            silentSince = Date()
        }
    }

    private func handle(_ event: SpeechSource.Event, in session: Session) {
        lastSpeech = Date()
        switch event {
        case let .speaking(audio):
            if session === self.session, isListening { previewAudio = audio }
        case let .finished(speech):
            finishedSpeech += speech.map { ($0, session) }
            guard session === self.session else { break }
            previewAudio = nil
            // The preview mixes several people, so it cannot stand in for any one of them.
            if speech.count > 1 { clearPreview() }
        }
        recognizeNext()
    }

    // MARK: - Recognition

    /// Finished phrases go first. Previews only run when nothing else is waiting, and only the newest counts.
    private func recognizeNext() {
        guard !isRecognizing, let recognizer else { return }
        let audio: [Float]
        let finished = finishedSpeech.isEmpty ? nil : finishedSpeech.removeFirst()
        let session = finished?.session ?? session
        if let finished {
            audio = finished.speech.audio
        } else if let previewAudio {
            audio = previewAudio
            self.previewAudio = nil
        } else {
            return
        }
        isRecognizing = true
        Task {
            if session !== recognizedSession {
                recognizedSession = session
                await recognizer.beginSession()
            }
            do {
                let result = try await recognizer.transcribe(audio, isPreview: finished == nil)
                if let finished {
                    add(result, from: finished.speech, in: session)
                } else if finishedSpeech.isEmpty, isListening, session === self.session, !result.text.isEmpty {
                    previewOriginal = result.text
                    previewLanguage = result.language
                    previewIsStale = previewNeedsTranslation
                    if !previewNeedsTranslation { previewTranslation = result.text }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isRecognizing = false
            recognizeNext()
            translateNext()
        }
    }

    private func add(_ result: Recognized, from speech: SpeechSource.Speech, in session: Session) {
        let speaker = speech.speaker
        let hasPreview = speaker != .you && session === self.session
        // The preview is only ever of the app, so it stays when you talk over it.
        let draft = hasPreview && !previewTranslation.isEmpty ? previewTranslation : nil
        if hasPreview { clearPreview() }
        guard !result.text.isEmpty else { return }
        let phrase = Phrase(
            original: result.text, language: result.language, target: session.target, speaker: speaker,
            start: speech.start, end: speech.end, draft: draft
        )
        // Not always the last passage: the next session may have begun.
        var index = passages.lastIndex { $0.session === session } ?? passages.endIndex
        if index == passages.endIndex || !passages[index].accepts(phrase) {
            endPassage()
            index = passages.endIndex
            passages.append(Passage(session: session))
        }
        passages[index].phrases.append(phrase)
        save { try passages[index].file?.append(phrase, to: passages[index]) }
        if !passages[index].needsTranslation { saveTranslation(for: index) }
        if passages[index].shouldEnd { endPassage() }
    }

    private func clearPreview() {
        previewOriginal = ""
        previewTranslation = ""
        previewIsStale = false
    }

    private func endPassage() {
        let open = passages.indices.filter { !passages[$0].isComplete }
        guard !open.isEmpty else { return }
        for index in open { passages[index].isComplete = true }
        translateNext()
    }

    private func endPassageAfterSilence() {
        if lastSpeech.timeIntervalSinceNow < -4, finishedSpeech.isEmpty, !isRecognizing { endPassage() }
    }

    // MARK: - Saving

    private func saveTranslation(for index: Int) {
        guard let file = passages[index].file else { return }
        save { try file.writeTranslation(passages.filter { $0.file === file }) }
    }

    private func save(_ write: () throws -> Void) {
        do { try write() } catch { errorMessage = "Couldn’t save the transcript: \(error.localizedDescription)" }
    }

    // MARK: - Translation

    private func translate(
        _ original: String, from language: Locale.Language, into target: Locale.Language, context: [Translator.Pair],
        style: Translator.Style, partial: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> String {
        let result = try await translator.translate(
            original, from: language, into: target, context: context, style: style, partial: partial
        )
        report(translatorProblem: result.problem)
        return result.text
    }

    /// Only when it changes, so that it stays away once dismissed.
    private func report(translatorProblem problem: String?) {
        guard problem != lastTranslatorProblem else { return }
        lastTranslatorProblem = problem
        translatorProblem = problem
    }

    /// Live phrases interrupt everything else. Previews come next, and polishing the history fills the gaps.
    private func translateNext() {
        guard !isTranslatingLive else { return }
        if let (passage, phrase) = nextUntranslatedPhrase() {
            backgroundTranslation?.cancel()
            isTranslatingLive = true
            let original = passages[passage].phrases[phrase].original
            let language = passages[passage].phrases[phrase].language
            let target = passages[passage].target
            let hasDraft = passages[passage].phrases[phrase].draft != nil
            let context = recentPhrases(in: passages[passage].session)
            Task {
                do {
                    let translation = try await translate(original, from: language, into: target, context: context, style: .live) { text in
                        // A draft already says more than the first few words would.
                        if !hasDraft { self.passages[passage].phrases[phrase].translation = text }
                    }
                    passages[passage].phrases[phrase].translation = translation
                } catch {
                    passages[passage].phrases[phrase].translation = Phrase.notTranslated
                    if let missing = error as? AppleTranslation.NotInstalled {
                        if missingLanguage == nil, !dismissedLanguages.contains(missing) { missingLanguage = missing }
                    } else {
                        errorMessage = error.localizedDescription
                    }
                }
                saveTranslation(for: passage)
                isTranslatingLive = false
                translateNext()
            }
        } else if backgroundTranslation == nil {
            if previewIsStale {
                previewIsStale = false
                translatePreview()
            } else if canPolish, let index = passages.firstIndex(where: \.needsPolish) {
                polish(index)
            }
        }
    }

    /// Apple Translation cannot be interrupted, and a live phrase would have to wait for it. So it only polishes in a pause.
    private var canPolish: Bool { TranslationModel.selected != .apple || lastSpeech.timeIntervalSinceNow < -2 }

    private func translatePreview() {
        let original = previewOriginal
        let language = previewLanguage
        let target = target
        let context = recentPhrases(in: session)
        runInBackground {
            let translation = try await self.translate(original, from: language, into: target, context: context, style: .live)
            try Task.checkCancellation()
            // The phrase may have grown since, but not finished: finishing clears the preview.
            if !self.previewOriginal.isEmpty { self.previewTranslation = translation }
        }
    }

    private func polish(_ index: Int) {
        let target = passages[index].target
        let context = passages[..<index].suffix(2)
            .filter { $0.target == target && !$0.translation.contains(Phrase.notTranslated) }
            .map { Translator.Pair(original: $0.original, translation: $0.translation) }
        let original = passages[index].original
        let language = passages[index].language
        runInBackground {
            do {
                let translation = try await self.translate(original, from: language, into: target, context: context, style: .polished)
                try Task.checkCancellation()
                self.passages[index].polished = translation
                self.saveTranslation(for: index)
            } catch {
                if !Task.isCancelled { self.passages[index].polishAttempts += 1 }
                throw error
            }
        }
    }

    private func runInBackground(_ work: @escaping @MainActor () async throws -> Void) {
        backgroundTranslation = Task {
            try? await work()
            backgroundTranslation = nil
            translateNext()
        }
    }

    private func nextUntranslatedPhrase() -> (passage: Int, phrase: Int)? {
        for (index, passage) in passages.enumerated().suffix(10) {
            if let phrase = passage.phrases.firstIndex(where: { $0.translation == nil }) { return (index, phrase) }
        }
        return nil
    }

    /// Only from the same session, because examples in another language would lead the translator astray.
    private func recentPhrases(in session: Session) -> [Translator.Pair] {
        Translator.recent(passages.filter { $0.session === session }.flatMap(\.phrases).compactMap { phrase in
            guard let translation = phrase.translation, translation != Phrase.notTranslated else { return nil }
            return Translator.Pair(original: phrase.original, translation: translation)
        })
    }
}

/// What stays the same for a whole session. The translation model is not part of it, because a new one is used at once.
@MainActor
private struct SessionSettings: Equatable {
    let speechModel: SpeechModel
    let spokenLanguage: Locale.Language?
    let expectedLanguages: [Locale.Language]
    let target: Locale.Language
    let labelsSpeakers: Bool
    let savesTranscripts: Bool

    static var current: SessionSettings {
        let speech = SpeechSettings.current
        return SessionSettings(
            speechModel: speech.model, spokenLanguage: speech.spokenLanguage, expectedLanguages: speech.expectedLanguages,
            target: TargetLanguage.current, labelsSpeakers: SpeakerLabels.isOn,
            savesTranscripts: UserDefaults.standard.bool(forKey: Listener.savesTranscriptsKey)
        )
    }
}
