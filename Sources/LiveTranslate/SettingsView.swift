import FluidAudio
import ServiceManagement
import SwiftUI

enum SettingsTab: String {
    case general, models

    /// The one shown last, which is also how other windows open a certain one.
    static let key = "settingsTab"
}

struct SettingsView: View {
    let listener: Listener
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: .general) {
                GeneralSettings().modifier(SettingsPage())
            }
            Tab("Models", systemImage: "cpu", value: .models) {
                ModelSettings(listener: listener).modifier(SettingsPage())
            }
        }
        .background(FloatingWindow())
    }

    /// Leaves room for the title bar.
    static var availableHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? .infinity) - 40 }
}

/// Makes the window as tall as the tab needs.
private struct SettingsPage: ViewModifier {
    @State private var isTooTall = false

    func body(content: Content) -> some View {
        // The tabs are below the title.
        let maxHeight = SettingsView.availableHeight - 50
        content
            .formStyle(.grouped)
            // Otherwise a scroll bar flashes while the window grows to fit another tab.
            .scrollIndicators(isTooTall ? .automatic : .never)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height > maxHeight } action: { _, isTooTall in
                self.isTooTall = isTooTall
            }
            .frame(width: 420)
            // Scrolls when the screen is too short for all of it.
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @AppStorage(TextSize.key) private var textSize = TextSize.medium
    @AppStorage(Listener.savesTranscriptsKey) private var savesTranscripts = true
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var updatesAutomatically = Updates.shared.isAutomatic

    var body: some View {
        Form {
            Toggle("Launch at login", isOn: $launchesAtLogin)
                .onChange(of: launchesAtLogin) { _, isOn in setLaunchAtLogin(isOn) }
            Toggle("Save transcripts", isOn: $savesTranscripts)
            Picker("Text size", selection: $textSize) { TextSize.choices }
            if Updates.isSupported {
                Toggle(isOn: $updatesAutomatically) {
                    Text("Update automatically")
                    Text("Checks GitHub once a day. Updates are installed when you quit Yakku.")
                }
                .onChange(of: updatesAutomatically) { _, isOn in Updates.shared.isAutomatic = isOn }
            }
        }
    }

    private func setLaunchAtLogin(_ isOn: Bool) {
        let service = SMAppService.mainApp
        guard isOn != (service.status == .enabled) else { return }
        do {
            if isOn { try service.register() } else { try service.unregister() }
        } catch {
            launchesAtLogin = service.status == .enabled
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

/// Speech and translation together, because each limits the languages of the other.
private struct ModelSettings: View {
    let listener: Listener
    /// Known from the start, so that the window does not grow again just after the tab opens.
    @State private var unusedModels = UnusedModel.current

    var body: some View {
        Form {
            if listener.isListening {
                Section {
                    Label("Changes to transcription and languages apply when you start new captions.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            Section("Speech") { SpeechRows() }
            Section {
                TargetLanguagePicker()
                TranslatorRows()
            } header: {
                Text("Translation")
            } footer: {
                Text("When Ollama is running, its models appear in the Translation model menu. Choose a general language model.")
            }
            // The current captions may still use a model that is no longer chosen.
            if !listener.isListening { UnusedModelsSection(models: unusedModels, refresh: findUnusedModels) }
        }
        .checksReadiness()
        .task {
            // Often enough to follow the choices above and the downloads.
            while !Task.isCancelled {
                findUnusedModels()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func findUnusedModels() {
        let found = UnusedModel.current
        if found != unusedModels { withAnimation { unusedModels = found } }
    }
}
