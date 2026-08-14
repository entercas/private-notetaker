import AVFoundation
import Foundation
import Speech

// Live transcription: SpeechAnalyzer consumes tap buffers WHILE recording,
// so a meeting-length transcript is ready moments after Stop. The active
// recording session legitimately keeps the app running with the screen off,
// and the analyzer streams along inside it. All processing is on-device.
//
// @unchecked Sendable: converter state is touched only by the audio render
// thread (serial by contract); everything else is immutable or actor-hopped
// through the input stream / results task.
public final class LiveTranscriber: @unchecked Sendable {
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let collector: Collector

    /// The format the analyzer wants buffers in (nil = feed hardware format).
    private let analyzerFormat: AVAudioFormat?

    // Render-thread-only state.
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    private init(
        transcriber: SpeechTranscriber,
        analyzerFormat: AVAudioFormat?,
        onUpdate: @escaping @MainActor @Sendable ([TranscriptSegment]) -> Void
    ) {
        self.transcriber = transcriber
        self.analyzerFormat = analyzerFormat
        analyzer = SpeechAnalyzer(modules: [transcriber])
        (input, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        collector = Collector(results: transcriber.results, onUpdate: onUpdate)
    }

    /// Builds a ready-to-record live transcriber, or throws when the system
    /// model isn't usable (unsupported locale, download failure) — callers
    /// fall back to post-hoc transcription.
    public static func prepared(
        onUpdate: @escaping @MainActor @Sendable ([TranscriptSegment]) -> Void
    ) async throws -> LiveTranscriber {
        let locale = await SpeechEngine.bestLocale()
        let transcriber = SpeechEngine.makeTranscriber(locale: locale)

        // Live recording shouldn't stall behind a model download: only run
        // when assets are already installed; the post-hoc path (which shows
        // download progress) covers the first-ever transcription.
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw TranscriptionError.assetsNotInstalled
        }

        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let live = LiveTranscriber(transcriber: transcriber, analyzerFormat: format, onUpdate: onUpdate)
        try await live.analyzer.start(inputSequence: live.input)
        live.collector.start()
        return live
    }

    /// Called from the recording tap with hardware-format buffers; must stay
    /// cheap (render thread).
    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let analyzerFormat, analyzerFormat != buffer.format else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        if converter == nil || converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: analyzerFormat)
            converterInputFormat = buffer.format
        }
        guard
            let converter,
            let converted = AudioRecorder.convert(buffer, with: converter, to: analyzerFormat)
        else { return }
        continuation.yield(AnalyzerInput(buffer: converted))
    }

    /// Ends the stream, waits for the analyzer to finalize, and returns the
    /// full transcript. Empty on failure — callers fall back to post-hoc.
    public func finish() async -> [TranscriptSegment] {
        continuation.finish()
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            return []
        }
        return await collector.finish()
    }
}

/// Accumulates finalized transcriber results as they stream in.
private actor Collector {
    private let results: any Sendable
    private var segments: [TranscriptSegment] = []
    private var task: Task<Void, Never>?
    private var failed = false
    private let onUpdate: @MainActor @Sendable ([TranscriptSegment]) -> Void
    private let iterate: (Collector) async -> Void

    init<S: AsyncSequence & Sendable>(
        results: S,
        onUpdate: @escaping @MainActor @Sendable ([TranscriptSegment]) -> Void
    ) where S.Element == SpeechTranscriber.Result {
        self.results = results
        self.onUpdate = onUpdate
        self.iterate = { collector in
            do {
                for try await result in results {
                    await collector.append(result)
                }
            } catch {
                await collector.markFailed()
            }
        }
    }

    nonisolated func start() {
        Task { await self.begin() }
    }

    private func begin() {
        guard task == nil else { return }
        let iterate = iterate
        task = Task { await iterate(self) }
    }

    private func append(_ result: SpeechTranscriber.Result) {
        guard let segment = SpeechEngine.segment(from: result) else { return }
        segments.append(segment)
        let snapshot = segments
        let callback = onUpdate
        Task { @MainActor in callback(snapshot) }
    }

    private func markFailed() {
        failed = true
    }

    func finish() async -> [TranscriptSegment] {
        // The results sequence ends once the analyzer finishes; wait for
        // the reader task to drain it.
        await task?.value
        return failed ? [] : segments.sorted { $0.start < $1.start }
    }
}
