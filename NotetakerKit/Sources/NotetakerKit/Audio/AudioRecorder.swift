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
    @Published public private(set) var isPaused = false
    @Published public private(set) var elapsed: TimeInterval = 0
    /// Normalized input level in 0...1, for the level meter.
    @Published public private(set) var level: Float = 0
    /// Name of the input device audio is being captured from, so the UI can
    /// make a wrong-device situation (e.g. a Bluetooth headset's mic) visible
    /// instead of silently producing a near-empty recording.
    @Published public private(set) var inputDeviceName: String?

    public private(set) var currentFileURL: URL?

    /// When set before start(), receives every captured buffer for
    /// incremental transcription. The tap captures it at install time, so it
    /// must be assigned before recording begins.
    public var liveTranscriber: LiveTranscriber?

    /// Set when the recorder had to stop itself (e.g. an audio route change
    /// it couldn't recover from) so the UI can finalize the partial recording
    /// and explain what happened.
    @Published public private(set) var interruptionMessage: String?

    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var timer: Timer?
    private var startDate: Date?
    #if os(iOS)
    private let liveActivity = RecordingActivityController()
    #endif
    /// Elapsed recording time banked across pauses; `elapsed` is this plus
    /// the time since the current segment's `startDate`.
    private var accumulated: TimeInterval = 0
    private var routeChangeObserver: (any NSObjectProtocol)?
    private var interruptionObserver: (any NSObjectProtocol)?
    private var engineConfigObserver: (any NSObjectProtocol)?
    private var mediaLostObserver: (any NSObjectProtocol)?
    private var mediaResetObserver: (any NSObjectProtocol)?
    /// True when the session was paused by an interruption (call, Siri, etc.)
    /// so the interrupted-ended handler knows to attempt a resume.
    private var pausedByInterruption = false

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

        interruptionMessage = nil

        #if os(iOS)
        // .allowBluetooth enables HFP so Bluetooth headset mics (AirPods) are
        // eligible inputs. .allowBluetoothA2DP is deliberately omitted: A2DP
        // is an output-only profile with no microphone channel, so it does
        // nothing for a record-only session. The session must be active
        // BEFORE the engine's input format is read below, or the route (and
        // thus the format) may not reflect the Bluetooth device.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default, options: [.allowBluetooth])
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

            try installTap(on: input, format: format, writingTo: file)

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
        accumulated = 0
        elapsed = 0
        isRecording = true
        isPaused = false
        #if os(iOS)
        liveActivity.recordingStarted()
        #endif

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.startDate else { return }
                self.elapsed = self.accumulated + Date.now.timeIntervalSince(start)
            }
        }

        #if os(iOS)
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleRouteChange()
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleInterruption(notification)
            }
        }
        // Media services lost/reset: the audio daemon crashed. The engine is
        // invalid — stop cleanly and tell the user what happened.
        mediaLostObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereLostNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleMediaServicesLost()
            }
        }
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleMediaServicesLost()
            }
        }
        #endif

        // Engine config change fires on both iOS and macOS when the hardware
        // sample rate is renegotiated independently of a route change. The
        // engine stops automatically but the tap stays "installed" on a dead
        // engine — restart it in the new format to keep writing.
        engineConfigObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleEngineConfigChange()
            }
        }
    }

    /// Pauses capture without finalizing the file: the engine stops rendering
    /// (no audio is written) but the tap and file stay in place so resume()
    /// continues the same recording.
    public func pause() {
        guard isRecording, !isPaused else { return }
        if let start = startDate {
            accumulated += Date.now.timeIntervalSince(start)
        }
        startDate = nil
        engine.pause()
        isPaused = true
        level = 0
        #if os(iOS)
        liveActivity.recordingPaused(elapsed: accumulated)
        #endif
    }

    public func resume() throws {
        guard isRecording, isPaused else { return }
        try engine.start()
        startDate = .now
        isPaused = false
        #if os(iOS)
        liveActivity.recordingResumed(elapsed: accumulated)
        #endif
    }

    /// Stops recording and returns the final duration. Safe to call in any
    /// state, including after a start() that failed midway — every teardown
    /// step below is a no-op when nothing is installed or running.
    @discardableResult
    public func stop() -> TimeInterval {
        if let start = startDate {
            elapsed = accumulated + Date.now.timeIntervalSince(start)
        } else if isPaused {
            elapsed = accumulated
        }

        teardownEngine()

        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
            self.routeChangeObserver = nil
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        if let engineConfigObserver {
            NotificationCenter.default.removeObserver(engineConfigObserver)
            self.engineConfigObserver = nil
        }
        if let mediaLostObserver {
            NotificationCenter.default.removeObserver(mediaLostObserver)
            self.mediaLostObserver = nil
        }
        if let mediaResetObserver {
            NotificationCenter.default.removeObserver(mediaResetObserver)
            self.mediaResetObserver = nil
        }
        pausedByInterruption = false

        timer?.invalidate()
        timer = nil
        startDate = nil
        accumulated = 0
        isRecording = false
        isPaused = false
        level = 0
        inputDeviceName = nil
        #if os(iOS)
        liveActivity.recordingStopped()
        #endif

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

    /// Installs the recording tap. The tap always runs in the input's live
    /// hardware format (anything else is the -10877 crash); when that format
    /// differs from the file's (a route switched mid-recording), buffers are
    /// converted so writes still match the file's processing format.
    private func installTap(on input: AVAudioInputNode, format: AVAudioFormat, writingTo file: AVAudioFile) throws {
        let fileFormat = file.processingFormat
        let converter: AVAudioConverter?
        if format == fileFormat {
            converter = nil
        } else {
            guard let created = AVAudioConverter(from: format, to: fileFormat) else {
                throw RecorderError.inputUnavailable(deviceName: inputDeviceName)
            }
            converter = created
        }

        // Captured once on the main actor; the tap closure runs on the
        // render thread and must not touch main-actor properties.
        let live = liveTranscriber
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            let writeBuffer: AVAudioPCMBuffer
            if let converter {
                guard let converted = Self.convert(buffer, with: converter, to: fileFormat) else { return }
                writeBuffer = converted
            } else {
                writeBuffer = buffer
            }
            try? file.write(from: writeBuffer)
            live?.ingest(buffer)
            let level = Self.normalizedLevel(of: buffer)
            Task { @MainActor in
                self?.level = level
            }
        }
    }

    /// Converts one tap buffer to the file's format (sample rate / channel
    /// layout). Runs on the tap's render thread; the converter is used
    /// serially from that single thread.
    nonisolated static func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            return nil
        }
        var fed = false
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard conversionError == nil, output.frameLength > 0 else { return nil }
        return output
    }

    #if os(iOS)
    /// Phone calls, Siri, and other apps taking the audio session fire this.
    /// On .began: pause cleanly so the file is in a consistent state.
    /// On .ended: resume automatically if the system says it's safe to, or
    /// leave paused (the user can resume manually) if it's not.
    private func handleInterruption(_ notification: Notification) {
        guard isRecording,
              let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        switch type {
        case .began:
            if !isPaused {
                pause()
                pausedByInterruption = true
            }
        case .ended:
            guard pausedByInterruption else { return }
            pausedByInterruption = false
            let optionBits = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionBits)
            guard options.contains(.shouldResume) else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                try resume()
            } catch {
                // Couldn't reclaim the session — leave paused rather than
                // erroring out; the user can resume or stop manually.
            }
        @unknown default:
            break
        }
    }

    /// The OS audio daemon crashed (mediaServicesWereLost) or recovered
    /// (mediaServicesWereReset). In either case the engine is invalid —
    /// stop cleanly so the partial file is flushed and the user isn't left
    /// in a stuck recording state.
    private func handleMediaServicesLost() {
        guard isRecording else { return }
        stop()
        interruptionMessage = "Recording stopped: iOS audio services were interrupted by the system. Your recording up to this point has been saved."
    }

    /// Route changes (AirPods connecting/disconnecting, cable unplugged)
    /// change the input node's hardware format, which invalidates the
    /// running tap. Reinstall it in the new format — converting into the
    /// already-open file — instead of crashing or recording silence. If the
    /// new route is unusable, end the recording cleanly and tell the UI.
    private func handleRouteChange() {
        inputDeviceName = Self.currentInputDeviceName()
        guard isRecording else { return }
        do {
            try restartTapForNewRoute()
        } catch {
            stop()
            interruptionMessage = "Recording stopped: the audio input changed and could not be resumed. \(error.localizedDescription)"
        }
    }

    #endif

    /// Restarts the tap in the current hardware format, converting into the
    /// already-open file. Called after both route changes and engine config
    /// changes on iOS and macOS.
    private func restartTapForNewRoute() throws {
        guard let file else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        engine.stop()

        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecorderError.inputUnavailable(deviceName: inputDeviceName)
        }

        try installTap(on: input, format: format, writingTo: file)
        engine.prepare()
        // While paused, leave the engine stopped — resume() starts it.
        // Starting here would silently un-pause capture on a route change.
        if !isPaused {
            try engine.start()
        }
    }

    /// Hardware sample rate changed without a route change — the engine
    /// stopped automatically. Restart the tap in the new format so recording
    /// continues without the user noticing. Runs on both iOS and macOS.
    private func handleEngineConfigChange() {
        guard isRecording else { return }
        do {
            try restartTapForNewRoute()
        } catch {
            stop()
            interruptionMessage = "Recording stopped: the audio hardware configuration changed and could not be resumed."
        }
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
