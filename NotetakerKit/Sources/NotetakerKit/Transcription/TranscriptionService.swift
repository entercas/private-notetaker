import Foundation
import WhisperKit
#if os(iOS)
import UIKit
#endif

// On-device transcription via WhisperKit (CoreML Whisper).
//
// Network policy (see CLAUDE.md): the one-time model download from Hugging
// Face inside WhisperKit.download() is the ONLY permitted network access in
// this feature. Audio files are read locally and never transmitted; the
// model runs entirely on-device.
@MainActor
public final class TranscriptionService: ObservableObject {
    public enum ModelState: Equatable {
        case idle
        /// First-run model download; fraction is 0...1.
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    public enum SessionStatus: Equatable {
        case transcribing
        case failed(String)
    }

    @Published public private(set) var modelState: ModelState = .idle
    /// Per-session transcription status. Absent = not in flight; a session
    /// with a non-nil transcript is done.
    @Published public private(set) var status: [UUID: SessionStatus] = [:]
    /// Low-battery heads-up shown while heavy transcriptions are queued.
    @Published public private(set) var batteryAdvice: String?
    /// What speaker detection is doing right now (model download / analysis),
    /// shown in place of the generic transcribing status.
    @Published public private(set) var speakerActivity: String?

    private let speakerDetector = SpeakerDetector()
    private var whisperKit: WhisperKit?
    private var loadedModel: TranscriptionModel?
    private var loadTask: Task<WhisperKit, Error>?
    private var loadTaskModel: TranscriptionModel?

    public init() {}

    /// Call after the user picks a different model in settings: drops the
    /// old model and immediately downloads/loads the new one so the existing
    /// progress UI reflects the switch.
    public func modelSelectionChanged() {
        guard TranscriptionModel.selected != loadedModel || whisperKit == nil else { return }
        Task {
            // Errors surface through modelState; nothing else to do here.
            _ = try? await loadedWhisperKit()
        }
    }

    /// Transcribes the session's audio and writes the result back to `store`.
    public func transcribe(_ session: RecordingSession, in store: SessionStore) {
        guard status[session.id] != .transcribing else { return }
        status[session.id] = .transcribing
        updateBatteryAdvice()
        updateIdleTimer()

        Task {
            do {
                let audioURL = try store.audioFileURL(for: session)
                let kit = try await loadedWhisperKit()
                // VAD chunking: long recordings are split at silence and
                // decoded chunk-by-chunk instead of as one giant pass —
                // essential for meeting-length audio on iPhone.
                let options = DecodingOptions(skipSpecialTokens: true, chunkingStrategy: .vad)
                let results = try await kit.transcribe(audioPath: audioURL.path, decodeOptions: options)

                var segments = results
                    .flatMap(\.segments)
                    .map { segment in
                        TranscriptSegment(
                            text: Self.cleanedText(segment.text),
                            start: TimeInterval(segment.start),
                            end: TimeInterval(segment.end)
                        )
                    }
                    .filter { !$0.text.isEmpty }
                    .sorted { $0.start < $1.start }

                if SpeakerDetector.isEnabled, !segments.isEmpty {
                    // Best effort: a diarization failure (offline with no
                    // models, bad audio) never fails the transcription —
                    // the gap-based manual flow remains the fallback.
                    segments = await detectedSpeakers(in: segments, audioURL: audioURL) ?? segments
                }

                var updated = session
                updated.transcript = segments
                // Name the recording from its content immediately — don't
                // wait for the summarizer. Its title takes over later.
                if TitleSuggester.isEligible(updated),
                   let title = TitleSuggester.suggestedTitle(from: segments) {
                    updated.title = title
                }
                store.update(updated)
                status[session.id] = nil
            } catch {
                status[session.id] = .failed(error.localizedDescription)
            }
            if !status.values.contains(.transcribing) {
                batteryAdvice = nil
            }
            updateIdleTimer()
        }
    }

    /// Transcribing a long recording takes minutes; if the screen auto-locks
    /// meanwhile, iOS suspends the app and the work silently dies. Keep the
    /// screen awake while any transcription is in flight.
    private func updateIdleTimer() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = status.values.contains(.transcribing)
        #endif
    }

    /// The loaded (or loading) WhisperKit instance for the selected model —
    /// used by LiveTranscriber so live and post-hoc transcription share one
    /// model in memory.
    func warmedKit() async throws -> WhisperKit {
        try await loadedWhisperKit()
    }

