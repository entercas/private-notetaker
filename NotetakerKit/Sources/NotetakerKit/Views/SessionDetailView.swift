import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

public struct SessionDetailView: View {
    private enum Prompt {
        case newSpeaker(turnSegmentIDs: Set<UUID>)
        case renameSpeaker(oldName: String)
        case renameSession
    }

    @ObservedObject private var store: SessionStore
    @ObservedObject private var transcription: TranscriptionService
    @ObservedObject private var notesService: NotesService
    private let sessionID: UUID

    @State private var prompt: Prompt?
    @State private var promptInput = ""

    /// Matches the SummarizerClient request timeout: a single attempt older
    /// than this should have timed out already, so something is wedged.
    private static let stuckInterval: TimeInterval = 300

    public init(
        sessionID: UUID,
        store: SessionStore,
        transcription: TranscriptionService,
        notesService: NotesService
    ) {
        self.sessionID = sessionID
        self.store = store
        self.transcription = transcription
        self.notesService = notesService
    }

    private var session: RecordingSession? {
        store.sessions.first { $0.id == sessionID }
    }

    public var body: some View {
        Group {
            if let session {
                content(for: session)
            } else {
                ContentUnavailableView("Recording not found", systemImage: "questionmark.circle")
            }
        }
        .navigationTitle(session?.title ?? "Recording")
    }

    @ViewBuilder
    private func content(for session: RecordingSession) -> some View {
        List {
            Section {
                LabeledContent("Recorded", value: session.createdAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Duration", value: Duration.seconds(session.duration).formatted(.time(pattern: .minuteSecond)))
            }

            if session.notes != nil || notesService.status[session.id] != nil
                || session.transcript?.isEmpty == false {
                Section("Notes") {
                    notesSection(for: session)
                }
            }

            Section("Transcript") {
                transcriptSection(for: session)
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #endif
        .alert(promptTitle, isPresented: promptPresented) {
            TextField(promptPlaceholder, text: $promptInput)
            Button("OK") { commitPrompt(session: session) }
            Button("Cancel", role: .cancel) {}
        }
        .toolbar {
            ToolbarItem {
                ShareLink(
                    item: SessionExporter.markdown(for: session),
                    subject: Text(session.title)
                )
            }
            if session.notes != nil {
                ToolbarItem {
                    Button {
                        copyNotes(session)
                    } label: {
                        Label("Copy Notes", systemImage: "doc.on.doc")
                    }
                }
            }
            ToolbarItem {
                Button {
                    promptInput = session.title
                    prompt = .renameSession
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
        }
    }

    @ViewBuilder
    private func notesSection(for session: RecordingSession) -> some View {
        if let notes = session.notes {
            Text(notes.summary)
            if !notes.keyPoints.isEmpty {
                bulletList(title: "Key Points", items: notes.keyPoints, bullet: "•")
            }
            if !notes.actionItems.isEmpty {
                bulletList(title: "Action Items", items: notes.actionItems, bullet: "→")
            }
        } else {
            switch notesService.status[session.id] {
            case let .generating(since):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Generating notes… this can take a minute.")
                            .foregroundStyle(.secondary)
                    }
                    // Escape hatch: if one attempt runs past the stuck
                    // threshold, surface a manual retry so the user is
                    // never stranded waiting on a wedged request.
                    TimelineView(.periodic(from: since.addingTimeInterval(Self.stuckInterval), by: 60)) { context in
                        if context.date.timeIntervalSince(since) >= Self.stuckInterval {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("This is taking longer than expected.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button("Retry") {
                                    notesService.retryNotes(for: session, in: store)
                                }
                            }
                        }
                    }
                }
            case .waitingForConnection:
                VStack(alignment: .leading, spacing: 8) {
                    Label("Waiting for connection to the summarizer…", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                    Button("Retry Now") {
                        notesService.retryNotes(for: session, in: store)
                    }
                }
            case let .failed(message):
                VStack(alignment: .leading, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Button("Retry") {
                        notesService.retryNotes(for: session, in: store)
                    }
                }
            case nil:
                Button {
                    notesService.requestNotes(for: session, in: store)
                } label: {
                    Label("Generate Notes", systemImage: "sparkles")
                }
            }
        }
    }

    private func bulletList(title: String, items: [String], bullet: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.bold())
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Text("\(bullet) \(item)")
            }
        }
    }

    @ViewBuilder
    private func transcriptSection(for session: RecordingSession) -> some View {
        switch transcription.status[session.id] {
        case .transcribing:
            HStack(spacing: 12) {
                ProgressView()
                Text(modelStatusText)
                    .foregroundStyle(.secondary)
            }
        case let .failed(message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                Button("Retry Transcription") {
                    transcription.transcribe(session, in: store)
                }
            }
        case nil:
            if let transcript = session.transcript {
                if transcript.isEmpty {
                    Text("No speech detected.")
                        .foregroundStyle(.secondary)
                } else {
                    let speakers = Diarizer.speakers(in: transcript)
                    ForEach(Diarizer.turns(from: transcript)) { turn in
                        turnRow(for: turn, speakers: speakers, session: session)
                    }
                }
            } else {
                Button("Transcribe") {
                    transcription.transcribe(session, in: store)
                }
            }
        }
    }

    private func turnRow(for turn: SpeakerTurn, speakers: [String], session: RecordingSession) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Menu {
                    Section("Assign to") {
                        ForEach(speakers, id: \.self) { speaker in
                            Button {
                                store.setSpeaker(speaker, forSegments: turn.segmentIDs, in: session)
                            } label: {
                                if speaker == turn.speaker {
                                    Label(speaker, systemImage: "checkmark")
                                } else {
                                    Text(speaker)
                                }
                            }
                        }
                        Button("New Speaker…") {
                            promptInput = ""
                            prompt = .newSpeaker(turnSegmentIDs: turn.segmentIDs)
                        }
                    }
                    Button("Rename \"\(turn.speaker)\"…") {
                        promptInput = turn.speaker
                        prompt = .renameSpeaker(oldName: turn.speaker)
                    }
                } label: {
                    Label(turn.speaker, systemImage: "person.fill")
                        .font(.subheadline.bold())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Text(Self.timestamp(turn.start))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(turn.text)
                .padding(.leading, 8)
        }
        .padding(.vertical, 6)
    }

    private var promptTitle: String {
        switch prompt {
        case .renameSpeaker: return "Rename Speaker"
        case .renameSession: return "Rename Recording"
        default: return "New Speaker"
        }
    }

    private var promptPlaceholder: String {
        if case .renameSession = prompt { return "Title" }
        return "Speaker name"
    }

    private var promptPresented: Binding<Bool> {
        Binding(
            get: { prompt != nil },
            set: { if !$0 { prompt = nil } }
        )
    }

    private func commitPrompt(session: RecordingSession) {
        switch prompt {
        case let .newSpeaker(turnSegmentIDs):
            store.setSpeaker(promptInput, forSegments: turnSegmentIDs, in: session)
        case let .renameSpeaker(oldName):
            store.renameSpeaker(oldName, to: promptInput, in: session)
        case .renameSession:
            store.rename(session, to: promptInput)
        case nil:
            break
        }
        prompt = nil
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

    private var modelStatusText: String {
        switch transcription.modelState {
        case let .downloading(fraction):
            return "Downloading transcription model… \(Int(fraction * 100))%"
        case .loading:
            return "Loading transcription model…"
        default:
            return "Transcribing…"
        }
    }

    static func timestamp(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
