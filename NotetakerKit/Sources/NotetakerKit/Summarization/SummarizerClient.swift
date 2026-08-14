import Foundation

// Phase 7 networking client (docs/BUILD_PLAN.md).
//
// Network policy (CLAUDE.md): this client sends ONLY transcript text, speaker
// labels, and segment timings — never audio, never audio-derived data, never
// file paths — and only to the user's own summarizer VM, reached over
// Tailscale. Together with one-time ML model provisioning (system speech
// model via the OS, speaker-detection models from Hugging Face), this is
// the only network access in the app.
//
// The endpoint is HTTPS on the VM's MagicDNS hostname: `tailscale serve` on
// the VM terminates TLS (Tailscale-managed cert) and proxies to the FastAPI
// service, which is bound to localhost only. Plain http to the raw Tailscale
// IP is gone, and with it the NSAllowsArbitraryLoads ATS exception the app
// used to need. The hostname resolves only inside the tailnet.
public struct SummarizerClient {
    /// No baked-in endpoint: every user supplies their own self-hosted
    /// summarizer URL in Settings (see docs/SELF_HOSTING.md). Stored in
    /// UserDefaults: the URL is routing config, not sensitive content —
    /// transcripts themselves live in the encrypted store.
    public static let defaultBaseURL = ""
    /// Old plain-http default from before the HTTPS migration; a stored
    /// value matching it is dead (the endpoint no longer exists), so treat
    /// it as unconfigured.
    private static let legacyDefaultBaseURL = "http://100.72.218.7:8787"
    public static let baseURLDefaultsKey = "summarizerBaseURL"

    public static var baseURLString: String {
        let stored = UserDefaults.standard.string(forKey: baseURLDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty, stored != legacyDefaultBaseURL else {
            return defaultBaseURL
        }
        // Be forgiving about a missing scheme ("myserver.ts.net"): the
        // endpoint is HTTPS in every supported setup, so assume it.
        if !stored.contains("://") {
            return "https://" + stored
        }
        return stored
    }

    /// AI notes are gated on this: false until the user has entered a valid
    /// http(s) URL for their own server.
    public static var isConfigured: Bool {
        guard let url = URL(string: baseURLString), let scheme = url.scheme else { return false }
        return ["http", "https"].contains(scheme.lowercased()) && url.host() != nil
    }

    public enum ClientError: LocalizedError {
        case invalidBaseURL(String)
        case badResponse
        case serverError(statusCode: Int)

        public var errorDescription: String? {
            switch self {
            case let .invalidBaseURL(url):
                return "Invalid summarizer URL: \(url)"
            case .badResponse:
                return "The summarizer returned an unreadable response."
            case let .serverError(statusCode):
                return "The summarizer returned an error (HTTP \(statusCode))."
            }
        }
    }

    // Mirrors the Pydantic models in services/summarizer/main.py
    // (snake_case keys via the encoder's key strategy).
    private struct SegmentPayload: Encodable {
        let speaker: String
        let text: String
        let startSeconds: Double
        let endSeconds: Double
    }

    private struct RequestPayload: Encodable {
        let transcript: [SegmentPayload]
        let meetingTitle: String
    }

    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        // Gemma on a CPU-only VM can take 30–60+ seconds on a long
        // transcript; time out generously.
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 300
        session = URLSession(configuration: config)
    }

    /// POSTs the transcript to the VM's /summarize endpoint and returns the
    /// structured notes.
    public func summarize(transcript: [TranscriptSegment], meetingTitle: String) async throws -> MeetingNotes {
        let base = Self.baseURLString
        guard let url = URL(string: base)?.appendingPathComponent("summarize") else {
            throw ClientError.invalidBaseURL(base)
        }

        let payload = RequestPayload(
            transcript: transcript.map { segment in
                SegmentPayload(
                    speaker: Diarizer.label(for: segment),
                    text: segment.text,
                    startSeconds: segment.start,
                    endSeconds: segment.end
                )
            },
            meetingTitle: meetingTitle
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.httpBody = try encoder.encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.badResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ClientError.serverError(statusCode: http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(MeetingNotes.self, from: data)
    }
}
