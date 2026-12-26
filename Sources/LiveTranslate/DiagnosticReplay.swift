import FluidAudio
import Foundation

/// `--replay <file.wav>` runs a recording through the whole app at live speed, without a window, then prints the
/// history. The transcript is saved beside the recording. Add `--microphone <file.wav>` for the user's own side.
struct DiagnosticReplay {
    let file: URL
    let microphone: URL?

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--replay"), arguments.count > flag + 1 else { return nil }
        file = URL(fileURLWithPath: arguments[flag + 1])
        let microphoneFlag = arguments.firstIndex(of: "--microphone").flatMap { arguments.count > $0 + 1 ? $0 : nil }
        microphone = microphoneFlag.map { URL(fileURLWithPath: arguments[$0 + 1]) }
    }

    @MainActor
    func run() async {
        do {
            try await ModelDownload.fetchMissing()
            let listener = Listener()
            let samples = try AudioConverter().resampleAudioFile(file)
            let voice = try microphone.map { try AudioConverter().resampleAudioFile($0) } ?? []
            try await listener.replay(samples, microphone: voice, savingTo: file.deletingLastPathComponent())
            for passage in listener.passages {
                print(passage.speaker?.name ?? "-", passage.language.englishName, passage.needsTranslation ? "" : "(as is)")
                print("  original:", passage.phrases.map(\.original).joined(separator: " | "))
                print("  live:    ", passage.liveTranslation)
                print("  polished:", passage.polished ?? "-")
            }
            if let message = listener.errorMessage { print("error:", message) }
        } catch {
            print(error.localizedDescription)
        }
    }
}
