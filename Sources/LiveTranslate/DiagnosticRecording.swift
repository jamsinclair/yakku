import AVFoundation

/// `--record <bundle ID, or * for everything> <seconds> <file.wav>` saves exactly what the transcriber would hear, without any UI.
/// Start it with `open` so macOS checks the app's own audio permission rather than the terminal's:
/// `open -n -W --stdout log.txt --stderr log.txt build/Yakku.app --args --record com.apple.Safari 10 /tmp/out.wav`
struct DiagnosticRecording {
    let appID: String
    let seconds: Double
    let file: URL

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--record"), arguments.count > flag + 3,
              let seconds = Double(arguments[flag + 2])
        else { return nil }
        appID = arguments[flag + 1]
        self.seconds = seconds
        file = URL(fileURLWithPath: arguments[flag + 3])
    }

    @MainActor
    func run() async {
        let apps = AudioApp.all()
        for app in apps {
            print(app.isPlaying ? "playing" : "idle   ", app.id, app.processes)
        }
        let source = AudioSource(rawValue: appID)
        let app = apps.first { $0.id == appID }
        guard source == .everything || app != nil else {
            print("\(appID) has no audio process")
            return
        }
        do {
            let tap = try AppAudioTap(processes: app?.processes)
            let timer = Task {
                let end = Date(timeIntervalSinceNow: seconds)
                while Date() < end {
                    try? await Task.sleep(for: .milliseconds(200))
                    if source == .everything { continue }
                    let current = AudioApp.all().first { $0.id == appID }
                    do { try tap.update(processes: current?.processes ?? []) } catch { print(error.localizedDescription) }
                }
                tap.stop()
            }
            var recorded: [Float] = []
            for await audio in tap.audio { recorded += audio.samples }
            await timer.value
            try write(recorded)
            let peak = recorded.reduce(0) { max($0, abs($1)) }
            print("recorded \(Double(recorded.count) / AppAudioTap.sampleRate)s, peak \(peak)")
        } catch {
            print(error.localizedDescription)
        }
    }

    private func write(_ samples: [Float]) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: AppAudioTap.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData?[0].update(from: $0.baseAddress!, count: $0.count) }
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
    }
}
