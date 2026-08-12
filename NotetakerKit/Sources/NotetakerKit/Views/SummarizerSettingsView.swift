import SwiftUI

struct SummarizerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var transcription: TranscriptionService
    @AppStorage(SummarizerClient.baseURLDefaultsKey)
    private var baseURL = SummarizerClient.defaultBaseURL
    @AppStorage(AppLock.enabledDefaultsKey)
    private var appLockEnabled = false
    @AppStorage(TranscriptionModel.defaultsKey)
    private var selectedModelRawValue = TranscriptionModel.platformDefault.rawValue
    @AppStorage(SpeakerDetector.enabledDefaultsKey)
    private var speakerDetectionEnabled = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(TranscriptionModel.allCases) { model in
                        modelRow(for: model)
                    }
                    if case let .downloading(fraction) = transcription.modelState {
                        HStack(spacing: 12) {
                            ProgressView(value: fraction)
                            Text("Downloading… \(Int(fraction * 100))%")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Transcription Model")
                } footer: {
                    Text("Models are downloaded once from Hugging Face and cached on-device — the only third-party network access in the app. Larger models are more accurate but slower and use more power.")
                }

                Section {
                    Toggle("Auto-detect speakers", isOn: $speakerDetectionEnabled)
                } header: {
                    Text("Speaker Detection")
                } footer: {
                    Text("Identifies who spoke when — entirely on-device, using a one-time ~180 MB model download from Hugging Face. You can always correct speakers manually in the transcript.")
                }

                Section {
                    TextField("Base URL", text: $baseURL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                    // Live validation feedback — shows exactly what the app
                    // resolved, so config problems are visible right here.
                    if baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label("No server configured", systemImage: "circle.dashed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if SummarizerClient.isConfigured {
                        Label("Using: \(SummarizerClient.baseURLString)", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        Label("Not a valid server URL", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Summarizer")
                } footer: {
                    Text("Your own self-hosted LLM server — see the [setup documentation](https://entercas.github.io/private-notetaker/SELF_HOSTING.html). Only transcript text is ever sent; audio never leaves this device.")
                }

                Section {
                    Toggle("Require unlock", isOn: $appLockEnabled)
                } header: {
                    Text("App Lock")
                } footer: {
                    Text("Requires Touch ID, Face ID, or the device passcode at launch and after more than a minute in the background.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }

    private func modelRow(for model: TranscriptionModel) -> some View {
        Button {
            guard model.rawValue != selectedModelRawValue else { return }
            selectedModelRawValue = model.rawValue
            transcription.modelSelectionChanged()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.displayName)
                    Text(model.isDownloaded
                        ? "\(model.approximateDownloadSize) · Downloaded"
                        : model.approximateDownloadSize)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    #if os(iOS)
                    if model.isLarge {
                        Text("May exceed iPhone memory — the app can be terminated while loading this model.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    #endif
                }
                Spacer()
                if model.rawValue == selectedModelRawValue {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
