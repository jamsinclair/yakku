import AVFoundation
import CoreAudio

/// What the chosen input hears, as 16 kHz mono samples: the user's own voice in a meeting, because the app never plays
/// that back, or everyone in the room.
///
/// It reads the input device directly. An AVAudioEngine also depends on the sound output, and opening the microphone of a
/// Bluetooth headset changes that: the engine stopped, the headset changed back, and it started all over again.
final class Microphone: @unchecked Sendable {
    static let includedKey = "includesMicrophone"
    static let privacySettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!

    let audio: AsyncStream<CapturedAudio>
    let states: AsyncStream<State>

    private let continuation: AsyncStream<CapturedAudio>.Continuation
    private let stateContinuation: AsyncStream<State>.Continuation
    private let queue = DispatchQueue(label: "tokyo.jamie.Yakku.Microphone", qos: .userInitiated)
    private var deviceObservers: [CoreAudioObserver] = []
    private let isOnlySource: Bool
    /// Not the other queue, because stopping the device waits for the last samples.
    private let samplesQueue = DispatchQueue(label: "tokyo.jamie.Yakku.Microphone.samples", qos: .userInitiated)
    // The rest is only used on the queue.
    private var chosenUID = ""
    private var capture: InputCapture?
    private var inputs = Inputs()
    /// The input in use.
    private var running: InputDevice?
    private var state: State?
    /// Stops a restart that was already waiting from turning the microphone back on.
    private var isStopped = false

    /// Which input is in use, and what is wrong with that.
    struct State: Equatable {
        /// Nil when nothing is being recorded.
        var input: String?
        /// Set when that is not the chosen input, or when there is none.
        var problem: String?
        var isAllowed = true

        /// `chosen` is the name of the chosen input, or nil to follow the system. With `isOnlySource` there are no
        /// captions at all without it.
        init(chosen: String?, running: InputDevice?, wasChosen: Bool, systemDefault: InputDevice?, isOnlySource: Bool = false) {
            input = running?.name
            let consequence = isOnlySource ? "Nothing is being transcribed." : "What you say isn’t included."
            if let chosen {
                guard !wasChosen else { return }
                problem = "\(chosen) isn’t available. "
                    + (running.map { "Using \($0.name) instead." } ?? consequence)
            } else if running == nil {
                problem = (systemDefault.map { "\($0.name) isn’t available. " } ?? "No microphone is connected. ")
                    + consequence
            }
        }

        /// Without permission.
        init(notAllowed problem: String) {
            self.problem = problem
            isAllowed = false
        }
    }

    /// What there is to record from.
    private struct Inputs: Equatable {
        var connected: [InputDevice] = []
        var systemDefault: InputDevice?

        static var now: Inputs { Inputs(connected: InputDevice.connected, systemDefault: InputDevice.systemDefault) }
    }

    private struct Unavailable: LocalizedError {
        let errorDescription: String?
    }

    /// Only fails without permission. Without an input it waits for one to be connected.
    init(isOnlySource: Bool) throws {
        self.isOnlySource = isOnlySource
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw Unavailable(errorDescription:
                (isOnlySource ? "Yakku can’t use the microphone." : "Your microphone isn’t included.")
                    + " Allow it in System Settings › Privacy & Security › Microphone.")
        }
        (audio, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (states, stateContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        queue.sync { start() }
        deviceObservers = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map {
            CoreAudioObserver($0, on: queue) { [weak self] in self?.inputsChanged() }
        }
    }

    // Not through the queue, which may be what releases this.
    deinit { tearDown() }

    func stop() { queue.sync { tearDown() } }

    private func tearDown() {
        guard !isStopped else { return }
        isStopped = true
        deviceObservers = []
        capture = nil
        continuation.finish()
        stateContinuation.finish()
    }

    /// Moves to the system default when the chosen input is disconnected, and back when it returns.
    private func inputsChanged() {
        let now = Inputs.now
        // Other changes to the system's list do not matter.
        guard !isStopped, now != inputs else { return }
        let wanted = InputDevice.chosen(chosenUID, from: now.connected) ?? now.systemDefault
        if wanted == nil || wanted != running || capture?.isRunning != true { start() } else { inputs = now }
    }

    /// An input that has only just been connected may need a moment, so it tries a few times before giving up.
    private func start(attempts: Int = 4) {
        guard !isStopped else { return }
        chosenUID = InputDevice.storedUID
        inputs = .now
        let chosen = InputDevice.chosen(chosenUID, from: inputs.connected)
        running = nil
        // Closed first, because the next one may be the same device.
        capture = nil
        if let chosen, (try? start(from: chosen)) != nil {
            running = chosen
        } else if let systemDefault = inputs.systemDefault, (try? start(from: systemDefault)) != nil {
            // Better than nothing.
            running = systemDefault
        }
        if running == nil, attempts > 1, chosen != nil || inputs.systemDefault != nil {
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, running == nil else { return }
                start(attempts: attempts - 1)
            }
            return
        }
        let storedName = UserDefaults.standard.string(forKey: InputDevice.chosenNameKey)
        report(State(
            chosen: chosenUID.isEmpty ? nil : chosen?.name ?? storedName ?? "Your microphone",
            running: running, wasChosen: running != nil && running == chosen, systemDefault: inputs.systemDefault,
            isOnlySource: isOnlySource
        ))
    }

