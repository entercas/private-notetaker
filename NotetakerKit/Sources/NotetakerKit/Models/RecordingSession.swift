import Foundation

public struct RecordingSession: Identifiable, Codable, Equatable, Hashable {
    public let id: UUID
    public var title: String
    public let createdAt: Date
    public var duration: TimeInterval
    /// File name (not full path) of the audio file inside `SessionStore.recordingsDirectory`.
    public var audioFileName: String
    /// nil = not yet transcribed. Decoded as nil from pre-Phase-3 JSON.
    public var transcript: [TranscriptSegment]?
    /// nil = notes never generated. Decoded as nil from pre-Phase-7 JSON.
    public var notes: MeetingNotes?
    /// true = the user asked for notes but the request hasn't succeeded yet
    /// (summarizer VM unreachable, app quit mid-request). Persisted so the
    /// offline queue can resume on the next launch.
    public var notesPending: Bool?
    /// true = the user renamed this session manually; auto-titling from
    /// generated notes must never overwrite it.
    public var userRenamed: Bool?

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = .now,
        duration: TimeInterval,
        audioFileName: String,
        transcript: [TranscriptSegment]? = nil,
        notes: MeetingNotes? = nil,
        notesPending: Bool? = nil,
        userRenamed: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.audioFileName = audioFileName
        self.transcript = transcript
        self.notes = notes
        self.notesPending = notesPending
        self.userRenamed = userRenamed
    }
}
