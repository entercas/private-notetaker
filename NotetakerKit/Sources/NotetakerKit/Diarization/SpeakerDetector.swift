import Foundation
import FluidAudio

// Phase B: voice-based speaker diarization, fully on-device via FluidAudio
// (pyannote-style CoreML models on the Neural Engine). The audio file is
// read locally and never transmitted.
//
// Network policy (see CLAUDE.md / docs/NETWORK_AUDIT.md): the one-time model
// download from Hugging Face is the ONLY permitted network access here.
// Unlike WhisperKit, FluidAudio makes no hub calls once models are cached —
// and as a backstop, ModelHub.offlineMode is switched on whenever the cache
// is complete, which makes any unexpected network attempt throw instead.
public final class SpeakerDetector {
    public static let enabledDefaultsKey = "speakerDetectionEnabled"

    /// User toggle in settings; on by default.
    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true
    }

    /// True when all diarization model files are cached locally, meaning
    /// detection requires zero network access. Mirrors the candidate cache
    /// layouts FluidAudio itself probes.
    public static var modelsDownloaded: Bool {
        let base = OfflineDiarizerModels.defaultModelsDirectory()
        let candidates = [
            base,
            base.appendingPathComponent("speaker-diarization", isDirectory: true),
            base.appendingPathComponent("speaker-diarization-coreml", isDirectory: true),
        ]
        return candidates.contains { directory in
            ModelNames.OfflineDiarizer.requiredModels.allSatisfy { file in
                FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path)
            }
        }
    }

    private let manager = OfflineDiarizerManager()
    private var prepared = false

    public init() {}

    /// Diarizes the recording and returns the transcript segments with
    /// "Speaker N" labels assigned by voice. Throws on model or audio
    /// failures — callers treat that as non-fatal and keep the unlabeled
    /// transcript.
    public func labelSpeakers(
        in segments: [TranscriptSegment],
        audioURL: URL
    ) async throws -> [TranscriptSegment] {
        if !prepared {
            ModelHub.offlineMode = Self.modelsDownloaded
            try await manager.prepareModels()
            prepared = true
        }
        let result = try await manager.process(audioURL)
        return Self.apply(result.segments, to: segments)
    }

    /// Maps diarized clusters onto transcript segments by maximum time
    /// overlap. Cluster ids ("S1", "S2", …) become "Speaker N" in order of
    /// first appearance; segments with no overlapping speech keep their
    /// existing label.
    static func apply(
        _ voiceSegments: [TimedSpeakerSegment],
        to segments: [TranscriptSegment]
    ) -> [TranscriptSegment] {
        guard !voiceSegments.isEmpty else { return segments }

        var names: [String: String] = [:]
        for voice in voiceSegments.sorted(by: { $0.startTimeSeconds < $1.startTimeSeconds })
        where names[voice.speakerId] == nil {
            names[voice.speakerId] = "Speaker \(names.count + 1)"
        }

        let byCluster = Dictionary(grouping: voiceSegments) { $0.speakerId }
        return segments.map { segment in
            var labeled = segment
            let overlaps = byCluster.mapValues { cluster in
                cluster.reduce(0.0) { $0 + overlap(segment, $1) }
            }
            if let best = overlaps.max(by: { $0.value < $1.value }), best.value > 0 {
                labeled.speaker = names[best.key]
            }
            return labeled
        }
    }

    private static func overlap(_ segment: TranscriptSegment, _ voice: TimedSpeakerSegment) -> Double {
        let start = Swift.max(segment.start, Double(voice.startTimeSeconds))
        let end = Swift.min(segment.end, Double(voice.endTimeSeconds))
        return Swift.max(0, end - start)
    }
}
