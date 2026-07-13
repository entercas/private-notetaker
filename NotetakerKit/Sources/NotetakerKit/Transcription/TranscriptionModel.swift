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

    /// The user's chosen model; defaults to medium on both platforms.
    public static var selected: TranscriptionModel {
        UserDefaults.standard.string(forKey: defaultsKey)
            .flatMap(TranscriptionModel.init(rawValue:)) ?? .medium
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

    /// True when the core CoreML bundles are on disk. Loading such a model
    /// requires zero network access (WhisperKit's tokenizer loader also
    /// prefers its local cache, populated during the first load).
    public var isDownloaded: Bool {
        let folder = localFolderURL
        let requiredFiles = ["MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "config.json"]
        return requiredFiles.allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }
}
