import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Full-page transcript for one session. Turn rows and the speaker
/// assign/rename flows live here; SessionDetailView links in.
struct TranscriptView: View {
    private enum Prompt {
        case newSpeaker(turnSegmentIDs: Set<UUID>)
        case renameSpeaker(oldName: String)
    }

    @ObservedObject var store: SessionStore
    @ObservedObject var transcription: TranscriptionService
    let sessionID: UUID

    @State private var prompt: Prompt?
    @State private var promptInput = ""

    private var session: RecordingSession? {
        store.sessions.first { $0.id == sessionID }
    }

    var body: some View {
        Group {
            if let session, let transcript = session.transcript, !transcript.isEmpty {
                let speakers = Diarizer.speakers(in: transcript)
                List {
                    ForEach(Diarizer.turns(from: transcript)) { turn in
                        turnRow(for: turn, speakers: speakers, session: session)
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .alert(promptTitle, isPresented: promptPresented) {
                    TextField("Speaker name", text: $promptInput)
                    Button("OK") { commitPrompt(session: session) }
                    Button("Cancel", role: .cancel) {}
                }
            } else {
                ContentUnavailableView("No Transcript", systemImage: "text.quote")
            }
        }
        .navigationTitle("Transcript")
        .toolbar {
            if let session, SessionExporter.transcriptMarkdown(for: session) != nil {
                ToolbarItem {
                    Button {
                        copyTranscript(session)
                    } label: {
                        Label("Copy Transcript", systemImage: "doc.on.doc")
                    }
                }
            }
            // Show "Detect Speakers" only when diarization hasn't run yet
            // (all segments unlabeled). Disappears once speakers are assigned.
            if let session,
               SpeakerDetector.isEnabled,
               let transcript = session.transcript,
               !transcript.isEmpty,
               transcript.allSatisfy({ $0.speaker == nil }) {
                ToolbarItem {
                    Button {
                        transcription.detectSpeakers(for: session, in: store)
                    } label: {
                        Label("Detect Speakers", systemImage: "person.2.wave.2")
                    }
                }
            }
        }
    }

    private func copyTranscript(_ session: RecordingSession) {
        guard let text = SessionExporter.transcriptMarkdown(for: session) else { return }
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    private func turnRow(for turn: SpeakerTurn, speakers: [String], session: RecordingSession) -> some View {
        let color = Self.speakerColor(turn.speaker, in: speakers)
        return HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 32, height: 32)
                Text(Self.initials(of: turn.speaker))
                    .font(.caption.bold())
                    .foregroundStyle(color)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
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
                        Text(turn.speaker)
                            .font(.subheadline.bold())
                            .foregroundStyle(color)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Text(Self.timestamp(turn.start))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text(turn.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.vertical, 4)
    }

    /// Stable per-speaker accent color, keyed by position in the session's
    /// speaker list so it survives renames of *other* speakers.
    private static func speakerColor(_ speaker: String, in speakers: [String]) -> Color {
        let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .brown]
        let index = speakers.firstIndex(of: speaker) ?? 0
        return palette[index % palette.count]
    }

    private static func initials(of name: String) -> String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    private var promptTitle: String {
        if case .renameSpeaker = prompt { return "Rename Speaker" }
        return "New Speaker"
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
        case nil:
            break
        }
        prompt = nil
    }

    static func timestamp(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
