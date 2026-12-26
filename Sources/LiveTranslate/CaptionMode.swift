import Foundation

/// What the captions are for, which decides what is heard and whether people are told apart. Chosen before a start.
enum CaptionMode: String, CaseIterable {
    case meeting, inPerson, video

    static let key = "captionMode"
    static var current: CaptionMode { UserDefaults.standard.string(forKey: key).flatMap(CaptionMode.init) ?? .meeting }

    enum MicrophoneUse { case never, optional, required }

    var name: String {
        switch self {
        case .meeting: "Meeting"
        case .inPerson: "In Person"
        case .video: "Video"
        }
    }

    var microphone: MicrophoneUse {
        switch self {
        case .meeting: .optional
        case .inPerson: .required
        case .video: .never
        }
    }

    /// A video changes voice often, and each change would cut a phrase short.
    var tellsSpeakersApart: Bool { self != .video }

    /// Where the app to listen to is remembered, because a meeting and a video are rarely in the same one. Nil when it
    /// does not listen to an app.
    var sourceKey: String? {
        switch self {
        case .meeting: "selectedAppID"
        case .inPerson: nil
        case .video: "videoSource"
        }
    }

    var savedSource: AudioSource? {
        sourceKey.flatMap(UserDefaults.standard.string).map(AudioSource.init)
    }
}
