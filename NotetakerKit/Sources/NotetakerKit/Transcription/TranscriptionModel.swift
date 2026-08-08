import Foundation

/// User-selectable Whisper variants. Raw value doubles as the variant string
/// passed to WhisperKit.download — each one matches exactly one folder in the
/// argmaxinc/whisperkit-coreml repo (verified against the repo listing).
public enum TranscriptionModel: String, CaseIterable, Identifiable {
    case base
    case small
    case medium
    case largeV3Turbo = "large-v3_turbo"

    public static let defaultsKey = "transcriptionModel"

    /// Per-platform default. Medium's CoreML load spikes past the iOS
    /// per-app memory limit (jetsam-killed during model load on an
    /// iPhone 17), so iPhone defaults to small; Macs keep medium.
    public static var platformDefault: TranscriptionModel {
        #if os(iOS)
        .small
        #else
        .medium
        #endif
    }

    /// The user's chosen model.
    public static var selected: TranscriptionModel {
        UserDefaults.standard.string(forKey: defaultsKey)
            .flatMap(TranscriptionModel.init(rawValue:)) ?? platformDefault
    }

    public var id: String { rawValue }

    public var variant: String { rawValue }

    public var displayName: String {
        switch self {
        case .base: return "Base"
        case .small: return "Small"
        case .medium: return "Medium"
        case .largeV3Turbo: return "Large v3 Turbo"
        }
    }

    public var approximateDownloadSize: String {
        switch self {
        case .base: return "~150 MB"
        case .small: return "~500 MB"
        case .medium: return "~1.5 GB"
        case .largeV3Turbo: return "~1.6 GB"
        }
    }

    /// Heavy enough that transcribing on a low battery deserves a heads-up.
    public var isLarge: Bool {
        self == .medium || self == .largeV3Turbo
    }

    /// Where WhisperKit's hub client puts this variant:
    /// Documents/huggingface/models/argmaxinc/whisperkit-coreml/<folder>.
    /// (Documents resolves inside the sandbox container on both platforms.)
    public var localFolderURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documents
            .appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml", isDirectory: true)
            .appendingPathComponent("openai_whisper-\(rawValue)", isDirectory: true)
    }

    /// True when the core CoreML bundles are on disk and internally complete.
    /// Loading such a model requires zero network access (WhisperKit's
    /// tokenizer loader also prefers its local cache, populated during the
    /// first load).
    ///
    /// Each `.mlmodelc` is a directory, so checking it alone passes for a
    /// partially downloaded model (seen in the wild: MelSpectrogram.mlmodelc
    /// present but missing model.mil after an interrupted download) — hence
    /// the per-bundle marker files. A truncated weights blob can still slip
    /// through; TranscriptionService self-heals that case by wiping the
    /// folder and re-downloading when the local load fails.
    public var isDownloaded: Bool {
        let folder = localFolderURL
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.json").path) else {
            return false
        }
        let bundles = ["MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"]
        let markers = ["model.mil", "coremldata.bin"]
        return bundles.allSatisfy { bundle in
            markers.allSatisfy { marker in
                FileManager.default.fileExists(
                    atPath: folder.appendingPathComponent(bundle).appendingPathComponent(marker).path
                )
            }
        }
    }
}
