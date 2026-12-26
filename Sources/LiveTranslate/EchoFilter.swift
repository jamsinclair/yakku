import Foundation

/// Cuts the microphone into phrases, without the echo of other people.
actor OwnVoice {
    let echo = EchoFilter()
    private let splitter: PhraseSplitter
    private var samplesSeen = 0
    /// When the first sample was captured, in seconds since the Mac started.
    private var began = 0.0

    init() async throws {
        splitter = try await PhraseSplitter()
    }

    func add(_ audio: CapturedAudio) async throws -> [SpeechSource.Speech] {
        samplesSeen += audio.samples.count
        began = audio.end - Double(samplesSeen) / AppAudioTap.sampleRate
        var phrases: [SpeechSource.Speech] = []
        for case let .finished(phrase, start) in try await splitter.add(audio.samples) {
            if let voice = await echo.voice(in: phrase, start: began + start) { phrases.append(voice) }
        }
        return phrases
    }

    /// Ends the phrase being spoken, like `SpeechSource.rest()`.
    func rest() async throws -> [SpeechSource.Speech] {
        let end = began + Double(samplesSeen + PhraseSplitter.silence.count) / AppAudioTap.sampleRate
        return try await add(CapturedAudio(samples: PhraseSplitter.silence, end: end))
    }

    /// What was still being said when listening stopped.
    func finish() async -> SpeechSource.Speech? {
        guard case let .finished(phrase, start) = await splitter.finish() else { return nil }
        return await echo.voice(in: phrase, start: began + start)
    }
}

/// Without headphones the microphone also hears the meeting, and everyone would appear twice. This removes the parts of
/// a microphone phrase whose loudness rises and falls together with what the app was playing.
///
/// Apple's own echo cancellation would turn down the meeting while it runs, so it is not used.
actor EchoFilter {
    private static let frame = 0.025
    /// Sound takes a while to leave the speakers and reach the microphone, most of all over Bluetooth.
    private static let lags = -2...20
    private static let similarity: Float = 0.6
    private static let audible: Float = 0.002
    /// Quiet gaps between words, and the tail of a room's echo, still count as the app talking.
    private static let hangover = 8
    private static let shortestVoice = 0.4
    private static let history = 30.0

    /// How loud the app was in each frame, by frame number since the Mac started.
    private var played: [Int: (energy: Float, count: Int)] = [:]
    private var newest = 0

    func played(_ audio: CapturedAudio) {
        let rate = AppAudioTap.sampleRate
        let start = audio.end - Double(audio.samples.count) / rate
        for (index, sample) in audio.samples.enumerated() {
            let frame = Int((start + Double(index) / rate) / Self.frame)
            played[frame, default: (0, 0)].energy += sample * sample
            played[frame, default: (0, 0)].count += 1
            newest = max(newest, frame)
        }
        if played.count > Int(2 * Self.history / Self.frame) {
            let oldest = newest - Int(Self.history / Self.frame)
            played = played.filter { $0.key >= oldest }
        }
    }

    /// The part of a microphone phrase that is the user's own voice, or nil when all of it was echo.
    func voice(in phrase: [Float], start: Double) -> SpeechSource.Speech? {
        let size = Int(Self.frame * AppAudioTap.sampleRate)
        let heard = stride(from: 0, to: phrase.count - size + 1, by: size).map { offset in
            Self.loudness(phrase[offset..<offset + size].reduce(0) { $0 + $1 * $1 }, size)
        }
        let first = Int(start / Self.frame)

        var best: (similarity: Float, isPlaying: [Bool]) = (-1, [])
        for lag in Self.lags {
            let app = heard.indices.map { index in
                played[first + index - lag].map { Self.loudness($0.energy, $0.count) } ?? 0
            }
            let isPlaying = Self.spread(app.map { $0 > Self.audible })
            let frames = heard.indices.filter { isPlaying[$0] }
            guard frames.count >= Int(0.3 / Self.frame) else { continue }
            let similarity = Self.correlation(frames.map { heard[$0] }, frames.map { app[$0] })
            if similarity > best.similarity { best = (similarity, isPlaying) }
        }
        guard best.similarity >= Self.similarity else { return .init(audio: phrase, start: start, speaker: .you) }

        // Keep the longest stretch while the app was quiet, if someone was really speaking in it.
        var longest = 0..<0
        var current = 0..<0
        for index in heard.indices {
            current = best.isPlaying[index] ? (index + 1)..<(index + 1) : current.lowerBound..<(index + 1)
            if current.count > longest.count { longest = current }
        }
        let loud = heard[longest].filter { $0 > max(Self.audible, (heard.max() ?? 0) * 0.15) }
        guard Double(loud.count) * Self.frame >= Self.shortestVoice else { return nil }
        let kept = longest.lowerBound * size..<longest.upperBound * size
        return .init(
            audio: Array(phrase[kept]), start: start + Double(kept.lowerBound) / AppAudioTap.sampleRate, speaker: .you
        )
    }

    private static func loudness(_ energy: Float, _ count: Int) -> Float { (energy / Float(max(count, 1))).squareRoot() }

    private static func spread(_ frames: [Bool]) -> [Bool] {
        var since = Int.max
        return frames.map { isPlaying in
            since = isPlaying ? 0 : (since == .max ? .max : since + 1)
            return since <= hangover
        }
    }

    private static func correlation(_ a: [Float], _ b: [Float]) -> Float {
        let meanA = a.reduce(0, +) / Float(a.count), meanB = b.reduce(0, +) / Float(b.count)
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for (x, y) in zip(a, b) {
            ab += (x - meanA) * (y - meanB)
            aa += (x - meanA) * (x - meanA)
            bb += (y - meanB) * (y - meanB)
        }
        return aa > 0 && bb > 0 ? ab / (aa * bb).squareRoot() : 0
    }
}
