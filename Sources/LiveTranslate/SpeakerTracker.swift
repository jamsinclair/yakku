import Foundation

enum SpeakerLabels {
    static let key = "speakerLabels"
    /// Whether they are used for the next captions.
    static var isOn: Bool {
        guard CaptionMode.current.tellsSpeakersApart else { return false }
        let defaults = UserDefaults.standard
        return defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }
}

/// Works out who is talking, from the same audio the splitter gets. Speakers are numbered in order of appearance.
actor SpeakerTracker {
    struct Turn: Equatable {
        var speaker: Int
        var start: Double
        var end: Double
    }

    /// Anything shorter is more likely a wobble in the model than a person.
    private static let shortestTurn = 0.6

    private let model: NemotronSpeakers
    /// The loudest voice in each frame, or nil when nobody is talking.
    private var frames: [Int?] = []
    private var numbers: [Int: Int] = [:]

    init() async throws {
        model = try await NemotronSpeakers()
    }

    func add(_ samples: [Float]) throws {
        frames += Self.loudest(in: try model.add(samples))
    }

    /// Who spoke when between two times, in seconds since listening began. The turns cover the whole range.
    func turns(from start: Double, to end: Double) -> [Turn] {
        let frameSeconds = NemotronSpeakers.frameSeconds
        let first = min(max(Int(start / frameSeconds), 0), frames.count)
        let last = min(max(Int(end / frameSeconds), first), frames.count)
        let voiced = Self.turns(in: Array(frames[first..<last]), frameSeconds: frameSeconds)
        return voiced.enumerated().map { index, turn in
            let number = numbers[turn.speaker] ?? numbers.count + 1
            numbers[turn.speaker] = number
            // Cut halfway through the gap between two people.
            return Turn(
                speaker: number,
                start: index == 0 ? start : start + (voiced[index - 1].end + turn.start) / 2,
                end: index == voiced.count - 1 ? end : start + (turn.end + voiced[index + 1].start) / 2
            )
        }
    }

    static func turns(in frames: [Int?], frameSeconds: Double) -> [Turn] {
        var turns: [Turn] = []
        for (index, speaker) in frames.enumerated() {
            guard let speaker else { continue }
            let start = Double(index) * frameSeconds
            append(Turn(speaker: speaker, start: start, end: start + frameSeconds), to: &turns)
        }
        let long = turns.filter { $0.end - $0.start >= shortestTurn }
        guard !long.isEmpty else {
            return turns.max { $0.end - $0.start < $1.end - $1.start }.map { [$0] } ?? []
        }
        return long.reduce(into: []) { append($1, to: &$0) }
    }

    private static func append(_ turn: Turn, to turns: inout [Turn]) {
        if turns.last?.speaker == turn.speaker {
            turns[turns.count - 1].end = turn.end
        } else {
            turns.append(turn)
        }
    }

    private static func loudest(in predictions: [Float]) -> [Int?] {
        let speakerCount = NemotronSpeakers.speakerCount
        return stride(from: 0, to: predictions.count - speakerCount + 1, by: speakerCount).map { frame in
            let best = (0..<speakerCount).max { predictions[frame + $0] < predictions[frame + $1] } ?? 0
            return predictions[frame + best] >= 0.5 ? best : nil
        }
    }
}
