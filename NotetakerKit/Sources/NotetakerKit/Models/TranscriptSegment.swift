import Foundation

public struct TranscriptSegment: Codable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval

    public init(id: UUID = UUID(), text: String, start: TimeInterval, end: TimeInterval) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
    }
}
