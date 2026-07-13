import SwiftUI

struct SummarizerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SummarizerClient.baseURLDefaultsKey)
    private var baseURL = SummarizerClient.defaultBaseURL
    @AppStorage(AppLock.enabledDefaultsKey)
    private var appLockEnabled = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Base URL", text: $baseURL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                } header: {
                    Text("Summarizer")
                } footer: {
                    Text("Your private summarizer VM, reached over Tailscale. Only transcript text is ever sent — audio never leaves this device.")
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
        .frame(minWidth: 440, minHeight: 200)
        #endif
    }
}
