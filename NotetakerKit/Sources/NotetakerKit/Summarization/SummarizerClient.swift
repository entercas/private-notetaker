import Foundation

// Phase 7 networking client (docs/BUILD_PLAN.md).
//
// Network policy (CLAUDE.md): this client sends ONLY transcript text, speaker
// labels, and segment timings — never audio, never audio-derived data, never
// file paths — and only to the user's own summarizer VM, reached over
// Tailscale. Together with the one-time WhisperKit model download, this is
// the only network access in the app.
//
// The default endpoint is a raw Tailscale IP over plain http. ATS blocks
// that (raw IPs are NOT exempt, and NSExceptionDomains can't scope to a bare
// IP), so both app targets set NSAllowsArbitraryLoads in project.yml. That's
// acceptable here because the endpoint is only reachable inside the
// WireGuard-encrypted Tailscale tunnel — transport is already encrypted.
// Tightening this (Tailscale HTTPS certs via a MagicDNS hostname +
// NSExceptionDomains) is a Phase 10 hardening item.
public struct SummarizerClient {
    /// The summarizer VM's Tailscale address. User-editable in Settings.
    /// Stored in UserDefaults: the URL is routing config, not sensitive
    /// content — transcripts themselves live in the encrypted store.
    public static let defaultBaseURL = "http://100.72.218.7:8787"
    public static let baseURLDefaultsKey = "summarizerBaseURL"

    public static var baseURLString: String {
        let stored = UserDefaults.standard.string(forKey: baseURLDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else { return defaultBaseURL }
        return stored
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
