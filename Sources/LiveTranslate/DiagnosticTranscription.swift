import AVFoundation
import FluidAudio

/// `--transcribe <file.wav>` runs a recording through the same steps as live audio and prints each phrase with how long
/// it took and its speaker. Nothing is translated. Any setting can be overridden, such as `-speechModel parakeetEnglish`
/// or `-speakerLabels NO`.
struct DiagnosticTranscription {
    let file: URL

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--transcribe"), arguments.count > flag + 1 else { return nil }
        file = URL(fileURLWithPath: arguments[flag + 1])
    }

    func run() async {
        do {
            try await ModelDownload.fetchMissing()
            let clock = ContinuousClock()
            let loading = clock.now
            let recognizer = try await SpeechSettings.current.load()
            let speakers = SpeakerLabels.isOn ? try await SpeakerTracker() : nil
            let source = try await SpeechSource(splitter: PhraseSplitter(), speakers: speakers)
            print("loaded in", loading.duration(to: clock.now))

            let samples = try AudioConverter().resampleAudioFile(file) + [Float](repeating: 0, count: 16_000)
            var listening = Duration.zero
            var recognizing = Duration.zero
            for start in stride(from: 0, to: samples.count, by: 1_600) {
                let end = min(start + 1_600, samples.count)
                let began = clock.now
                let events = try await source.add(CapturedAudio(samples: Array(samples[start..<end]), end: Double(end) / AppAudioTap.sampleRate))
                listening += began.duration(to: clock.now)
                for case let .finished(speech) in events {
                    for piece in speech {
                        let began = clock.now
                        let result = try await recognizer.transcribe(piece.audio, isPreview: false)
                        let took = began.duration(to: clock.now)
                        recognizing += took
                        let time = String(format: "%5.1f", Double(start) / AppAudioTap.sampleRate)
                        let length = String(format: "%4.1fs", Double(piece.audio.count) / AppAudioTap.sampleRate)
                        let speaker = piece.speaker?.name ?? "-"
                        print(time, length, took.formatted(.units(allowed: [.milliseconds])), speaker, "[\(result.language.minimalIdentifier)]", result.text)
                    }
                }
            }
            print("splitting and speakers took", listening, "for \(samples.count / 16_000)s of audio")
            print("recognition took", recognizing)
        } catch {
            print(error.localizedDescription)
        }
    }
}
