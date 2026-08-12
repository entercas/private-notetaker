import SwiftUI

public struct SessionListView: View {
    private enum ListFilter: Hashable {
        case all
        case project(String)
        case archived
    }

    @StateObject private var store = SessionStore()
    @StateObject private var transcription = TranscriptionService()
    @StateObject private var notesService = NotesService()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false
    @State private var showingRecorder = false
    @State private var filter: ListFilter = .all
    @State private var projectPromptSession: RecordingSession?
    @State private var projectPromptName = ""
    @State private var showingWelcome = false
    @State private var searchQuery = ""

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if store.sessions.isEmpty {
                    ContentUnavailableView(
                        "No Recordings",
                        systemImage: "mic.slash",
                        description: Text("Tap Record to capture your first session.")
                    )
                } else {
                    List {
                        if case let .downloading(fraction) = transcription.modelState {
                            Section {
                                HStack(spacing: 12) {
                                    ProgressView(value: fraction)
                                    Text("Downloading transcription model (one-time)…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if let advice = transcription.batteryAdvice {
                            Section {
                                Label(advice, systemImage: "battery.25")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        if trimmedQuery.isEmpty {
                            sessionSections
                        } else {
                            searchSection
                        }
                    }
                }
            }
            .searchable(text: $searchQuery, prompt: "Titles, notes, transcripts…")
            .navigationTitle("Sessions")
            .navigationDestination(for: UUID.self) { sessionID in
                SessionDetailView(
                    sessionID: sessionID,
                    store: store,
                    transcription: transcription,
                    notesService: notesService
                )
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    showingRecorder = true
                } label: {
                    Label("Record", systemImage: "mic.fill")
                        .font(.headline)
                        .frame(maxWidth: 280)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.red)
                .keyboardShortcut("r", modifiers: .command)
                .padding()
            }
            .navigationDestination(isPresented: $showingRecorder) {
                // autoStart: one tap on Record starts capturing immediately.
                RecordingView(store: store, transcription: transcription, autoStart: true)
            }
            .toolbar {
                if !store.projects.isEmpty || !archivedSessions.isEmpty {
                    ToolbarItem {
                        filterMenu
                    }
                }
                ToolbarItem {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SummarizerSettingsView(transcription: transcription)
            }
            .alert("New Project", isPresented: projectPromptPresented) {
                TextField("Project name", text: $projectPromptName)
                Button("OK") {
                    if let session = projectPromptSession {
                        store.setProject(session, to: projectPromptName)
                    }
                    projectPromptSession = nil
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showingWelcome) {
                WelcomeView()
            }
            .task {
                if !UserDefaults.standard.bool(forKey: WelcomeView.seenDefaultsKey) {
                    showingWelcome = true
                }
                store.applySuggestedTitles()
                notesService.resumePending(in: store)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    notesService.resumePending(in: store)
                }
            }
        }
    }

    // MARK: - Grouping

    private var activeSessions: [RecordingSession] {
        store.sessions.filter { $0.archived != true }
    }

    private var pinnedSessions: [RecordingSession] {
        activeSessions.filter { $0.pinned == true }
    }

    private var archivedSessions: [RecordingSession] {
        store.sessions.filter { $0.archived == true }
    }

    private var ungroupedSessions: [RecordingSession] {
        activeSessions.filter { $0.pinned != true && $0.project == nil }
    }

    private func sessions(inProject name: String) -> [RecordingSession] {
        activeSessions.filter { $0.pinned != true && $0.project == name }
    }

    @ViewBuilder
    private var sessionSections: some View {
        switch filter {
        case .all:
            if !pinnedSessions.isEmpty {
                Section("Pinned") {
                    ForEach(pinnedSessions) { row(for: $0) }
                }
            }
            ForEach(store.projects, id: \.self) { name in
                let group = sessions(inProject: name)
                if !group.isEmpty {
                    Section(name) {
                        ForEach(group) { row(for: $0) }
                    }
                }
            }
            if !ungroupedSessions.isEmpty {
                Section(pinnedSessions.isEmpty && store.projects.isEmpty ? "" : "Recent") {
                    ForEach(ungroupedSessions) { row(for: $0) }
                }
            }
            if !archivedSessions.isEmpty {
                Section {
                    DisclosureGroup {
                        ForEach(archivedSessions) { row(for: $0) }
                    } label: {
                        Label("Archived (\(archivedSessions.count))", systemImage: "archivebox")
                    }
                }
            }
        case let .project(name):
            Section(name) {
                ForEach(activeSessions.filter { $0.project == name }) { row(for: $0) }
            }
        case .archived:
            Section("Archived") {
                ForEach(archivedSessions) { row(for: $0) }
            }
        }
    }

    // MARK: - Search

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Everything searchable lives on-device; archived sessions are included
    /// deliberately — finding old recordings is what search is for.
    private var searchResults: [RecordingSession] {
        store.sessions.filter { matches($0, query: trimmedQuery) }
    }

    @ViewBuilder
    private var searchSection: some View {
        if searchResults.isEmpty {
            ContentUnavailableView.search(text: trimmedQuery)
        } else {
            Section("Results (\(searchResults.count))") {
                ForEach(searchResults) { session in
                    VStack(alignment: .leading, spacing: 4) {
                        row(for: session)
                        if let context = matchContext(session, query: trimmedQuery) {
                            Text(context)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    private func matches(_ session: RecordingSession, query: String) -> Bool {
        if session.title.localizedCaseInsensitiveContains(query) { return true }
        if session.project?.localizedCaseInsensitiveContains(query) == true { return true }
        if let notes = session.notes {
            if notes.summary.localizedCaseInsensitiveContains(query) { return true }
            if notes.keyPoints.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            if notes.actionItems.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        }
        if let transcript = session.transcript {
            return transcript.contains {
                $0.text.localizedCaseInsensitiveContains(query)
                    || $0.speaker?.localizedCaseInsensitiveContains(query) == true
            }
        }
        return false
    }

    /// One line showing where the query matched, so results make sense
    /// when the hit is buried in a transcript rather than the title.
    private func matchContext(_ session: RecordingSession, query: String) -> String? {
        if let segment = session.transcript?.first(where: { $0.text.localizedCaseInsensitiveContains(query) }) {
            let speaker = Diarizer.label(for: segment)
            return "\(speaker): “\(segment.text)”"
        }
        if let notes = session.notes {
            if let point = notes.keyPoints.first(where: { $0.localizedCaseInsensitiveContains(query) }) {
                return "Key point: \(point)"
            }
            if let item = notes.actionItems.first(where: { $0.localizedCaseInsensitiveContains(query) }) {
                return "Action item: \(item)"
            }
        }
        return nil
    }

    // MARK: - Rows

    private func row(for session: RecordingSession) -> some View {
        NavigationLink(value: session.id) {
            SessionRowView(
                session: session,
                status: transcription.status[session.id]
            )
        }
        .contextMenu {
            contextMenuContent(for: session)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                store.delete(session)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                store.setPinned(session, session.pinned != true)
            } label: {
                Label(session.pinned == true ? "Unpin" : "Pin",
                      systemImage: session.pinned == true ? "pin.slash" : "pin")
            }
            .tint(.orange)
        }
    }

    /// Pin / project / archive / delete — the whole organizational surface,
    /// reachable by right-click (macOS) or long-press (iOS).
    @ViewBuilder
    private func contextMenuContent(for session: RecordingSession) -> some View {
        Button {
            store.setPinned(session, session.pinned != true)
        } label: {
            Label(session.pinned == true ? "Unpin" : "Pin",
                  systemImage: session.pinned == true ? "pin.slash" : "pin")
        }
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
                projectPromptSession = session
            }
            if session.project != nil {
                Button("Remove from Project") {
                    store.setProject(session, to: nil)
                }
            }
        } label: {
            Label("Move to Project", systemImage: "folder")
        }
        Button {
            store.setArchived(session, session.archived != true)
        } label: {
            Label(session.archived == true ? "Unarchive" : "Archive", systemImage: "archivebox")
        }
        Divider()
        Button(role: .destructive) {
            store.delete(session)
        } label: {
            Label("Delete Recording", systemImage: "trash")
        }
    }

    private var filterMenu: some View {
        Menu {
            filterButton("All Recordings", filter: .all)
            if !store.projects.isEmpty {
                Divider()
                ForEach(store.projects, id: \.self) { name in
                    filterButton(name, filter: .project(name))
                }
            }
            if !archivedSessions.isEmpty {
                Divider()
                filterButton("Archived", filter: .archived)
            }
        } label: {
            Label("Filter", systemImage: filter == .all
                ? "line.3.horizontal.decrease.circle"
                : "line.3.horizontal.decrease.circle.fill")
        }
    }

    private func filterButton(_ title: String, filter target: ListFilter) -> some View {
        Button {
            filter = target
        } label: {
            if filter == target {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var projectPromptPresented: Binding<Bool> {
        Binding(
            get: { projectPromptSession != nil },
            set: { if !$0 { projectPromptSession = nil } }
        )
    }
}

struct SessionRowView: View {
    let session: RecordingSession
    let status: TranscriptionService.SessionStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(session.title)
                    .font(.headline)
                if session.pinned == true {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            HStack {
                Text(session.createdAt.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text(Self.durationString(session.duration))
                    .monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            switch status {
            case .transcribing:
                Label("Transcribing…", systemImage: "waveform")
                    .font(.caption)
                    .foregroundStyle(.tint)
            case .failed:
                Label("Transcription failed", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            case nil:
                if let notes = session.notes {
                    // One-line summary so recordings are scannable (and
                    // searchable, once in-app search lands) from the list.
                    Text(notes.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if session.transcript != nil {
                    Label("Transcribed", systemImage: "text.quote")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private static func durationString(_ interval: TimeInterval) -> String {
        Duration.seconds(interval).formatted(.time(pattern: .minuteSecond))
    }
}
