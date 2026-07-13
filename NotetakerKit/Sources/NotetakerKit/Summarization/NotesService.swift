import Foundation

// Orchestrates note generation against the user's summarizer VM.
//
// The VM is reachable only over Tailscale, so it is routinely unreachable
// (tailnet down, VM stopped, no network). Requests therefore go through a
// small offline queue: the "notes requested" flag is persisted on the session
// (`RecordingSession.notesPending`), and while the app is running failed
// attempts retry with exponential backoff. `resumePending(in:)` picks the
// queue back up on launch / foreground.
@MainActor
public final class NotesService: ObservableObject {
    public enum SessionStatus: Equatable {
        /// Request in flight; the model can take a minute or more.
        case generating
        /// VM unreachable — retrying automatically with backoff.
        case waitingForConnection
        /// Hard failure (server / decoding error); manual retry only.
        case failed(String)
    }

    @Published public private(set) var status: [UUID: SessionStatus] = [:]

    private let client = SummarizerClient()
    private var tasks: [UUID: Task<Void, Never>] = [:]

    public init() {}

    /// Manual trigger from the UI ("Generate Notes" / "Retry").
    public func requestNotes(for session: RecordingSession, in store: SessionStore) {
        guard let transcript = session.transcript, !transcript.isEmpty else { return }
        guard status[session.id] != .generating else { return }

        var updated = session
        updated.notesPending = true
        store.update(updated)

        start(sessionID: session.id, in: store)
    }

    /// Re-arms the queue for sessions whose persisted "notes requested" flag
    /// was never fulfilled (app quit or VM unreachable last time).
    public func resumePending(in store: SessionStore) {
        for session in store.sessions where session.notesPending == true && session.notes == nil {
            guard tasks[session.id] == nil else { continue }
            start(sessionID: session.id, in: store)
        }
    }

    private func start(sessionID: UUID, in store: SessionStore) {
        tasks[sessionID]?.cancel()
        status[sessionID] = .generating

        tasks[sessionID] = Task { [weak self, weak store] in
            var attempt = 0
            while !Task.isCancelled {
                guard
                    let self, let store,
                    let session = store.sessions.first(where: { $0.id == sessionID }),
                    let transcript = session.transcript, !transcript.isEmpty
                else { break } // session deleted — drop the request

                self.status[sessionID] = .generating
                do {
                    let notes = try await self.client.summarize(
                        transcript: transcript,
                        meetingTitle: session.title
                    )
                    // Re-fetch: the session may have changed (e.g. speaker
                    // renames) while the long request was in flight.
                    guard var updated = store.sessions.first(where: { $0.id == sessionID }) else { break }
                    updated.notes = notes
                    updated.notesPending = nil
                    // Auto-title from the generated notes, but never clobber a
                    // title the user set themselves.
                    if let title = notes.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !title.isEmpty, updated.userRenamed != true {
                        updated.title = title
                    }
                    store.update(updated)
                    self.status[sessionID] = nil
                    self.tasks[sessionID] = nil
                    return
                } catch is URLError {
                    // Endpoint unreachable or timed out — expected whenever
                    // Tailscale is down. Keep notesPending and back off.
                    self.status[sessionID] = .waitingForConnection
                    attempt += 1
                    let delay = min(2.5 * pow(2, Double(attempt)), 300) // 5s, 10s, … cap 5 min
                    try? await Task.sleep(for: .seconds(delay))
                } catch {
                    // Server or decoding error — retrying won't help.
                    // notesPending stays set so a relaunch offers a retry too.
                    self.status[sessionID] = .failed(error.localizedDescription)
                    self.tasks[sessionID] = nil
                    return
                }
            }
            // Only clean up if we weren't replaced by a newer task.
            if !Task.isCancelled {
                self?.status[sessionID] = nil
                self?.tasks[sessionID] = nil
            }
        }
    }
}
