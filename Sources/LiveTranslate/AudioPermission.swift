import Foundation

/// Permission to record what other apps play. macOS has no public way to check or request it: without these functions
/// it still asks the first time listening starts.
enum AudioPermission: Sendable {
    case granted, denied, notAsked

    static let privacySettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!

    private static let service = "kTCCServiceAudioCapture"

    /// Nil when it cannot be checked.
    static var current: AudioPermission? {
        typealias Function = @convention(c) (CFString, CFDictionary?) -> Int
        guard let symbol = symbol("TCCAccessPreflight") else { return nil }
        return switch unsafeBitCast(symbol, to: Function.self)(service as CFString, nil) {
        case 0: .granted
        case 1: .denied
        default: .notAsked
        }
    }

    /// Shows the macOS prompt, the first time only.
    static func request() async {
        typealias Function = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
        guard let symbol = symbol("TCCAccessRequest") else { return }
        await withCheckedContinuation { continuation in
            unsafeBitCast(symbol, to: Function.self)(service as CFString, nil) { _ in continuation.resume() }
        }
    }

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW).flatMap { dlsym($0, name) }
    }
}
