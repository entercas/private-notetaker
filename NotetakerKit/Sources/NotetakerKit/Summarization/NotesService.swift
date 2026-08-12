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
        /// Request in flight; the model can take a minute or more. `since`
        /// is when the current attempt started, so the UI can offer a manual
        /// retry if it runs suspiciously long.
        case generating(since: Date)
        /// VM unreachable — retrying automatically with backoff. `detail`
        /// carries the underlying URLError description so connectivity
        /// problems are diagnosable from the UI.
        case waitingForConnection(detail: String)
        /// Hard failure (server / decoding error); manual retry only.
        case failed(String)
    }

    @Published public private(set) var status: [UUID: SessionStatus] = [:]

    private let client = SummarizerClient()
    private var tasks: [UUID: Task<Void, Never>] = [:]

    public init() {}

    /// Initial trigger from the UI ("Generate Notes"). No-op while a request
    /// is already in flight — use `retryNotes` to force a restart.
    public func requestNotes(for session: RecordingSession, in store: SessionStore) {
        if case .generating = status[session.id] { return }
        retryNotes(for: session, in: store)
    }

    /// Manual retry from any state: cancels the in-flight attempt or backoff
    /// sleep (if any) and starts a fresh request with reset backoff. The UI
    /// offers this on every non-success state so the user is never stranded.
    public func retryNotes(for session: RecordingSession, in store: SessionStore) {
        guard SummarizerClient.isConfigured else { return }
        guard let transcript = session.transcript, !transcript.isEmpty else { return }

        var updated = session
        updated.notesPending = true
        store.update(updated)

        start(sessionID: session.id, in: store)
    }

    /// Stops the in-flight request or backoff loop and clears the persisted
    /// "notes requested" flag, so neither the running loop nor a later
    /// relaunch (via resumePending) picks the request back up.
    public func cancelNotes(for session: RecordingSession, in store: SessionStore) {
        tasks[session.id]?.cancel()
        tasks[session.id] = nil
        status[session.id] = nil
        if var updated = store.sessions.first(where: { $0.id == session.id }) {
            updated.notesPending = nil
            store.update(updated)
        }
    }

    /// Re-arms the queue for sessions whose persisted "notes requested" flag
    /// was never fulfilled (app quit or VM unreachable last time). Sessions
    /// that already have notes can carry the flag too — an interrupted
    /// regeneration — and resume the same way.
    public func resumePending(in store: SessionStore) {
        // Without a configured server the queue can't do anything useful;
        // pending flags survive and resume once a URL is entered.
        guard SummarizerClient.isConfigured else { return }
        for session in store.sessions where session.notesPending == true {
            guard tasks[session.id] == nil else { continue }
            start(sessionID: session.id, in: store)
        }
    }

    private func start(sessionID: UUID, in store: SessionStore) {
        tasks[sessionID]?.cancel()
        status[sessionID] = .generating(since: .now)

        tasks[sessionID] = Task { [weak self, weak store] in
            var attempt = 0
            while !Task.isCancelled {
                guard
                    let self, let store,
                    let session = store.sessions.first(where: { $0.id == sessionID }),
                    let transcript = session.transcript, !transcript.isEmpty
                else { break } // session deleted — drop the request

                self.status[sessionID] = .generating(since: .now)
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
                    if !Task.isCancelled {
                        self.status[sessionID] = nil
                        self.tasks[sessionID] = nil
                    }
                    return
                } catch let urlError as URLError {
                    // Endpoint unreachable or timed out — .timedOut (-1001)
                    // is a URLError and lands here too. Expected whenever
                    // Tailscale is down or the model runs past the request
                    // timeout. Keep notesPending and back off.
                    // A cancelled request also surfaces as URLError(.cancelled):
                    // bail without touching status, which now belongs to the
                    // manual-retry task that replaced us.
                    if Task.isCancelled { return }
                    self.status[sessionID] = .waitingForConnection(detail: urlError.localizedDescription)
                    attempt += 1
                    let delay = min(2.5 * pow(2, Double(attempt)), 300) // 5s, 10s, … cap 5 min
                    try? await Task.sleep(for: .seconds(delay))
                } catch {
                    // Server or decoding error — retrying won't help.
                    // notesPending stays set so a relaunch offers a retry too.
                    if Task.isCancelled { return }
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
