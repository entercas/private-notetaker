import SwiftUI

public struct SessionDetailView: View {
    private enum SpeakerPrompt: Identifiable {
        case newSpeaker(turnSegmentIDs: Set<UUID>)
        case rename(oldName: String)

        var id: String {
            switch self {
            case .newSpeaker: return "new"
            case let .rename(oldName): return "rename-\(oldName)"
            }
        }
    }

    @ObservedObject private var store: SessionStore
    @ObservedObject private var transcription: TranscriptionService
    @ObservedObject private var notesService: NotesService
    private let sessionID: UUID

    @State private var speakerPrompt: SpeakerPrompt?
    @State private var speakerNameInput = ""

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
            TextField("Speaker name", text: $speakerNameInput)
            Button("OK") { commitSpeakerPrompt(session: session) }
            Button("Cancel", role: .cancel) {}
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
            case .generating:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Generating notes… this can take a minute.")
                        .foregroundStyle(.secondary)
                }
            case .waitingForConnection:
                Label("Waiting for connection to the summarizer…", systemImage: "wifi.slash")
                    .foregroundStyle(.secondary)
            case let .failed(message):
                VStack(alignment: .leading, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Button("Retry") {
                        notesService.requestNotes(for: session, in: store)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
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
                            speakerNameInput = ""
                            speakerPrompt = .newSpeaker(turnSegmentIDs: turn.segmentIDs)
                        }
                    }
                    Button("Rename \"\(turn.speaker)\"…") {
                        speakerNameInput = turn.speaker
                        speakerPrompt = .rename(oldName: turn.speaker)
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
        }
        .padding(.vertical, 4)
    }

    private var promptTitle: String {
        switch speakerPrompt {
        case .rename: return "Rename Speaker"
        default: return "New Speaker"
        }
    }

    private var promptPresented: Binding<Bool> {
        Binding(
            get: { speakerPrompt != nil },
            set: { if !$0 { speakerPrompt = nil } }
        )
    }

    private func commitSpeakerPrompt(session: RecordingSession) {
        guard let prompt = speakerPrompt else { return }
        switch prompt {
        case let .newSpeaker(turnSegmentIDs):
            store.setSpeaker(speakerNameInput, forSegments: turnSegmentIDs, in: session)
        case let .rename(oldName):
            store.renameSpeaker(oldName, to: speakerNameInput, in: session)
        }
        speakerPrompt = nil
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
