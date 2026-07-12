import Foundation
import WhisperKit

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

    private let modelVariant = "base"
    private var whisperKit: WhisperKit?
    private var loadTask: Task<WhisperKit, Error>?

    public init() {}

    /// Transcribes the session's audio and writes the result back to `store`.
    public func transcribe(_ session: RecordingSession, in store: SessionStore) {
        guard status[session.id] != .transcribing else { return }
        status[session.id] = .transcribing

        Task {
            do {
                let audioURL = try store.audioFileURL(for: session)
                let kit = try await loadedWhisperKit()
                let options = DecodingOptions(skipSpecialTokens: true)
                let results = try await kit.transcribe(audioPath: audioURL.path, decodeOptions: options)

                let segments = results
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

                var updated = session
                updated.transcript = segments
                store.update(updated)
                status[session.id] = nil
            } catch {
                status[session.id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Defense in depth behind skipSpecialTokens: strips any `<|...|>` tokens
    /// that still slip through, and maps Whisper's `[BLANK_AUDIO]` marker to
    /// empty so silent segments are dropped and the UI shows its existing
    /// "No speech detected" state.
    private static func cleanedText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<\\|[^|]*\\|>", with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "[BLANK_AUDIO]" { return "" }
        return text
    }

    /// Downloads (first run only) and loads the Whisper model exactly once,
    /// even under concurrent transcription requests.
    private func loadedWhisperKit() async throws -> WhisperKit {
        if let whisperKit {
            return whisperKit
        }
        if let loadTask {
            return try await loadTask.value
        }

        let variant = modelVariant
        let task = Task { [weak self] in
            await MainActor.run { self?.modelState = .downloading(0) }

            // Fast no-op against the local cache when the model is already
            // downloaded; otherwise this is the one-time network fetch.
            let modelFolder = try await WhisperKit.download(variant: variant) { progress in
                Task { @MainActor [weak self] in
                    self?.modelState = .downloading(progress.fractionCompleted)
                }
            }

            await MainActor.run { self?.modelState = .loading }

            let config = WhisperKitConfig(
                modelFolder: modelFolder.path,
                verbose: false,
                logLevel: .error,
                load: true,
                download: false
            )
            return try await WhisperKit(config)
        }
        loadTask = task

        do {
            let kit = try await task.value
            whisperKit = kit
            modelState = .ready
            return kit
        } catch {
            loadTask = nil
            modelState = .failed(error.localizedDescription)
            throw error
        }
    }
}
