import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Full-page AI-generated meeting notes for one session.
/// Linked from SessionDetailView the same way TranscriptView is.
public struct AINotesView: View {
    @ObservedObject var store: SessionStore
    let sessionID: UUID

    private var session: RecordingSession? {
        store.sessions.first { $0.id == sessionID }
    }

    public var body: some View {
        Group {
            if let notes = session?.notes {
                content(for: notes)
            } else {
                ContentUnavailableView("No AI Summary", systemImage: "sparkles")
            }
        }
        .navigationTitle("AI Summary")
        .toolbar {
            if let session, session.notes != nil {
                ToolbarItem {
                    Button {
                        copyNotes(session)
                    } label: {
                        Label("Copy Notes", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }

    private func content(for notes: MeetingNotes) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !notes.summary.isEmpty {
                    section(title: "Summary") {
                        Text(notes.summary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !notes.keyPoints.isEmpty {
                    section(title: "Key Points") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(notes.keyPoints.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 10) {
                                    Circle()
                                        .fill(.tint)
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 7)
                                    Text(point)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }

                if !notes.actionItems.isEmpty {
                    section(title: "Action Items") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(notes.actionItems.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "arrow.right")
                                        .font(.caption.bold())
                                        .foregroundStyle(.tint)
                                        .padding(.top, 3)
                                    Text(item)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
            .padding()
        }
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.bold())
            content()
        }
    }

    private func copyNotes(_ session: RecordingSession) {
        guard let text = SessionExporter.notesMarkdown(for: session) else { return }
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
