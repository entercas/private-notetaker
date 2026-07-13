import SwiftUI

struct SummarizerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SummarizerClient.baseURLDefaultsKey)
    private var baseURL = SummarizerClient.defaultBaseURL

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