    /// Re-runs voice-based speaker detection on an existing transcript (e.g.
    /// recordings transcribed before Phase B, or after correcting a bad run).
    /// Overwrites current speaker labels on success.
    public func detectSpeakers(for session: RecordingSession, in store: SessionStore) {
        guard let transcript = session.transcript, !transcript.isEmpty else { return }
        guard status[session.id] != .transcribing else { return }
        status[session.id] = .transcribing
        updateIdleTimer()

        Task {
            do {
                let audioURL = try store.audioFileURL(for: session)
                if let labeled = await detectedSpeakers(in: transcript, audioURL: audioURL) {
                    // Re-fetch in case the session changed during analysis.
                    if var updated = store.sessions.first(where: { $0.id == session.id }) {
                        updated.transcript = labeled
                        store.update(updated)
                    }
                    status[session.id] = nil
                } else {
                    status[session.id] = .failed("Speaker detection failed. Check your connection if the models haven't been downloaded yet.")
                }
            } catch {
                status[session.id] = .failed(error.localizedDescription)
            }
            updateIdleTimer()
        }
    }

    /// Runs the detector with user-facing activity states; nil on failure.
    private func detectedSpeakers(in segments: [TranscriptSegment], audioURL: URL) async -> [TranscriptSegment]? {
        speakerActivity = SpeakerDetector.modelsDownloaded
            ? "Identifying speakers…"
            : "Downloading speaker detection models (one-time)…"
        defer { speakerActivity = nil }
        do {
            return try await speakerDetector.labelSpeakers(in: segments, audioURL: audioURL)
        } catch {
            return nil
        }
    }

    private func updateBatteryAdvice() {
        let model = TranscriptionModel.selected
        guard model.isLarge, let level = BatteryStatus.dischargingLevel(), level < 0.3 else { return }
        batteryAdvice = "Battery at \(Int(level * 100))% — the \(model.displayName) model uses significant power. Consider plugging in."
    }

    /// Defense in depth behind skipSpecialTokens: strips any `<|...|>` tokens
    /// that still slip through, and maps Whisper's `[BLANK_AUDIO]` marker to
    /// empty so silent segments are dropped and the UI shows its existing
    /// "No speech detected" state.
    nonisolated static func cleanedText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<\\|[^|]*\\|>", with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "[BLANK_AUDIO]" { return "" }
        return text
    }

    /// Downloads (first use of a variant only) and loads the selected Whisper
    /// model exactly once, even under concurrent transcription requests.
    /// Switching models in settings drops the previous instance and loads the
    /// newly selected one.
    private func loadedWhisperKit() async throws -> WhisperKit {
        let model = TranscriptionModel.selected
        if let whisperKit, loadedModel == model {
            return whisperKit
        }
        if let loadTask, loadTaskModel == model {
            return try await loadTask.value
        }

        // Different model than whatever is loaded/loading: start fresh.
        whisperKit = nil
        loadedModel = nil

        let task = Task { [weak self] in
            if model.isDownloaded {
                // Offline-first: the files are already on disk, so the model
                // must load with zero network access (airplane mode works).
                // WhisperKit.download() always makes a hub metadata request
                // even when cached, which is why it is bypassed entirely here.
                await MainActor.run { self?.modelState = .loading }
                do {
                    return try await Self.load(modelFolder: model.localFolderURL)
                } catch {
                    // Corrupt or partial cache that still passed the
                    // marker-file check (e.g. a weights blob truncated by an
                    // interrupted download). Wipe it and fall through to a
                    // fresh download instead of surfacing a CoreML parse
                    // error on every transcription attempt.
                    try? FileManager.default.removeItem(at: model.localFolderURL)
                }
            }

            await MainActor.run { self?.modelState = .downloading(0) }
            let modelFolder = try await WhisperKit.download(variant: model.variant) { progress in
                Task { @MainActor [weak self] in
                    self?.modelState = .downloading(progress.fractionCompleted)
                }
            }

            await MainActor.run { self?.modelState = .loading }
            return try await Self.load(modelFolder: modelFolder)
        }
        loadTask = task
        loadTaskModel = model

        do {
            let kit = try await task.value
            // Adopt the result only if no newer selection superseded this load.
            if loadTaskModel == model {
                whisperKit = kit
                loadedModel = model
                modelState = .ready
            }
            return kit
        } catch {
            if loadTaskModel == model {
                loadTask = nil
                modelState = .failed(error.localizedDescription)
            }
            throw error
        }
    }

    private static func load(modelFolder: URL) async throws -> WhisperKit {
        let config = WhisperKitConfig(
            modelFolder: modelFolder.path,
            verbose: false,
            logLevel: .error,
            load: true,
            download: false
        )
        return try await WhisperKit(config)
    }
}
