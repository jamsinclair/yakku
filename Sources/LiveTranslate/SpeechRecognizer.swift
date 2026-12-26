import Foundation

struct Recognized: Sendable {
    /// Empty when nothing was said.
    let text: String
    let language: Locale.Language
}

/// Turns one phrase of 16 kHz audio into text. Previews are the same phrase before it has finished.
protocol SpeechRecognizer: Sendable {
    func transcribe(_ samples: [Float], isPreview: Bool) async throws -> Recognized
    /// Called before the first phrase of each session, because the model stays loaded between them.
    func beginSession() async
}

extension SpeechRecognizer {
    func beginSession() async {}
}
