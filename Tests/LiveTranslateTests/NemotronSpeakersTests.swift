import Testing
@testable import LiveTranslate

@Test func averagesShortFramesForEachSpeaker() {
    // Eight full frames where speaker 1 talks half the time, then a shorter last group where speaker 2 talks.
    var probabilities: [Float] = []
    for frame in 0..<10 {
        var speakers = [Float](repeating: 0, count: NemotronSpeakers.speakerCount)
        if frame < 8 { speakers[0] = frame % 2 == 0 ? 1 : 0 } else { speakers[1] = 1 }
        probabilities += speakers
    }
    let averaged = NemotronSpeakers.averaged(probabilities)
    #expect(averaged.count == 2 * NemotronSpeakers.speakerCount)
    #expect(averaged[0] == 0.5)
    #expect(averaged[NemotronSpeakers.speakerCount] == 0)
    #expect(averaged[NemotronSpeakers.speakerCount + 1] == 1)
}