    private func report(_ state: State) {
        guard state != self.state else { return }
        self.state = state
        stateContinuation.yield(state)
    }

    private func start(from device: InputDevice) throws {
        let continuation = continuation
        capture = try InputCapture(device: device.id, control: queue, samples: samplesQueue) {
            continuation.yield(CapturedAudio(samples: $0))
        }
    }
}

/// Reads one input device until it is released.
private final class InputCapture: @unchecked Sendable {
    private let device: AudioDeviceID
    private let converter: Converter
    private var ioProc: AudioDeviceIOProcID?
    private var formatObserver: CoreAudioObserver?

    /// Only used on the samples queue.
    private final class Converter: @unchecked Sendable {
        var resampler: Resampler?
    }

    init(
        device: AudioDeviceID, control: DispatchQueue, samples: DispatchQueue,
        onSamples: @escaping @Sendable ([Float]) -> Void
    ) throws {
        self.device = device
        let converter = Converter()
        self.converter = converter
        guard let stream = device.readObjectIDs(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).first,
              let resampler = Self.resampler(for: stream)
        else { throw CoreAudioError(message: "Couldn’t read the microphone’s format", status: kAudioHardwareUnspecifiedError) }
        converter.resampler = resampler

        try CoreAudioError.check(
            AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, samples) { _, input, _, _, _ in
                // The first stream only. A device can have more, but the format is of this one.
                guard input.pointee.mNumberBuffers > 0 else { return }
                var first = AudioBufferList(mNumberBuffers: 1, mBuffers: input.pointee.mBuffers)
                if let samples = converter.resampler?.convert(&first), !samples.isEmpty { onSamples(samples) }
            },
            "Couldn’t read from the microphone"
        )
        // Without closing the device, because that can change the format again.
        formatObserver = CoreAudioObserver(kAudioStreamPropertyVirtualFormat, of: stream, on: control) {
            samples.async { converter.resampler = Self.resampler(for: stream) }
        }
        let status = AudioDeviceStart(device, ioProc)
        guard status == noErr else {
            close()
            throw CoreAudioError(message: "Couldn’t start the microphone", status: status)
        }
    }

    deinit { close() }

    var isRunning: Bool { device.read(kAudioDevicePropertyDeviceIsRunning, initial: UInt32(0)) == 1 }

    private func close() {
        guard let ioProc else { return }
        AudioDeviceStop(device, ioProc)
        AudioDeviceDestroyIOProcID(device, ioProc)
        self.ioProc = nil
    }

    private static func resampler(for stream: AudioStreamID) -> Resampler? {
        guard var format = stream.read(kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription()),
              format.mSampleRate > 0, format.mChannelsPerFrame > 0
        else { return nil }
        // Required for more than two channels.
        let layout = format.mChannelsPerFrame > 2
            ? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | format.mChannelsPerFrame) : nil
        return AVAudioFormat(streamDescription: &format, channelLayout: layout)
            .flatMap { Resampler(from: $0, sampleRate: AppAudioTap.sampleRate) }
    }
}

/// The input in use when captions were paused, to notice when a resume uses another one.
struct InputBeforePause {
    let input: String
    /// The UID of the chosen one, empty to follow the system.
    let chosen: String

    /// The name of the new input. Nil when it was chosen during the pause, or when there is a warning about it already.
    func replacement(in state: Microphone.State, chosen: String) -> String? {
        guard let input = state.input, state.problem == nil, input != self.input, chosen == self.chosen else { return nil }
        return input
    }
}
