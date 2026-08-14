import AVFoundation
import Foundation
import Speech

// Transcription engine: Apple's SpeechAnalyzer / SpeechTranscriber
// (on-device system speech model, iOS 26+/macOS 26+). Replaced WhisperKit —
// see the `whisperkit-baseline` git tag for the previous engine.
//
// Network policy (CLAUDE.md): the speech model is an OS-managed asset.
// AssetInventory triggers the system (not the app) to download it from
// Apple once per device; audio is processed entirely on-device and never
// leaves the process. See docs/NETWORK_AUDIT.md.
enum SpeechEngine {
    /// The locale the system transcriber will run in — the user's locale
    /// when supported, English otherwise.
    static func bestLocale() async -> Locale {
        if let match = await SpeechTranscriber.supportedLocale(equivalentTo: .current) {
            return match
        }
        return Locale(identifier: "en_US")
    }

    static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            // Finalized results only: segments arrive phrase-by-phrase and
            // never get retracted, which is what the transcript store wants.
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )
    }

    /// Ensures the on-device model for `transcriber` is installed,
    /// reporting download progress. No-op when already installed.
    static func ensureAssets(
        for transcriber: SpeechTranscriber,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let status = await AssetInventory.status(forModules: [transcriber])
        guard status != .installed else { return }
        guard status != .unsupported else {
            throw TranscriptionError.localeUnsupported
        }
        guard let request = try await AssetInventory.assetInstallationRequest(
            supporting: [transcriber]
        ) else { return }

        let progress = request.progress
        let poll = Task {
            while !Task.isCancelled {
                onProgress(progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { poll.cancel() }
        try await request.downloadAndInstall()
    }

    static func segment(from result: SpeechTranscriber.Result) -> TranscriptSegment? {
        let text = String(result.text.characters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return TranscriptSegment(
            text: text,
            start: result.range.start.seconds,
            end: result.range.end.seconds
        )
    }
}

enum TranscriptionError: LocalizedError {
    case localeUnsupported
    case assetsNotInstalled

    var errorDescription: String? {
        switch self {
        case .localeUnsupported:
            return "On-device transcription isn't available for this language on this device."
        case .assetsNotInstalled:
            return "The speech model hasn't been downloaded yet."
        }
    }
}
