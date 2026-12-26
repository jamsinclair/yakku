import CoreAudio
import Foundation
import Observation

/// Something the user's voice can be recorded from.
struct InputDevice: Hashable {
    /// Only valid while it is connected. The UID stays the same.
    let id: AudioDeviceID
    let uid: String
    let name: String

    /// The UID of the chosen one. Empty to follow the system.
    static let chosenKey = "inputDevice"
    /// Kept so that the choice can still be named while it is disconnected.
    static let chosenNameKey = "inputDeviceName"

    static var storedUID: String { UserDefaults.standard.string(forKey: chosenKey) ?? "" }

    static var connected: [InputDevice] {
        AudioObjectID.system.readObjectIDs(kAudioHardwarePropertyDevices)
            .filter { !$0.readObjectIDs(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty }
            .compactMap(InputDevice.init)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static var systemDefault: InputDevice? {
        AudioObjectID.system.read(kAudioHardwarePropertyDefaultInputDevice, initial: AudioDeviceID(0)).flatMap(InputDevice.init)
    }

    /// Nil to follow the system, which is also what happens while the chosen one is disconnected.
    static func chosen(_ uid: String, from connected: [InputDevice]) -> InputDevice? {
        connected.first { $0.uid == uid }
    }

    init(id: AudioDeviceID, uid: String, name: String) {
        self.id = id
        self.uid = uid
        self.name = name
    }

    private init?(id: AudioDeviceID) {
        guard !id.isPrivateAggregate,
              let uid = id.readString(kAudioDevicePropertyDeviceUID),
              let name = id.readString(kAudioObjectPropertyName)
        else { return nil }
        self.init(id: id, uid: uid, name: name)
    }
}

/// The inputs as they are now, for views.
@MainActor
@Observable
final class ConnectedInputs {
    static let shared = ConnectedInputs()

    private(set) var all = InputDevice.connected
    private(set) var systemDefault = InputDevice.systemDefault
    @ObservationIgnored private var observers: [CoreAudioObserver] = []

    private init() {
        observers = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map {
            CoreAudioObserver($0, on: .main) { MainActor.assumeIsolated { ConnectedInputs.shared.refresh() } }
        }
    }

    /// Only when something changed, so an open menu is not rebuilt. Starting to record changes the system's list too.
    private func refresh() {
        let all = InputDevice.connected, systemDefault = InputDevice.systemDefault
        if all != self.all { self.all = all }
        if systemDefault != self.systemDefault { self.systemDefault = systemDefault }
    }
}

private extension AudioDeviceID {
    /// The devices that this app makes for itself, which only this app can see.
    var isPrivateAggregate: Bool {
        guard let composition = read(kAudioAggregateDevicePropertyComposition, initial: Unmanaged<CFDictionary>?.none)??
            .takeRetainedValue() as? [String: Any] else { return false }
        return (composition[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue ?? false
    }
}
