import Foundation

/// Derives a short on-device title from a transcript, so recordings get a
/// meaningful name the moment transcription finishes — without waiting for
/// (or requiring) the summarizer. When notes are generated, the summarizer's
/// title replaces this suggestion (unless the user renamed the session).
public enum TitleSuggester {
    /// Default-title prefix used by RecordingView; only sessions still
    /// carrying it (and never renamed by the user) are eligible.
    public static let defaultTitlePrefix = "Recording "

    /// Leading conversational filler that makes for a useless title opening.
    private static let leadingFiller: Set<String> = [
        "um", "uh", "uhm", "erm", "hmm", "okay", "ok", "so", "well", "yeah",
        "yes", "hello", "hi", "hey", "alright", "right", "anyway", "like",
    ]

    /// First few meaningful words of the transcript (up to four), or nil if
    /// there isn't enough speech to name the recording from.
    public static func suggestedTitle(from segments: [TranscriptSegment]) -> String? {
        let words = segments
            .map(\.text)
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }

        let meaningful = words.drop { leadingFiller.contains($0.lowercased()) }
        let titleWords = meaningful.prefix(4)
        guard titleWords.count >= 2 else { return nil }

        var title = titleWords.joined(separator: " ")
        title = title.prefix(1).uppercased() + title.dropFirst()
        return title
    }

    /// Whether this session should receive a suggested title: still has the
    /// default date-based name and was never renamed by the user.
    public static func isEligible(_ session: RecordingSession) -> Bool {
        session.userRenamed != true && session.title.hasPrefix(defaultTitlePrefix)
    }
}
