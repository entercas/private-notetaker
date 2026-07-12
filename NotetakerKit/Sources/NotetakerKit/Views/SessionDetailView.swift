import SwiftUI

public struct SessionDetailView: View {
    @ObservedObject private var store: SessionStore
    @ObservedObject private var transcription: TranscriptionService
    private let sessionID: UUID

    public init(sessionID: UUID, store: SessionStore, transcription: TranscriptionService) {
        self.sessionID = sessionID
        self.store = store
        self.transcription = transcription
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

            Section("Transcript") {
                transcriptSection(for: session)
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #endif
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
                    ForEach(transcript) { segment in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Self.timestamp(segment.start))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 52, alignment: .trailing)
                            Text(segment.text)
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
