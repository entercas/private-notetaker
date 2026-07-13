import Foundation

/// Structured notes returned by the user's summarizer VM
/// (services/summarizer/main.py). Persisted in the encrypted session store.
public struct MeetingNotes: Codable, Equatable, Hashable {
    public var summary: String
    public var keyPoints: [String]
    public var actionItems: [String]

    public init(summary: String, keyPoints: [String], actionItems: [String]) {
        self.summary = summary
        self.keyPoints = keyPoints
        self.actionItems = actionItems
    }
}
