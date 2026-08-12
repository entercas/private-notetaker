import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

public struct SessionDetailView: View {
    @ObservedObject private var store: SessionStore
    @ObservedObject private var transcription: TranscriptionService
    @ObservedObject private var notesService: NotesService
    private let sessionID: UUID

    @State private var showingRenamePrompt = false
    @State private var promptInput = ""
    @State private var showingProjectPrompt = false
    @State private var projectPromptName = ""
    // Read through @AppStorage purely so this view re-renders when the URL
    // is changed in Settings; validation itself lives in SummarizerClient.
    @AppStorage(SummarizerClient.baseURLDefaultsKey)
    private var storedSummarizerURL = SummarizerClient.defaultBaseURL

    private var summarizerConfigured: Bool {
        _ = storedSummarizerURL
        return SummarizerClient.isConfigured
    }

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

            Section("Organize") {
                Menu {
                    ForEach(store.projects, id: \.self) { name in
                        Button {
                            store.setProject(session, to: name)
                        } label: {
                            if name == session.project {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                    if !store.projects.isEmpty {
                        Divider()
                    }
                    Button("New Project…") {
                        projectPromptName = ""
                        showingProjectPrompt = true
                    }
                    if session.project != nil {
                        Button("Remove from Project") {
                            store.setProject(session, to: nil)
                        }
                    }
                } label: {
                    LabeledContent("Project", value: session.project ?? "None")
                }
                Button {
                    store.setPinned(session, session.pinned != true)
                } label: {
                    Label(session.pinned == true ? "Unpin" : "Pin",
                          systemImage: session.pinned == true ? "pin.slash" : "pin")
                }
                Button {
                    store.setArchived(session, session.archived != true)
                } label: {
                    Label(session.archived == true ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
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
        .alert("Rename Recording", isPresented: $showingRenamePrompt) {
            TextField("Title", text: $promptInput)
            Button("OK") { store.rename(session, to: promptInput) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("New Project", isPresented: $showingProjectPrompt) {
            TextField("Project name", text: $projectPromptName)
            Button("OK") { store.setProject(session, to: projectPromptName) }
            Button("Cancel", role: .cancel) {}
        }
        .toolbar {
            ToolbarItem {
                ShareLink(
                    item: SessionExporter.markdown(for: session),
                    subject: Text(session.title)
                )
            }
            ToolbarItem {
                Button {
                    promptInput = session.title
                    showingRenamePrompt = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
        }
    }

    @ViewBuilder
    private func notesSection(for session: RecordingSession) -> some View {
        // Notes and generation status are independent: regeneration shows
        // its progress below the existing notes instead of hiding them.
        if let notes = session.notes {
            Text(notes.summary)
            if !notes.keyPoints.isEmpty {
                bulletList(title: "Key Points", items: notes.keyPoints, bullet: "•")
            }
            if !notes.actionItems.isEmpty {
                bulletList(title: "Action Items", items: notes.actionItems, bullet: "→")
            }
            // Inline rather than a toolbar item: conditional toolbar buttons
            // proved unreliable/undiscoverable on iOS.
            Button {
                copyNotes(session)
            } label: {
                Label("Copy Notes", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)
        }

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
                        Text("This is taking longer than expected.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 24) {
                    Button("Restart") {
                        notesService.retryNotes(for: session, in: store)
                    }
                    Button("Cancel", role: .cancel) {
                        notesService.cancelNotes(for: session, in: store)
                    }
                }
                // Borderless keeps the two buttons independently tappable
                // inside a single List row (otherwise the row is one target).
                .buttonStyle(.borderless)
            }
        case let .waitingForConnection(detail):
            VStack(alignment: .leading, spacing: 8) {
                Label("Waiting for connection to the summarizer…", systemImage: "wifi.slash")
                    .foregroundStyle(.secondary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.orange)
                HStack(spacing: 24) {
                    Button("Retry Now") {
                        notesService.retryNotes(for: session, in: store)
                    }
                    Button("Stop Trying", role: .cancel) {
                        notesService.cancelNotes(for: session, in: store)
                    }
                }
                .buttonStyle(.borderless)
            }
        case let .failed(message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                HStack(spacing: 24) {
                    Button("Retry") {
                        notesService.retryNotes(for: session, in: store)
                    }
                    Button("Dismiss", role: .cancel) {
                        notesService.cancelNotes(for: session, in: store)
                    }
                }
                .buttonStyle(.borderless)
            }
        case nil:
            if summarizerConfigured {
                Button {
                    notesService.requestNotes(for: session, in: store)
                } label: {
                    if session.notes == nil {
                        Label("Generate Notes", systemImage: "sparkles")
                    } else {
                        Label("Regenerate Notes", systemImage: "arrow.clockwise")
                    }
                }
            } else if session.notes == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("To set up the LLM summarizer, please refer to the [documentation](https://entercas.github.io/private-notetaker/SELF_HOSTING.html).")
                    Text("Then configure the server URL under Settings → Summarizer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                    NavigationLink {
                        TranscriptView(store: store, sessionID: session.id)
                    } label: {
                        Label("View Transcript", systemImage: "text.quote")
                    }
                    if SpeakerDetector.isEnabled {
                        Button {
                            transcription.detectSpeakers(for: session, in: store)
                        } label: {
                            Label("Detect Speakers", systemImage: "person.2.wave.2")
                        }
                    }
                }
            } else {
                Button("Transcribe") {
                    transcription.transcribe(session, in: store)
                }
            }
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

    private var modelStatusText: String {
        if let speakerActivity = transcription.speakerActivity {
            return speakerActivity
        }
        switch transcription.modelState {
        case let .downloading(fraction):
            return "Downloading transcription model… \(Int(fraction * 100))%"
        case .loading:
            return "Loading transcription model…"
        default:
            return "Transcribing…"
        }
    }
}
