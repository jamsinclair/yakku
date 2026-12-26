/// In this order in a list: other people by number, then you.
enum Speaker: Hashable, Comparable, Sendable {
    case number(Int)
    /// From the microphone.
    case you

    var name: String {
        switch self {
        case .you: "You"
        case let .number(number): "Speaker \(number)"
        }
    }
}

/// Turns app audio into phrases, each spoken by one person when speaker labels are on. People often switch language
/// when the speaker changes, and the speech model drops words when a phrase mixes languages.
actor SpeechSource {
    struct Speech {
        let audio: [Float]
        /// In seconds since the Mac started, like `CapturedAudio`.
        let start: Double
        var speaker: Speaker?

        var end: Double { start + Double(audio.count) / AppAudioTap.sampleRate }
    }

    enum Event {
        case speaking([Float])
        case finished([Speech])
    }

    /// When the first sample was captured, in seconds since the Mac started.
    private var began = 0.0

    private let splitter: PhraseSplitter
    private let speakers: SpeakerTracker?
    private var samplesSeen = 0

    init(splitter: PhraseSplitter, speakers: SpeakerTracker?) {
        self.splitter = splitter
        self.speakers = speakers
    }

    func add(_ audio: CapturedAudio) async throws -> [Event] {
        samplesSeen += audio.samples.count
        began = audio.end - Double(samplesSeen) / AppAudioTap.sampleRate
        try await speakers?.add(audio.samples)
        var events: [Event] = []
        for event in try await splitter.add(audio.samples) {
            switch event {
            case let .speaking(audio): events.append(.speaking(audio))
            case let .finished(audio, start): await events.append(.finished(split(audio, start: start)))
            }
        }
        return events
    }

    /// Ends the phrase being spoken, before a pause. Silence does that without upsetting the timing, which counts samples.
    func rest() async throws -> [Event] {
        let end = began + Double(samplesSeen + PhraseSplitter.silence.count) / AppAudioTap.sampleRate
        return try await add(CapturedAudio(samples: PhraseSplitter.silence, end: end))
    }

    /// What was still being said when listening stopped.
    func finish() async -> [Speech] {
        guard case let .finished(audio, start) = await splitter.finish() else { return [] }
        return await split(audio, start: start)
    }

    private func split(_ audio: [Float], start: Double) async -> [Speech] {
        let rate = AppAudioTap.sampleRate
        let turns = await speakers?.turns(from: start, to: start + Double(audio.count) / rate) ?? []
        guard !turns.isEmpty else { return [Speech(audio: audio, start: began + start)] }
        return turns.map { turn in
            let from = min(max(Int((turn.start - start) * rate), 0), audio.count)
            let to = min(max(Int((turn.end - start) * rate), from), audio.count)
            return Speech(
                audio: Array(audio[from..<to]), start: began + start + Double(from) / rate, speaker: .number(turn.speaker)
            )
        }
    }
}
