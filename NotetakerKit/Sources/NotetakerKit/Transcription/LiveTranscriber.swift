import AVFoundation
import Foundation
import WhisperKit

// Live transcription: audio is transcribed incrementally WHILE it is being
// recorded, so a meeting-length transcript is ready moments after Stop.
// This is also what makes screen-off work end-to-end — the active recording
// session legitimately keeps the app running in the background, and the
// transcription rides along inside it (no post-hoc multi-minute job for iOS
// to suspend).
//
// Same privacy envelope as everything else: samples come from the recording
// tap, inference is on-device WhisperKit, nothing leaves the process.
//
// @unchecked Sendable: the converter state is touched only by the audio
// render thread (serial by contract), and all shared mutable state lives in
// the internal actor.
public final class LiveTranscriber: @unchecked Sendable {
    public typealias KitProvider = @Sendable () async throws -> WhisperKit

    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
    )!

    private let accumulator: Accumulator

    // Render-thread-only state.
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    public init(
        kitProvider: @escaping KitProvider,
        onUpdate: @escaping @MainActor @Sendable ([TranscriptSegment]) -> Void
    ) {
        accumulator = Accumulator(kitProvider: kitProvider, onUpdate: onUpdate)
    }

    /// Called from the recording tap with hardware-format buffers. Converts
    /// to 16 kHz mono and hands off; must stay cheap (render thread).
    func ingest(_ buffer: AVAudioPCMBuffer) {
        if converter == nil || converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.targetFormat)
            converterInputFormat = buffer.format
        }
        guard
            let converter,
            let converted = AudioRecorder.convert(buffer, with: converter, to: Self.targetFormat),
            let channel = converted.floatChannelData
        else { return }
        let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(converted.frameLength)))
        let accumulator = accumulator
        Task { await accumulator.append(samples) }
    }

    /// Flushes the remaining tail and returns the full transcript. Empty
    /// means live transcription never got going (model unavailable) — the
    /// caller falls back to post-hoc transcription.
    public func finish() async -> [TranscriptSegment] {
        await accumulator.finish()
    }
}

private actor Accumulator {
    private static let sampleRate = 16_000.0
    /// Transcribe roughly every 25 s of audio.
    private static let flushThreshold = Int(25 * sampleRate)
    /// Ignore tails shorter than this — Whisper needs real signal.
    private static let minimumChunk = Int(1 * sampleRate)
    /// If the model never becomes ready (still downloading), stop buffering
    /// at 15 min (~72 MB) and let the post-hoc path handle the recording.
    private static let abandonThreshold = Int(15 * 60 * sampleRate)

    private let kitProvider: LiveTranscriber.KitProvider
    private let onUpdate: @MainActor @Sendable ([TranscriptSegment]) -> Void

    private var buffer: [Float] = []
    private var consumedSamples = 0
    private var segments: [TranscriptSegment] = []
    private var transcribing = false
    private var abandoned = false
    /// Any lost chunk poisons the result: a transcript with silent holes is
    /// worse than falling back to post-hoc transcription of the full file.
    private var chunkFailed = false

    init(
        kitProvider: @escaping LiveTranscriber.KitProvider,
        onUpdate: @escaping @MainActor @Sendable ([TranscriptSegment]) -> Void
    ) {
        self.kitProvider = kitProvider
        self.onUpdate = onUpdate
    }

    func append(_ samples: [Float]) {
        guard !abandoned else { return }
        buffer.append(contentsOf: samples)
        if buffer.count > Self.abandonThreshold, consumedSamples == 0 {
            abandoned = true
            buffer.removeAll()
            return
        }
        if buffer.count >= Self.flushThreshold, !transcribing {
            Task { await self.flush() }
        }
    }

    func finish() async -> [TranscriptSegment] {
        while transcribing {
            try? await Task.sleep(for: .milliseconds(100))
        }
        await flush()
        while transcribing {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return (abandoned || chunkFailed) ? [] : segments
    }

    private func flush() async {
        guard !transcribing, !abandoned, buffer.count >= Self.minimumChunk else { return }
        transcribing = true
        defer { transcribing = false }

        let chunk = buffer
        buffer.removeAll(keepingCapacity: true)
        let offset = Double(consumedSamples) / Self.sampleRate
        consumedSamples += chunk.count

        do {
            let kit = try await kitProvider()
            let results = try await kit.transcribe(
                audioArray: chunk,
                decodeOptions: DecodingOptions(skipSpecialTokens: true)
            )
            let new = results
                .flatMap(\.segments)
                .map { segment in
                    TranscriptSegment(
                        text: TranscriptionService.cleanedText(segment.text),
                        start: TimeInterval(segment.start) + offset,
                        end: TimeInterval(segment.end) + offset
                    )
                }
                .filter { !$0.text.isEmpty }
                .sorted { $0.start < $1.start }
            segments.append(contentsOf: new)
            let snapshot = segments
            let callback = onUpdate
            await MainActor.run { callback(snapshot) }
        } catch {
            chunkFailed = true
        }
    }
}
