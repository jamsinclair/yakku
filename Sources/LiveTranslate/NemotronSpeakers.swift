import CoreML
import FluidAudio

/// Runs Nemotron 3 Diarization, which does not share FluidAudio's `Diarizer` protocol. It only gives final results,
/// about a second behind the audio.
final class NemotronSpeakers {
    /// Waits 1.04 s. The other versions wait longer or are less accurate.
    static let config = Nemotron3Config.low
    static let speakerCount = config.numSpeakers
    /// The model gives a frame every 10 ms. Averaging them keeps a brief flicker from cutting a turn in two.
    static let framesToAverage = 8
    static let frameSeconds = 0.01 * Double(framesToAverage)

    private let diarizer: Nemotron3Diarizer

    init() async throws {
        diarizer = Nemotron3Diarizer(config: Self.config, models: try await Self.load())
    }

    /// Downloads whatever is missing, so check `ModelDownload.isInstalled` first.
    @discardableResult
    static func load(progress: ProgressHandler? = nil) async throws -> Nemotron3Models {
        try await Nemotron3Models.loadFromHuggingFace(
            config: config, computeUnits: .cpuAndNeuralEngine, progressHandler: progress
        )
    }

    /// Takes audio at `AppAudioTap.sampleRate`. Returns how likely each person is to be talking, frame by frame.
    func add(_ samples: [Float]) throws -> [Float] {
        diarizer.appendAudio(samples)
        return try diarizer.processBufferedAudio().flatMap { Self.averaged($0.probabilities) }
    }

    static func averaged(_ probabilities: [Float]) -> [Float] {
        let frameCount = probabilities.count / speakerCount
        return stride(from: 0, to: frameCount, by: framesToAverage).flatMap { first in
            let frames = first..<min(first + framesToAverage, frameCount)
            return (0..<speakerCount).map { speaker in
                frames.reduce(Float(0)) { $0 + probabilities[$1 * speakerCount + speaker] } / Float(frames.count)
            }
        }
    }
}
