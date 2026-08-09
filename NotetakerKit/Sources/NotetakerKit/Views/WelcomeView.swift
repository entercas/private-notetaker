import SwiftUI

/// First-launch privacy explainer. Shown once; the flag lives in
/// UserDefaults, not the encrypted store, because it's presentation state.
struct WelcomeView: View {
    static let seenDefaultsKey = "hasSeenWelcome"

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            Image(systemName: "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(.tint)

            Text("Your meetings stay private")
                .font(.title.bold())

            VStack(alignment: .leading, spacing: 18) {
                bullet(
                    icon: "mic",
                    title: "Audio never leaves this device",
                    detail: "Recording, transcription, and speaker detection all run on-device."
                )
                bullet(
                    icon: "lock",
                    title: "Encrypted storage",
                    detail: "Recordings, transcripts, and notes are encrypted at rest."
                )
                bullet(
                    icon: "sparkles",
                    title: "AI notes are optional",
                    detail: "Summaries require your own self-hosted server — nothing is sent to third-party AI services, ever."
                )
            }
            .frame(maxWidth: 420, alignment: .leading)

            Spacer()

            Button {
                UserDefaults.standard.set(true, forKey: Self.seenDefaultsKey)
                dismiss()
            } label: {
                Text("Get Started")
                    .font(.headline)
                    .frame(maxWidth: 280)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 520)
        #endif
        .interactiveDismissDisabled()
    }

    private func bullet(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
