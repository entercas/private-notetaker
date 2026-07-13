import Foundation

/// Structured notes returned by the user's summarizer VM
/// (services/summarizer/main.py). Persisted in the encrypted session store.
public struct MeetingNotes: Codable, Equatable, Hashable {
    public var summary: String
    public var keyPoints: [String]
    public var actionItems: [String]
    /// Model-generated 2–4 word meeting title. Optional: older summarizer
    /// deployments (and notes saved before this field existed) omit it.
    public var title: String?

    public init(summary: String, keyPoints: [String], actionItems: [String], title: String? = nil) {
        self.summary = summary
        self.keyPoints = keyPoints
        self.actionItems = actionItems
        self.title = title
    }
}
