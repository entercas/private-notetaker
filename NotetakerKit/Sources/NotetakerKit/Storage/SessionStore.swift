import Foundation

// Phase 2 placeholder store: plain JSON in Application Support.
// Phase 4 will replace this with encrypted persistence
// (NSFileProtectionComplete-backed database) per docs/BUILD_PLAN.md.
@MainActor
public final class SessionStore: ObservableObject {
    @Published public private(set) var sessions: [RecordingSession] = []

    private let fileManager = FileManager.default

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

    private var indexFileURL: URL {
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
    }

    public func update(_ session: RecordingSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[index] = session
        try? save()
    }

    public func delete(_ session: RecordingSession) {
        sessions.removeAll { $0.id == session.id }
        if let url = try? audioFileURL(for: session) {
            try? fileManager.removeItem(at: url)
        }
        try? save()
    }

    private func load() throws {
        let url = try indexFileURL
        guard fileManager.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        sessions = try decoder.decode([RecordingSession].self, from: data)
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sessions)
        try data.write(to: indexFileURL, options: .atomic)
    }
}
