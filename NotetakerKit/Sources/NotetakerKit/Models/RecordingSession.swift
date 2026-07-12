import Foundation

public struct RecordingSession: Identifiable, Codable, Equatable, Hashable {
    public let id: UUID
    public var title: String
    public let createdAt: Date
    public var duration: TimeInterval
    /// File name (not full path) of the audio file inside `SessionStore.recordingsDirectory`.
    public var audioFileName: String

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = .now,
        duration: TimeInterval,
        audioFileName: String
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.audioFileName = audioFileName
    }
}
