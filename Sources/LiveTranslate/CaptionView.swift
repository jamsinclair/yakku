import SwiftUI

struct CaptionView: View {
    @Bindable var listener: Listener
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    /// Too narrow for full names. The toolbar would put Pause in an overflow menu instead.
    @State private var isNarrow = false
    /// There is more in the toolbar while paused, so names go sooner.
    @State private var isNarrowForPaused = false
    @State private var microphoneWasDenied = false
    /// Set while the names of speakers are being edited.
    @State private var naming: SpeakerToName?

    private var isEmpty: Bool { listener.isEmpty }
    private var showsChooser: Bool {
        if listener.isListening { return listener.isPaused && listener.isChoosingSource }
        return listener.isChoosingSource || isEmpty && !listener.isFinishing
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsChooser {
                SourceChooser(listener: listener) { listener.start() }
            } else {
                CaptionList(listener: listener, naming: $naming)
                    .overlay {
                        if isEmpty { placeholder.padding() }
                    }
            }
            notices
        }
            .frame(minWidth: 380, minHeight: 180)
            .onGeometryChange(for: Bool.self) { $0.size.width < 520 } action: { isNarrow = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width < 680 } action: { isNarrowForPaused = $0 }
            .toolbar { toolbar }
            .toolbar(removing: .title)
            .containerBackground(.thickMaterial, for: .window)
            .background(CaptionWindow(fadesControls: listener.isListening && !listener.isPaused && !isEmpty && naming == nil) {
                listener.stopHearing()
            })
            .onChange(of: showsChooser) { naming = nil }
            .task { if await SetupView.shouldOpenAtLaunch() { openSetup() } }
            .onChange(of: listener.needsSetup, initial: true) { _, needsSetup in
                guard needsSetup else { return }
                listener.needsSetup = false
                openSetup()
            }
    }

    private func openSetup() {
        openWindow(id: SetupView.id)
        NSApp.activate()
    }

    // MARK: - Messages

    @ViewBuilder
    private var placeholder: some View {
        if let status = listener.status {
            LoadingLabel(status: status)
        } else if listener.isFinishing {
            LoadingLabel(status: "Finishing the last words…")
        } else if listener.isListening, !listener.isPaused {
            Text("Listening…").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var notices: some View {
        if let message = listener.errorMessage {
            Notice(symbol: "exclamationmark.triangle.fill", text: message) {
                Button("Dismiss", systemImage: "xmark") { listener.dismissError() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        } else if let language = listener.missingLanguage {
            Notice(symbol: "arrow.down.circle.fill", text: language.localizedDescription) {
                AppleLanguageButton(sources: [language.source], target: language.target)
                Button("Dismiss", systemImage: "xmark") { listener.dismissMissingLanguage() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            // macOS does not say when it has arrived.
            .task(id: "\(language.source.maximalIdentifier) \(language.target.maximalIdentifier)") {
                while !Task.isCancelled {
                    if await AppleTranslation.availability.status(from: language.source, to: language.target) == .installed {
                        return listener.missingLanguageArrived()
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        } else if let problem = listener.translatorProblem {
            Notice(symbol: "exclamationmark.triangle.fill", text: problem) {
                Button("Dismiss", systemImage: "xmark") { listener.dismissTranslatorProblem() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        } else if let problem = listener.microphoneProblem {
            Notice(symbol: "mic.badge.xmark", text: problem) {
                Button("Dismiss", systemImage: "xmark") { listener.dismissMicrophoneProblem() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        } else if listener.hearsNothing, listener.mode == .inPerson {
            Notice(symbol: "mic.badge.xmark", text: "Only silence is coming from the microphone. It may be muted.") {}
        } else if listener.hearsNothing {
            Notice(symbol: "speaker.slash.fill", text: "No sound is coming through. Yakku may need permission to record system audio.") {
                Link("Open System Settings", destination: AudioPermission.privacySettings)
            }
        } else if let input = listener.replacementInput {
            let text = "Now using \(input)."
            Notice(symbol: "mic.fill", color: .secondary, text: text) {}
                .onAppear { AccessibilityNotification.Announcement(text).post() }
        } else if listener.isPaused, !showsChooser, microphoneWasDenied {
            Notice(symbol: "mic.badge.xmark", text: "Microphone access is off.") {
                Link("Open System Settings", destination: Microphone.privacySettings)
            }
        } else if listener.isPaused, !showsChooser {
            Notice(symbol: "pause.circle.fill", text: pausedText) {}
        }
    }

    /// Also what is read after a meeting, so it says that nothing else needs doing.
    private var pausedText: String {
        "Paused. Yakku isn’t listening."
            + (listener.savesTranscript && !isEmpty ? " The transcript is saved." : "")
            + (listener.hasNewSettings ? "\nYour new settings apply to new captions." : "")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if listener.isListening, !showsChooser {
            // In person, the microphone is the source. While paused, a narrow window needs the room for the buttons.
            if listener.mode != .inPerson, !(listener.isPaused && isNarrow) {
                ToolbarItem(placement: .navigation) {
                    SourceLabel(listener: listener, isNarrow: listener.isPaused ? isNarrowForPaused : isNarrow)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            if listener.isPaused, listener.mode.microphone != .never {
                ToolbarItem(placement: .navigation) {
                    PausedMicrophoneMenu(
                        isRequired: listener.mode.microphone == .required, showsName: !isNarrowForPaused,
                        wasDenied: $microphoneWasDenied
                    )
                }
            } else if let microphone = listener.microphoneState {
                ToolbarItem(placement: .navigation) {
                    MicrophoneIndicator(state: microphone, isOnlySource: listener.mode == .inPerson, showsName: !isNarrow)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        ToolbarSpacer(.flexible)
        ToolbarItem(placement: .primaryAction) {
            if showsChooser {
                Button("Settings", systemImage: "gearshape") {
                    NSApp.activate()
                    openSettings()
                }
                .help("Settings")
            } else {
                MoreMenu(listener: listener, naming: $naming)
                    .popover(item: $naming, arrowEdge: .bottom) { SpeakerNames(listener: listener, first: $0.id) }
            }
        }
        if showsChooser, listener.isPaused || !isEmpty {
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button("Cancel") { listener.cancelChoosing() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        // The source chooser has its own, larger start button.
        if !showsChooser {
            if listener.isPaused {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Button(isNarrow ? "New…" : "New Captions…") { listener.chooseSource() }
                        .help("New Captions…")
                        .accessibilityLabel("New Captions…")
                        .keyboardShortcut("n")
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                if listener.isStarting {
                    Button("Cancel") { listener.cancelStart() }
                        .keyboardShortcut(.cancelAction)
                } else if listener.isPaused {
                    Button("Resume") { listener.resume() }
                        .help("Resume Captions")
                        .buttonStyle(.borderedProminent)
                } else if listener.isListening {
                    Button("Pause") { listener.pause() }
                        .help("Pause Captions")
                        .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button("New Captions…") { listener.chooseSource() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("n")
                }
            }
        }
    }
}

/// Apart from the window, because it changes with every word.
private struct CaptionList: View {
    let listener: Listener
    @Binding var naming: SpeakerToName?
    @AppStorage("showOriginal") private var showOriginal = true
    @AppStorage(TextSize.key) private var textSize = TextSize.medium
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtEnd = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                let passages = listener.captions
                ForEach(passages.indices, id: \.self) { index in
                    let passage = passages[index]
                    let isNewSpeaker = index == passages.startIndex || passages[index - 1].person != passage.person
                    VStack(alignment: .leading, spacing: 4) {
                        // Yours always say so, because the app's captions may have no label to tell them apart.
                        if isNewSpeaker || passage.speaker == .you, let speaker = passage.speaker {
                            SpeakerLabel(speaker: speaker, session: passage.session) { naming = SpeakerToName(id: speaker) }
                        }
                        caption(passage.translation, draft: passage.draft, original: passage.needsTranslation ? passage.joinedOriginal : nil)
                    }
                    .padding(.top, isNewSpeaker ? 18 : 10)
                }
                if !listener.previewOriginal.isEmpty {
                    caption("", draft: listener.previewTranslation, original: listener.previewNeedsTranslation ? listener.previewOriginal : nil)
                        .padding(.top, 10)
                }
                if let status = listener.status, !listener.isEmpty {
                    LoadingLabel(status: status).padding(.top, 18)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .bottom], 20)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        // Follows new text unless you have scrolled back. The anchor alone falls behind as captions arrive.
        .onScrollGeometryChange(for: ScrollState.self) { geometry in
            ScrollState(
                content: geometry.contentSize.height,
                container: geometry.containerSize.height,
                isAtEnd: geometry.visibleRect.maxY >= geometry.contentSize.height - 40
            )
        } action: { old, new in
            if old.content == new.content, old.container == new.container {
                isAtEnd = new.isAtEnd
            } else if isAtEnd {
                position.scrollTo(edge: .bottom)
            }
        }
        .overlay(alignment: .bottom) {
            if !isAtEnd, !listener.isEmpty {
                Button("Latest", systemImage: "arrow.down") {
                    isAtEnd = true
                    position.scrollTo(edge: .bottom)
                }
                .buttonStyle(.glass)
                .padding(.bottom, 10)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isAtEnd)
    }

    /// The draft can still change, so it is dimmed until its translation replaces it.
    private func caption(_ translation: String, draft: String, original: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let separator = translation.isEmpty || draft.isEmpty ? "" : listener.targetSeparator
            let rest = translation.isEmpty && draft.isEmpty ? "…" : separator + draft
            Text("\(Text(verbatim: translation))\(Text(verbatim: rest).foregroundStyle(.secondary))")
                .font(.system(size: textSize.translation))
            if showOriginal, let original {
                Text(original)
                    .font(.system(size: textSize.original))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MoreMenu: View {
    let listener: Listener
    @Binding var naming: SpeakerToName?
    @AppStorage(TextSize.key) private var textSize = TextSize.medium
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            ShowOriginalToggle()
            Picker("Text Size", selection: $textSize) { TextSize.choices }
                .pickerStyle(.menu)
            if let first = listener.speakers.first {
                Button("Name Speakers…") { naming = SpeakerToName(id: first) }
            }
            // Most settings only apply to the next captions. The menu bar still has them.
            if listener.isPaused || !listener.isListening {
                Divider()
                Button("Settings…") {
                    NSApp.activate()
                    openSettings()
                }
            }
        }
        .menuIndicator(.hidden)
        .help("More")
    }
}

/// Also in the main menu, because a shortcut in a toolbar menu does nothing until that menu has been opened.
struct ShowOriginalToggle: View {
    @AppStorage("showOriginal") private var showOriginal = true

    var body: some View {
        Toggle("Show Original", isOn: $showOriginal)
            .keyboardShortcut("o", modifiers: [.command, .shift])
    }
}

/// What it is listening to. Changing it takes new captions.
private struct SourceLabel: View {
    let listener: Listener
    let isNarrow: Bool

    private var explanation: String {
        let name = listener.sourceName ?? ""
        return listener.isPaused ? "Paused: \(name)" : "Listening to \(name)"
    }

    var body: some View {
        HStack(spacing: 6) {
            if let icon = listener.selectedApp?.icon {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
            }
            Text(listener.sourceName ?? "").lineLimit(1).frame(maxWidth: isNarrow ? 65 : 140, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .help(explanation)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(explanation)
    }
}

/// Green while the microphone is heard, and crossed out when the microphone is disconnected. Not a button, because
/// the microphone is chosen before a start or while paused.
private struct MicrophoneIndicator: View {
    let state: Microphone.State
    let isOnlySource: Bool
    let showsName: Bool

    private var name: String { state.input ?? (state.isAllowed ? "Disconnected" : "Not allowed") }

    private var explanation: String {
        guard let input = state.input else { return state.problem ?? "What you say isn’t included." }
        if isOnlySource { return "Yakku transcribes everyone near the microphone, using \(input)." }
        return "Captions include what you say, using \(input), even while you’re muted in a meeting."
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.input == nil ? "mic.slash.fill" : "mic.fill")
                .foregroundStyle(state.input == nil ? .orange : .green)
            if showsName {
                Text(name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 110, alignment: .leading)
            }
        }
        .padding(.horizontal, 4)
        .contentShape(.rect)
        .help(explanation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone: \(name)")
        .accessibilityHint(explanation)
    }
}

/// What to listen to.
struct SourcePicker: View {
    @Bindable var listener: Listener

    var body: some View {
        Picker("Listen To", selection: $listener.source) {
            if listener.source == nil { Text("Choose…").tag(AudioSource?.none) }
            Text(AudioSource.everythingName).tag(AudioSource?.some(.everything))
            if case let .app(id) = listener.source, listener.selectedApp == nil {
                Text(listener.sourceName ?? id).tag(AudioSource?.some(.app(id)))
            }
            section("Playing", isPlaying: true)
            section("Not Playing", isPlaying: false)
            Section("Other apps appear once they use sound") {}
        }
    }

    @ViewBuilder
    private func section(_ title: String, isPlaying: Bool) -> some View {
        let apps = listener.apps.filter { $0.isPlaying == isPlaying }
        if !apps.isEmpty {
            Section(title) {
                ForEach(apps) { app in
                    Label {
                        Text(app.name)
                    } icon: {
                        if let icon = app.icon { Image(nsImage: icon) }
                    }
                    .labelStyle(.titleAndIcon)
                    .tag(AudioSource?.some(.app(app.id)))
                }
            }
        }
    }
}

enum TextSize: String, CaseIterable {
    case small, medium, large, extraLarge, largest

    static let key = "textSize"

    static var choices: some View {
        ForEach(allCases, id: \.self) { Text($0.name).tag($0) }
    }

    private var name: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        case .extraLarge: "Extra Large"
        case .largest: "Largest"
        }
    }

    var translation: CGFloat {
        switch self { case .small: 15; case .medium: 18; case .large: 24; case .extraLarge: 36; case .largest: 54 }
    }

    var original: CGFloat {
        switch self { case .small: 12; case .medium: 13; case .large: 17; case .extraLarge: 24; case .largest: 34 }
    }
}

// MARK: - Pieces

private struct ScrollState: Equatable {
    let content: CGFloat
    let container: CGFloat
    let isAtEnd: Bool
}

private struct SpeakerLabel: View {
    let speaker: Speaker
    let session: Session
    let rename: () -> Void
    @State private var isPointedAt = false

    var body: some View {
        Button(action: rename) {
            HStack(spacing: 5) {
                SpeakerDot(speaker: session.person(speaker))
                Text(verbatim: session.name(of: speaker)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Image(systemName: "pencil").font(.caption).foregroundStyle(.secondary).opacity(isPointedAt ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isPointedAt = $0 }
        .help("Change this name")
        .accessibilityLabel(session.name(of: speaker))
        .accessibilityHint("Changes this name")
    }
}

private struct LoadingLabel: View {
    let status: String
    @State private var isSlow = false

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(status)
                if isSlow { Text("The first time can take a few minutes.").font(.callout) }
            }
        }
        .foregroundStyle(.secondary)
        .task(id: status) {
            isSlow = false
            guard status.hasPrefix("Loading") else { return }
            try? await Task.sleep(for: .seconds(6))
            isSlow = !Task.isCancelled
        }
    }
}

private struct Notice<Action: View>: View {
    let symbol: String
    var color = Color.orange
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.quaternary, in: .rect(cornerRadius: 10))
        .padding([.horizontal, .bottom], 10)
    }
}

/// Keeps the captions above other windows, including full-screen meetings, and fades the title bar and toolbar away
/// while you are only reading. They come back when the pointer moves over the window or the window is used, and stay
/// for a few seconds. Also says when the window has gone without a trace, unlike a minimized one, which is in the Dock.
private struct CaptionWindow: NSViewRepresentable {
    let fadesControls: Bool
    let onDisappear: () -> Void

    final class Probe: NSView {
        private static let idleTime = 3.0

        var fadesControls = false { didSet { if fadesControls != oldValue { wasUsed() } } }
        var onDisappear: () -> Void = {}
        private var isHovering = false
        private var isIdle = false
        private var isHidingControls = false
        private var idleTimer: Timer?
        private var keyMonitor: Any?

        private var titlebar: NSView? { window?.standardWindowButton(.closeButton)?.superview?.superview }

        /// A click there would press a button that cannot be seen.
        private var isPointerOverControls: Bool {
            guard isHovering, let window, let titlebar else { return false }
            return titlebar.convert(titlebar.bounds, to: nil).contains(window.mouseLocationOutsideOfEventStream)
        }

        override func viewDidMoveToWindow() {
            keyMonitor.map(NSEvent.removeMonitor)
            keyMonitor = nil
            guard let window else {
                idleTimer?.invalidate()
                return
            }
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            // The whole window, because the content view gets no events under the toolbar.
            window.contentView?.superview?.addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self
            ))
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if let self, event.window === self.window { wasUsed() }
                return event
            }
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(wasUsed), name: NSWindow.didBecomeKeyNotification, object: window)
            center.addObserver(self, selector: #selector(updateControls), name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(self, selector: #selector(menuOpened), name: NSMenu.didBeginTrackingNotification, object: nil)
            center.addObserver(self, selector: #selector(menuClosed), name: NSMenu.didEndTrackingNotification, object: nil)
            center.addObserver(self, selector: #selector(disappeared), name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(disappeared), name: NSApplication.didHideNotification, object: nil)
            wasUsed()
        }

        override func mouseEntered(with _: NSEvent) {
            isHovering = true
            wasUsed()
        }

        override func mouseMoved(with _: NSEvent) {
            isHovering = true
            wasUsed()
        }

        override func mouseExited(with _: NSEvent) {
            isHovering = false
            updateControls()
        }

        @objc private func disappeared() { onDisappear() }

        /// Any menu of the app, so it only keeps the controls if they are there already.
        @objc private func menuOpened() { idleTimer?.invalidate() }
        @objc private func menuClosed() { if !isHidingControls { wasUsed() } }

        @objc private func wasUsed() {
            isIdle = false
            updateControls()
            guard fadesControls else {
                idleTimer?.invalidate()
                return
            }
            // Moved along rather than made again, because this runs for every movement of the pointer.
            if let idleTimer, idleTimer.isValid {
                idleTimer.fireDate = Date(timeIntervalSinceNow: Self.idleTime)
            } else {
                idleTimer = .scheduledTimer(
                    timeInterval: Self.idleTime, target: self, selector: #selector(becameIdle), userInfo: nil, repeats: false
                )
            }
        }

        @objc private func becameIdle() {
            isIdle = true
            updateControls()
        }

        @objc private func updateControls() {
            guard let window, let titlebar else { return }
            let isUnused = isIdle ? !isPointerOverControls : !isHovering && !window.isKeyWindow
            let isHidden = fadesControls && isUnused && !NSWorkspace.shared.isVoiceOverEnabled
            guard isHidden != isHidingControls else { return }
            isHidingControls = isHidden
            NSAnimationContext.runAnimationGroup { context in
                context.duration = isHidden ? 0.4 : 0.15
                titlebar.animator().alphaValue = isHidden ? 0 : 1
            }
        }
    }

    func makeNSView(context _: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context _: Context) {
        view.fadesControls = fadesControls
        view.onDisappear = onDisappear
    }
}
