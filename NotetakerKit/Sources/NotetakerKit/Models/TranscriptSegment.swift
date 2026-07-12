import Foundation

public struct TranscriptSegment: Codable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval
    /// nil = never labeled; resolved to `Diarizer.defaultSpeaker`. Optional so
    /// pre-Phase-5 transcripts decode unchanged (single-speaker default).
    public var speaker: String?

    public init(
        id: UUID = UUID(),
        text: String,
        start: TimeInterval,
        end: TimeInterval,
        speaker: String? = nil
    ) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
        self.speaker = speaker
    }
}
