import Foundation

/// Renders a session as Markdown for sharing/export. Pure text formatting —
/// no I/O, no network.
public enum SessionExporter {
    /// Full export: title, date, notes (if any), then the speaker-labeled
    /// transcript with timestamps.
    public static func markdown(for session: RecordingSession) -> String {
        var lines: [String] = []
        lines.append("# \(session.title)")
        lines.append("")
        let date = session.createdAt.formatted(date: .long, time: .shortened)
        let duration = Duration.seconds(session.duration).formatted(.time(pattern: .minuteSecond))
        lines.append("_Recorded \(date) · \(duration)_")

        if let notesBody = notesMarkdown(for: session) {
            lines.append("")
            lines.append("## Notes")
            lines.append("")
            lines.append(notesBody)
        }

        if let transcriptBody = transcriptMarkdown(for: session) {
            lines.append("")
            lines.append("## Transcript")
            lines.append(transcriptBody)
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Just the speaker-labeled transcript — used by "Copy Transcript".
    /// nil when the session has no (non-empty) transcript.
    public static func transcriptMarkdown(for session: RecordingSession) -> String? {
        guard let transcript = session.transcript, !transcript.isEmpty else { return nil }
        var lines: [String] = []
        for turn in Diarizer.turns(from: transcript) {
            lines.append("")
            lines.append("**\(turn.speaker)** [\(timestamp(turn.start))]: \(turn.text)")
        }
        return lines.joined(separator: "\n")
    }

    /// Just the notes (summary, key points, action items) — used by
    /// "Copy Notes". nil when the session has no notes yet.
    public static func notesMarkdown(for session: RecordingSession) -> String? {
        guard let notes = session.notes else { return nil }
        var lines: [String] = [notes.summary]
        if !notes.keyPoints.isEmpty {
            lines.append("")
            lines.append("### Key Points")
            lines.append("")
            lines.append(contentsOf: notes.keyPoints.map { "- \($0)" })
        }
        if !notes.actionItems.isEmpty {
            lines.append("")
            lines.append("### Action Items")
            lines.append("")
            lines.append(contentsOf: notes.actionItems.map { "- [ ] \($0)" })
        }
        return lines.joined(separator: "\n")
    }

    private static func timestamp(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
