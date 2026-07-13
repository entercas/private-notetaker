import AVFoundation
import Foundation

// Captures microphone audio via AVAudioEngine into a local CAF file.
// Constraint (see CLAUDE.md): audio never leaves the device. This type has
// no network access of any kind — it only writes to the local file URL it
// is given.
@MainActor
public final class AudioRecorder: ObservableObject {
    public enum RecorderError: LocalizedError {
        case permissionDenied
        case inputUnavailable(deviceName: String?)

        public var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "Microphone access was denied. Enable it in Settings to record."
            case let .inputUnavailable(deviceName):
                if let deviceName {
                    return "The audio input “\(deviceName)” reported no usable format. Try a different microphone or check its connection."
                }
                return "No usable audio input was found. Check that a microphone is connected."
            }
        }
    }

    @Published public private(set) var isRecording = false
    @Published public private(set) var elapsed: TimeInterval = 0
    /// Normalized input level in 0...1, for the level meter.
    @Published public private(set) var level: Float = 0
    /// Name of the input device audio is being captured from, so the UI can
    /// make a wrong-device situation (e.g. a Bluetooth headset's mic) visible
    /// instead of silently producing a near-empty recording.
    @Published public private(set) var inputDeviceName: String?

    public private(set) var currentFileURL: URL?

    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var timer: Timer?
    private var startDate: Date?

    public init() {}

    public func start(writingTo fileURL: URL) async throws {
        // Idempotent: ignore start() while a recording is already in flight.
        guard !isRecording else { return }

        // The engine must not be touched until permission is actually granted:
        // configuring it first is what produced the -10877 errors, because the
        // input node reports a dead (0 Hz) format before authorization.
        guard await Self.requestMicrophonePermission() else {
            throw RecorderError.permissionDenied
        }

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        #endif

        let input = engine.inputNode
        // A partially failed earlier start can leave a stale tap installed, and
        // installing a second tap crashes AVAudioEngine (CreateRecordingTap
        // "nullptr == Tap()" assertion). Removing a nonexistent tap is harmless.
        input.removeTap(onBus: 0)

        let deviceName = Self.currentInputDeviceName()
        inputDeviceName = deviceName

        // Use the live hardware format, not the tap-output format — mismatched
        // formats are the other source of -10877.
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            inputDeviceName = nil
            throw RecorderError.inputUnavailable(deviceName: deviceName)
        }

        do {
            let file = try AVAudioFile(forWriting: fileURL, settings: format.settings)
            self.file = file

            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                try? file.write(from: buffer)
                let level = Self.normalizedLevel(of: buffer)
                Task { @MainActor in
                    self?.level = level
                }
            }

            engine.prepare()
            try engine.start()
        } catch {
            teardownEngine()
            throw error
        }

        // Only publish "recording" once the tap and engine are both live, so a
        // failed start can never leave the UI showing a stuck recording state.
        currentFileURL = fileURL
        startDate = .now
        elapsed = 0
        isRecording = true

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.startDate else { return }
                self.elapsed = Date.now.timeIntervalSince(start)
            }
        }
    }

    /// Stops recording and returns the final duration. Safe to call in any
    /// state, including after a start() that failed midway — every teardown
    /// step below is a no-op when nothing is installed or running.
    @discardableResult
    public func stop() -> TimeInterval {
        if let start = startDate {
            elapsed = Date.now.timeIntervalSince(start)
        }

        teardownEngine()

        timer?.invalidate()
        timer = nil
        startDate = nil
        isRecording = false
        level = 0
        inputDeviceName = nil

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        return elapsed
    }

    /// Tap first, then engine, then file — releasing the file last guarantees
    /// no tap callback can write to a closed AVAudioFile.
    private func teardownEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        file = nil
    }

    /// Name of the input AVAudioEngine will capture from (the system default
    /// input). Purely informational — reading it never touches the network.
    private static func currentInputDeviceName() -> String? {
        #if os(iOS)
        return AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName
        #else
        return AVCaptureDevice.default(for: .audio)?.localizedName
        #endif
    }

    private static func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    /// RMS power of the buffer mapped from a -50...0 dB window into 0...1.
    private static func normalizedLevel(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return 0
        }
        let frameCount = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frameCount {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameCount))
        let db = 20 * log10(max(rms, .leastNonzeroMagnitude))
        let minDb: Float = -50
        guard db > minDb else { return 0 }
        return min(1, (db - minDb) / -minDb)
    }
}
