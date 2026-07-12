import Foundation

/// A run of consecutive transcript segments attributed to one speaker.
/// Computed from segments on the fly — only the per-segment `speaker`
/// labels are persisted.
public struct SpeakerTurn: Identifiable, Equatable {
    /// Stable across recomputation: the first segment's id.
    public let id: UUID
    public let speaker: String
    public let segments: [TranscriptSegment]

    public var start: TimeInterval { segments.first?.start ?? 0 }
    public var end: TimeInterval { segments.last?.end ?? 0 }
    public var text: String { segments.map(\.text).joined(separator: " ") }
    public var segmentIDs: Set<UUID> { Set(segments.map(\.id)) }
}

// Diarization v1 (per docs/BUILD_PLAN.md): a pure timing heuristic. Silence
// gaps between WhisperKit segments mark *potential* speaker-turn boundaries;
// every turn defaults to one speaker and the user reassigns labels manually.
// This is not voice-based diarization — v2 may add on-device speaker-
// embedding clustering (never a cloud diarization API; see CLAUDE.md).
public enum Diarizer {
    /// Silence between segments (seconds) treated as a potential turn boundary.
    public static let turnGapThreshold: TimeInterval = 1.0

    public static let defaultSpeaker = "Speaker 1"

    public static func label(for segment: TranscriptSegment) -> String {
        segment.speaker ?? defaultSpeaker
    }

    /// Splits segments into turns at silence gaps ≥ `turnGapThreshold` and
    /// wherever the (user-assigned) speaker label changes.
    public static func turns(from segments: [TranscriptSegment]) -> [SpeakerTurn] {
        let sorted = segments.sorted { $0.start < $1.start }
        var turns: [SpeakerTurn] = []
        var current: [TranscriptSegment] = []

        func flush() {
            guard let first = current.first else { return }
            turns.append(SpeakerTurn(id: first.id, speaker: label(for: first), segments: current))
            current = []
        }

        for segment in sorted {
            if let previous = current.last {
                let gap = segment.start - previous.end
                if gap >= turnGapThreshold || label(for: segment) != label(for: previous) {
                    flush()
                }
            }
            current.append(segment)
        }
        flush()
        return turns
    }

    /// Distinct speakers in order of first appearance.
    public static func speakers(in segments: [TranscriptSegment]) -> [String] {
        var seen: [String] = []
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let name = label(for: segment)
            if !seen.contains(name) {
                seen.append(name)
            }
        }
        return seen
    }
}
