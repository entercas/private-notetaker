import AVFoundation
import Foundation
import Speech
#if os(iOS)
import UIKit
#endif

// Post-hoc transcription via Apple's SpeechAnalyzer (on-device system
// model). Used for recordings that live transcription didn't cover; the
// speaker-detection pass for all recordings also runs through here.
//
// Network policy (see CLAUDE.md): the system speech model is downloaded
// once by the OS (Apple-managed asset); audio files are read locally and
// never transmitted.
@MainActor
public final class TranscriptionService: ObservableObject {
    public enum ModelState: Equatable {
        case idle
        /// One-time system speech-model download; fraction is 0...1.
        case downloading(Double)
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
    /// What speaker detection is doing right now (model download / analysis),
    /// shown in place of the generic transcribing status.
    @Published public private(set) var speakerActivity: String?

    private let speakerDetector = SpeakerDetector()

    public init() {}

    /// Transcribes the session's audio and writes the result back to `store`.
    public func transcribe(_ session: RecordingSession, in store: SessionStore) {
        guard status[session.id] != .transcribing else { return }
        status[session.id] = .transcribing
        updateIdleTimer()

        Task {
            do {
                let audioURL = try store.audioFileURL(for: session)
                var segments = try await transcribeFile(at: audioURL)

                if SpeakerDetector.isEnabled, !segments.isEmpty {
                    // Best effort: a diarization failure never fails the
                    // transcription — manual labeling remains the fallback.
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
            updateIdleTimer()
        }
    }

    /// Full-file transcription with SpeechAnalyzer.
    private func transcribeFile(at url: URL) async throws -> [TranscriptSegment] {
        let locale = await SpeechEngine.bestLocale()
        let transcriber = SpeechEngine.makeTranscriber(locale: locale)

        try await SpeechEngine.ensureAssets(for: transcriber) { fraction in
            Task { @MainActor [weak self] in
                self?.modelState = .downloading(fraction)
            }
        }
        modelState = .ready

        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        async let collected: [TranscriptSegment] = {
            var segments: [TranscriptSegment] = []
            for try await result in transcriber.results {
                if let segment = SpeechEngine.segment(from: result) {
                    segments.append(segment)
                }
            }
            return segments.sorted { $0.start < $1.start }
        }()

        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        return try await collected
    }

    /// Re-runs voice-based speaker detection on an existing transcript.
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

    /// Post-hoc jobs still take real time on long files; keep the screen
    /// awake so auto-lock can't suspend the work. Live transcription (the
    /// normal path) doesn't need this — recording holds the app active.
    private func updateIdleTimer() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = status.values.contains(.transcribing)
        #endif
    }
}
