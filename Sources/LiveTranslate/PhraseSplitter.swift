import FluidAudio

/// Cuts a stream of audio into phrases at pauses. Cohere cannot stream, and long Japanese windows lose sentences,
/// so the speech model gets one short phrase at a time. The other models work the same way.
actor PhraseSplitter {
    enum Event {
        /// Speech so far in a phrase that has not finished.
        case speaking([Float])
        /// `start` is in seconds since listening began.
        case finished([Float], start: Double)
    }

    /// Long enough to end any phrase, and for the speaker model to catch up.
    static let silence = [Float](repeating: 0, count: Int(2 * AppAudioTap.sampleRate))

    private static let chunk = VadManager.chunkSize // 256 ms
    private static let speechThreshold: Float = 0.5
    private static let pauseChunks = 2
    private static let previewChunks = 6
    /// After this long, take the first brief dip instead of waiting for a real pause.
    private static let softLimit = 28
    /// Fast speech may never dip. Then cut at the quietest point near the end, and keep the rest for the next phrase.
    private static let hardLimit = 47

    private let detector: VadManager
    private var state = VadStreamState.initial()
    private var pending: [Float] = []
    private var lead: [Float] = []
    private var phrase: [Float] = []
    private var speechChunks = 0
    private var quietChunks = 0
    private var chunksSeen = 0
    private var phraseStart: Double { Double(chunksSeen * Self.chunk - phrase.count) / AppAudioTap.sampleRate }

    init() async throws {
        detector = try await VadManager()
    }

    func add(_ samples: [Float]) async throws -> [Event] {
        pending += samples
        var events: [Event] = []
        while pending.count >= Self.chunk {
            let chunk = Array(pending.prefix(Self.chunk))
            pending.removeFirst(Self.chunk)
            let result = try await detector.processStreamingChunk(chunk, state: state)
            state = result.state
            if let event = advance(chunk, isSpeech: result.probability >= Self.speechThreshold) {
                events.append(event)
            }
        }
        return events
    }

    /// The phrase that was cut off when listening stopped, if any.
    func finish() -> Event? {
        guard !phrase.isEmpty else { return nil }
        let start = phraseStart
        let last = phrase + pending
        phrase = []
        pending = []
        return .finished(last, start: start)
    }

    private func advance(_ chunk: [Float], isSpeech: Bool) -> Event? {
        chunksSeen += 1
        if phrase.isEmpty {
            guard isSpeech else {
                lead = chunk
                return nil
            }
            phrase = lead
        }
        phrase += chunk
        if isSpeech {
            speechChunks += 1
            quietChunks = 0
        } else {
            quietChunks += 1
        }

        let length = phrase.count / Self.chunk
        let isOver = quietChunks >= Self.pauseChunks
            || (length >= Self.softLimit && quietChunks > 0)
        if isOver {
            defer {
                phrase = []
                lead = []
                speechChunks = 0
                quietChunks = 0
            }
            return .finished(phrase, start: phraseStart)
        }
        if length >= Self.hardLimit {
            let start = phraseStart
            let cut = Self.quietestPoint(in: phrase)
            defer {
                phrase = Array(phrase[cut...])
                speechChunks = phrase.count / Self.chunk
            }
            return .finished(Array(phrase[..<cut]), start: start)
        }
        return isSpeech && speechChunks % Self.previewChunks == 0 ? .speaking(phrase) : nil
    }

    /// The middle of the quietest 200 ms in the last 3 seconds.
    static func quietestPoint(in samples: [Float]) -> Int {
        let step = Int(0.02 * AppAudioTap.sampleRate)
        let width = 10
        let first = max(samples.count - Int(3 * AppAudioTap.sampleRate), 0)
        let energies = stride(from: first, through: samples.count - step, by: step).map { start in
            samples[start..<start + step].reduce(Float(0)) { $0 + $1 * $1 }
        }
        guard energies.count >= width else { return samples.count }
        let windows = (0...energies.count - width).map { energies[$0..<$0 + width].reduce(0, +) }
        let quietest = windows.indices.min { windows[$0] < windows[$1] } ?? 0
        return first + (quietest + width / 2) * step
    }
}
