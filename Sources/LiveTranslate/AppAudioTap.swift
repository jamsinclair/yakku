import AVFoundation
import CoreAudio

/// 16 kHz mono samples, and when the last of them was captured, in seconds since the Mac started.
struct CapturedAudio: Sendable {
    let samples: [Float]
    var end = CapturedAudio.now

    /// Also counts the time asleep, because the Mac may be closed during a pause.
    static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
}

/// Captures what a set of processes, or the whole Mac, is playing, as 16 kHz mono samples. The sound stays audible.
///
/// A process tap cannot be read directly: it has to sit inside a private aggregate device. That stops for good when the
/// sound output goes away, for example when headphones are turned off, so it is made again for the new output.
final class AppAudioTap: @unchecked Sendable {
    static let sampleRate = 16_000.0

    let audio: AsyncStream<CapturedAudio>

    private let continuation: AsyncStream<CapturedAudio>.Continuation
    private let queue = DispatchQueue(label: "tokyo.jamie.Yakku.AppAudioTap", qos: .userInitiated)
    private let control = DispatchQueue(label: "tokyo.jamie.Yakku.AppAudioTap.control", qos: .userInitiated)
    private var outputObserver: CoreAudioObserver?
    // The rest is only used on the control queue.
    private let description: CATapDescription
    /// Stops a restart that was already waiting from listening again.
    private var isStopped = false
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    /// Without processes it captures everything.
    init(processes: [AudioObjectID]?) throws {
        (audio, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        description = processes.map { CATapDescription(monoMixdownOfProcesses: $0) }
            ?? CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "Yakku"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        do {
            try control.sync { try start() }
        } catch {
            stop()
            throw error
        }
        outputObserver = CoreAudioObserver(kAudioHardwarePropertyDefaultOutputDevice, on: control) { [weak self] in
            self?.restart()
        }
    }

    // Not through the queue, which may be what releases this.
    deinit { tearDown() }

    /// Follows an app whose helper processes come and go while we are listening.
    func update(processes: [AudioObjectID]) throws {
        try control.sync {
            guard processes != description.processes else { return }
            description.processes = processes
            // Between two attempts to restart there is no tap. The next one gets these processes.
            guard tap != kAudioObjectUnknown else { return }
            var address = AudioObjectPropertyAddress(kAudioTapPropertyDescription)
            var value = Unmanaged.passUnretained(description)
            try CoreAudioError.check(
                AudioObjectSetPropertyData(tap, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value),
                "Couldn’t follow the app’s audio"
            )
        }
    }

    func stop() { control.sync { tearDown() } }

    private func tearDown() {
        guard !isStopped else { return }
        isStopped = true
        close()
        continuation.finish()
    }

    /// A new output may need a moment, so it keeps trying. The caption window says so when nothing arrives.
    private func restart() {
        guard !isStopped else { return }
        close()
        do {
            description.uuid = UUID()
            try start()
        } catch {
            close()
            control.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, device == kAudioObjectUnknown else { return }
                restart()
            }
        }
    }

    private func close() {
        if device != kAudioObjectUnknown {
            if let ioProc {
                AudioDeviceStop(device, ioProc)
                AudioDeviceDestroyIOProcID(device, ioProc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
        }
        ioProc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func start() throws {
        try CoreAudioError.check(AudioHardwareCreateProcessTap(description, &tap), "Couldn’t listen to the app")

        guard var streamFormat = tap.read(kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()),
              let inputFormat = AVAudioFormat(streamDescription: &streamFormat),
              let resampler = Resampler(from: inputFormat, sampleRate: Self.sampleRate)
        else { throw CoreAudioError(message: "Couldn’t read the app’s audio format", status: kAudioHardwareUnspecifiedError) }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Yakku",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try CoreAudioError.check(
            AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device),
            "Couldn’t create the capture device"
        )

        let continuation = continuation
        try CoreAudioError.check(
            AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, queue) { _, input, _, _, _ in
                if let samples = resampler.convert(input), !samples.isEmpty {
                    continuation.yield(CapturedAudio(samples: samples))
                }
            },
            "Couldn’t read from the capture device"
        )
        try CoreAudioError.check(AudioDeviceStart(device, ioProc), "Couldn’t start capturing")
    }
}

/// Used from one queue at a time.
final class Resampler: @unchecked Sendable {
    private let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter

    init?(from input: AVAudioFormat, sampleRate: Double) {
        guard let output = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let converter = AVAudioConverter(from: input, to: output)
        else { return nil }
        self.input = input
        self.output = output
        self.converter = converter
    }

    func convert(_ buffers: UnsafePointer<AudioBufferList>) -> [Float]? {
        AVAudioPCMBuffer(pcmFormat: input, bufferListNoCopy: buffers).flatMap(convert)
    }

    func convert(_ source: AVAudioPCMBuffer) -> [Float]? {
        guard source.frameLength > 0 else { return nil }
        let capacity = (Double(source.frameLength) * output.sampleRate / input.sampleRate).rounded(.up) + 16
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(capacity))
        else { return nil }

        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = source
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in
            guard let next = pending else {
                status.pointee = .noDataNow
                return nil
            }
            pending = nil
            status.pointee = .haveData
            return next
        }
        guard error == nil, let channel = result.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(result.frameLength)))
    }
}
