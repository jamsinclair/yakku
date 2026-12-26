import CoreAudio
import Foundation

struct CoreAudioError: LocalizedError {
    /// A sentence without its full stop.
    let message: String
    let status: OSStatus

    var errorDescription: String? { "\(message) (Core Audio error \(status))." }

    static func check(_ status: OSStatus, _ message: String) throws {
        guard status == noErr else { throw CoreAudioError(message: message, status: status) }
    }
}

extension AudioObjectPropertyAddress {
    init(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        self.init(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    /// Reads a fixed-size property. `initial` only provides storage.
    func read<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, initial: T) -> T? {
        var address = AudioObjectPropertyAddress(selector)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    func readString(_ selector: AudioObjectPropertySelector) -> String? {
        read(selector, initial: Unmanaged<CFString>?.none)??.takeRetainedValue() as String?
    }

    func readObjectIDs(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}

/// Calls back on the queue whenever a property changes, by default a system-wide one, for as long as this is kept.
final class CoreAudioObserver: @unchecked Sendable {
    private let object: AudioObjectID
    private let selector: AudioObjectPropertySelector
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock

    init(
        _ selector: AudioObjectPropertySelector, of object: AudioObjectID = .system, on queue: DispatchQueue,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.object = object
        self.selector = selector
        self.queue = queue
        block = { _, _ in onChange() }
        var address = AudioObjectPropertyAddress(selector)
        AudioObjectAddPropertyListenerBlock(object, &address, queue, block)
    }

    deinit {
        var address = AudioObjectPropertyAddress(selector)
        AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
    }
}
