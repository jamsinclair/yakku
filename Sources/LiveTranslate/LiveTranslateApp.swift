import SwiftUI

@main
enum Main {
    static func main() async {
        TranslationModel.keepEarlierChoice()
        if let recording = DiagnosticRecording(arguments: CommandLine.arguments) {
            await recording.run()
        } else if let transcription = DiagnosticTranscription(arguments: CommandLine.arguments) {
            await transcription.run()
        } else if let replay = DiagnosticReplay(arguments: CommandLine.arguments) {
            await replay.run()
        } else {
            LiveTranslateApp.main()
        }
    }
}

struct LiveTranslateApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var listener: Listener

    init() {
        let listener = Listener()
        _listener = State(initialValue: listener)
        Updates.shared.start { listener.isListening && !listener.isPaused }
    }

    var body: some Scene {
        Window("Yakku", id: "captions") {
            CaptionView(listener: listener)
        }
        .defaultSize(width: 720, height: 480)
        .windowToolbarStyle(.unifiedCompact)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(before: .toolbar) { ShowOriginalToggle() }
        }

        Window("Set Up Yakku", id: SetupView.id) { SetupView() }
            .windowResizability(.contentSize)
            .defaultPosition(.center)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)

        MenuBarExtra {
            MenuContent(listener: listener)
        } label: {
            // Every finished meeting is left paused, so that looks the same as doing nothing.
            MenuBarIcon(isListening: listener.isListening && !listener.isPaused)
        }

        Settings { SettingsView(listener: listener) }
    }
}

/// A speech bubble with a yak's horns, filled while listening.
private struct MenuBarIcon: View {
    let isListening: Bool
    private static let idle = load("menu-bar")
    private static let listening = load("menu-bar-listening")

    var body: some View {
        if let image = isListening ? Self.listening : Self.idle {
            Image(nsImage: image).accessibilityLabel("Yakku")
        } else {
            Label("Yakku", systemImage: isListening ? "captions.bubble.fill" : "captions.bubble")
        }
    }

    /// Nil outside the app that build-app.sh makes.
    private static func load(_ name: String) -> NSImage? {
        let image = Bundle.main.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:))
        // So that macOS colors it to suit the menu bar.
        image?.isTemplate = true
        return image
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Stays in the menu bar when macOS opened the app at login.
    func applicationDidFinishLaunching(_: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        guard event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem else { return }
        NSApp.windows.filter { $0.identifier?.rawValue == "captions" }.forEach { $0.close() }
    }
}

private struct MenuContent: View {
    let listener: Listener
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if listener.isStarting {
            Button("Cancel Captions") { listener.cancelStart() }
        } else if listener.isPaused {
            Button("Resume Captions") {
                showCaptions()
                listener.resume()
            }
        } else if listener.isListening {
            Button("Pause Captions") { listener.pause() }
        }
        if listener.isPaused || !listener.isListening {
            Button("New Captions…") {
                listener.chooseSource()
                showCaptions()
            }
        }
        if listener.isListening { Button("Show Captions") { showCaptions() } }
        Divider()
        Button("Show Transcripts in Finder") {
            try? FileManager.default.createDirectory(at: TranscriptFile.root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(TranscriptFile.root)
        }
        Divider()
        // Not SettingsLink, which can open behind other apps when there is no Dock icon.
        Button("Settings…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Set Up…") {
            openWindow(id: SetupView.id)
            NSApp.activate()
        }
        UpdateMenuItem(isCaptioning: listener.isListening && !listener.isPaused)
        Button("About Yakku") { showAbout() }
        Button("Quit Yakku") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showAbout() {
        let others = NSApp.windows
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: ModelLicense.plamo.credits(after: "Live translate for meetings, videos and more")])
        // Otherwise the captions would cover it. It is only new the first time, and is kept after that.
        guard let panel = NSApp.windows.first(where: { !others.contains($0) }) else { return }
        panel.level = .floating
        panel.hidesOnDeactivate = true
    }

    private func showCaptions() {
        openWindow(id: "captions")
        NSApp.activate()
    }
}
