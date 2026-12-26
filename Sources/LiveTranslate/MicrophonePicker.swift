import AVFoundation
import SwiftUI

/// Whether to use a microphone, and which input. Choosing an input asks for permission, rather than
/// in the middle of a meeting.
struct MicrophonePicker: View {
    /// In person there is nothing else to listen to, so it cannot be left out. The start pane then asks for permission.
    var isRequired = false
    /// Set when an input was chosen but macOS does not allow it.
    @Binding var wasDenied: Bool
    @AppStorage(Microphone.includedKey) private var isIncluded = false
    @AppStorage(InputDevice.chosenKey) private var chosen = ""
    @AppStorage(InputDevice.chosenNameKey) private var chosenName = ""
    private var connected: [InputDevice] { ConnectedInputs.shared.all }

    var body: some View {
        Picker("Microphone", selection: selection) {
            if !isRequired {
                Text("No microphone").tag(String?.none)
                Divider()
            }
            Text(ConnectedInputs.shared.systemDefault.map { "System default (\($0.name))" } ?? "System default").tag(String?.some(""))
            if isRequired || isIncluded, !chosen.isEmpty, InputDevice.chosen(chosen, from: connected) == nil {
                Text("\(chosenName) (disconnected)").tag(String?.some(chosen))
            }
            ForEach(connected, id: \.uid) { Text($0.name).tag(String?.some($0.uid)) }
        }
    }

    /// The UID of the input, empty to follow the system, or nil for no microphone.
    private var selection: Binding<String?> {
        Binding { isRequired || isIncluded ? chosen : nil } set: { uid in
            wasDenied = false
            guard let uid else {
                isIncluded = false
                return
            }
            chosen = uid
            if let device = InputDevice.chosen(uid, from: connected) { chosenName = device.name }
            // Whether it is included in meetings is a separate choice.
            if isRequired { return }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                isIncluded = true
            } else {
                // Not included until it is allowed, so starting in the meantime works without it.
                Task {
                    isIncluded = await AVCaptureDevice.requestAccess(for: .audio)
                    wasDenied = !isIncluded
                }
            }
        }
    }
}

/// Takes the place of the microphone indicator while captions are paused. Grey, because nothing is heard.
struct PausedMicrophoneMenu: View {
    let isRequired: Bool
    let showsName: Bool
    @Binding var wasDenied: Bool
    @AppStorage(Microphone.includedKey) private var isIncluded = false
    @AppStorage(InputDevice.chosenKey) private var chosen = ""

    private var name: String {
        guard isRequired || isIncluded else { return "No microphone" }
        let inputs = ConnectedInputs.shared
        return (InputDevice.chosen(chosen, from: inputs.all) ?? inputs.systemDefault)?.name ?? "Disconnected"
    }

    var body: some View {
        Menu {
            MicrophonePicker(isRequired: isRequired, wasDenied: $wasDenied)
                .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isRequired || isIncluded ? "mic.fill" : "mic.slash.fill")
                if showsName {
                    Text(name).font(.callout).lineLimit(1).truncationMode(.tail).frame(maxWidth: 110, alignment: .leading)
                }
            }
            .foregroundStyle(.secondary)
        }
        .help("Microphone after you resume: \(name)")
        .accessibilityLabel("Microphone: \(name)")
    }
}
