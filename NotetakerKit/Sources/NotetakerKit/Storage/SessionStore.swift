import Foundation

// Phase 4 encrypted store: session metadata and transcripts are AES-GCM
// encrypted at rest (see SessionCrypto/KeychainKeyStore). Legacy Phase 2
// plaintext stores are migrated transparently on first load.
//
// Audio files are not CryptoKit-encrypted — that would complicate the
// recorder's streaming write path. Instead:
//   - iOS: NSFileProtectionComplete is applied when a recording is
//     finalized (not while streaming, so a recording that spans a device
//     lock isn't cut off).
//   - macOS: there is no per-file Data Protection for third-party apps;
//     at-rest encryption relies on FileVault.
@MainActor
public final class SessionStore: ObservableObject {
    @Published public private(set) var sessions: [RecordingSession] = []

    private let fileManager = FileManager.default
    private var crypto: SessionCrypto?

    public init() {
        try? load()
    }

    /// Root directory for all app data, under Application Support.
    public var baseDirectory: URL {
        get throws {
            let appSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let dir = appSupport.appendingPathComponent("PrivateNotetaker", isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
    }

    /// Directory holding the recorded audio files. Audio stays local — nothing
    /// in this store or the recorder ever touches the network.
    public var recordingsDirectory: URL {
        get throws {
            let dir = try baseDirectory.appendingPathComponent("Recordings", isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
    }

    private var encryptedIndexFileURL: URL {
        get throws {
            try baseDirectory.appendingPathComponent("sessions.enc")
        }
    }

    /// Phase 2 plaintext index, kept only to migrate from.
    private var legacyIndexFileURL: URL {
        get throws {
            try baseDirectory.appendingPathComponent("sessions.json")
        }
    }

    /// URL for a new recording's audio file.
    public func newRecordingURL() throws -> URL {
        try recordingsDirectory.appendingPathComponent("\(UUID().uuidString).caf")
    }

    public func audioFileURL(for session: RecordingSession) throws -> URL {
        try recordingsDirectory.appendingPathComponent(session.audioFileName)
    }

    public func add(_ session: RecordingSession) {
        sessions.insert(session, at: 0)
        try? save()
        // The recording just finished streaming to disk; protect it now.
        if let url = try? audioFileURL(for: session) {
            applyFileProtection(to: url)
        }
    }

    public func update(_ session: RecordingSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[index] = session
        try? save()
    }

    /// One-time catch-up: gives content-derived titles to sessions that were
    /// transcribed before on-device titling existed and still carry the
    /// default date name.
    public func applySuggestedTitles() {
        var changed = false
        for (index, session) in sessions.enumerated() {
            guard
                TitleSuggester.isEligible(session),
                let transcript = session.transcript, !transcript.isEmpty,
                let title = TitleSuggester.suggestedTitle(from: transcript)
            else { continue }
            sessions[index].title = title
            changed = true
        }
        if changed {
            try? save()
        }
    }

    /// Distinct project names in use (excluding archived-only remnants is
    /// deliberate — a project stays listed while any recording claims it).
    public var projects: [String] {
        var seen: [String] = []
        for session in sessions {
            if let project = session.project, !seen.contains(project) {
                seen.append(project)
            }
        }
        return seen.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// nil (or a blank name) removes the recording from its project.
    public func setProject(_ session: RecordingSession, to project: String?) {
        var updated = session
        let name = project?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.project = (name?.isEmpty == false) ? name : nil
        update(updated)
    }

    public func setPinned(_ session: RecordingSession, _ pinned: Bool) {
        var updated = session
        updated.pinned = pinned ? true : nil
        update(updated)
    }

    public func setArchived(_ session: RecordingSession, _ archived: Bool) {
        var updated = session
        updated.archived = archived ? true : nil
        // Archived recordings shouldn't hold a pinned slot.
        if archived { updated.pinned = nil }
        update(updated)
    }

    /// Renames the session and marks it user-renamed so auto-titling from
    /// generated notes never overwrites it.
    public func rename(_ session: RecordingSession, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var updated = session
        updated.title = name
        updated.userRenamed = true
        update(updated)
    }

    /// Assigns `speaker` to the given segments (one turn's worth) of the
    /// session's transcript.
    public func setSpeaker(_ speaker: String, forSegments segmentIDs: Set<UUID>, in session: RecordingSession) {
        let name = speaker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var transcript = session.transcript else { return }
        for index in transcript.indices where segmentIDs.contains(transcript[index].id) {
            transcript[index].speaker = name
        }
        var updated = session
        updated.transcript = transcript
        update(updated)
    }

    /// Renames a speaker across every turn in the session.
    public func renameSpeaker(_ oldName: String, to newName: String, in session: RecordingSession) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != oldName, var transcript = session.transcript else { return }
        for index in transcript.indices where Diarizer.label(for: transcript[index]) == oldName {
            transcript[index].speaker = name
        }
        var updated = session
        updated.transcript = transcript
        update(updated)
    }

    public func delete(_ session: RecordingSession) {
        sessions.removeAll { $0.id == session.id }
        if let url = try? audioFileURL(for: session) {
            try? fileManager.removeItem(at: url)
        }
        try? save()
    }

    private func cipher() throws -> SessionCrypto {
        if let crypto { return crypto }
        let created = try SessionCrypto()
        crypto = created
        return created
    }

    private func load() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let encryptedURL = try encryptedIndexFileURL
        let legacyURL = try legacyIndexFileURL

        if fileManager.fileExists(atPath: encryptedURL.path) {
            let plaintext = try cipher().open(Data(contentsOf: encryptedURL))
            sessions = try decoder.decode([RecordingSession].self, from: plaintext)
                .sorted { $0.createdAt > $1.createdAt }
        } else if fileManager.fileExists(atPath: legacyURL.path) {
            // One-time migration from the Phase 2 plaintext store. The
            // plaintext file is deleted only after the encrypted index has
            // been written successfully, so a failure cannot lose data.
            let data = try Data(contentsOf: legacyURL)
            sessions = try decoder.decode([RecordingSession].self, from: data)
                .sorted { $0.createdAt > $1.createdAt }
            try save()
            try fileManager.removeItem(at: legacyURL)
        }
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(sessions)
        let sealed = try cipher().seal(plaintext)
        let url = try encryptedIndexFileURL
        try sealed.write(to: url, options: .atomic)
        applyFileProtection(to: url)
    }

    /// iOS: full Data Protection once a file is finalized. macOS: no-op —
    /// third-party apps have no per-file protection there; FileVault covers
    /// encryption at rest (see header comment).
    private func applyFileProtection(to url: URL) {
        #if os(iOS)
        try? fileManager.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }
}
