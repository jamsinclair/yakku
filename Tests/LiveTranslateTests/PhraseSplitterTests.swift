import Testing
@testable import LiveTranslate

struct PhraseSplitterTests {
    private let rate = Int(AppAudioTap.sampleRate)

    private func speech(seconds: Int, quietAt gaps: [(second: Double, volume: Float)]) -> [Float] {
        var samples = (0..<seconds * rate).map { $0 % 2 == 0 ? Float(0.5) : -0.5 }
        for gap in gaps {
            let start = Int(gap.second * Double(rate))
            for index in start..<start + rate / 5 { samples[index] *= gap.volume }
        }
        return samples
    }

    @Test func cutsLongSpeechAtItsQuietestPoint() {
        let samples = speech(seconds: 12, quietAt: [(9.5, 0.4), (10.5, 0.1), (11.5, 0.4)])
        #expect(PhraseSplitter.quietestPoint(in: samples) == Int(10.6 * Double(rate)))
    }

    @Test func ignoresAnEarlierGap() {
        // Cutting there would leave a short phrase and carry most of it over.
        let samples = speech(seconds: 12, quietAt: [(5, 0), (10, 0.5)])
        #expect(PhraseSplitter.quietestPoint(in: samples) == Int(10.1 * Double(rate)))
    }

    @Test func keepsAudioThatIsTooShortWhole() {
        #expect(PhraseSplitter.quietestPoint(in: []) == 0)
        #expect(PhraseSplitter.quietestPoint(in: [Float](repeating: 0.5, count: 1_000)) == 1_000)
    }
}
