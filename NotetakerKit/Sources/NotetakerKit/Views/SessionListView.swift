import SwiftUI

public struct SessionListView: View {
    @StateObject private var store = SessionStore()
    @StateObject private var transcription = TranscriptionService()
    @StateObject private var notesService = NotesService()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false
    @State private var showingRecorder = false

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
                        ForEach(store.sessions) { session in
                            NavigationLink(value: session.id) {
                                SessionRowView(
                                    session: session,
                                    status: transcription.status[session.id]
                                )
                            }
                        }
                        .onDelete(perform: delete)
                    }
                }
            }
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
            .task {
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

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            store.delete(store.sessions[index])
        }
    }
}

struct SessionRowView: View {
    let session: RecordingSession
    let status: TranscriptionService.SessionStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.title)
                .font(.headline)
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
