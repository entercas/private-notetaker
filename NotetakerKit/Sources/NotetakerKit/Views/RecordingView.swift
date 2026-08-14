import SwiftUI

public struct RecordingView: View {
    @ObservedObject private var store: SessionStore
    @ObservedObject private var transcription: TranscriptionService
    @StateObject private var recorder = AudioRecorder()
    @State private var errorMessage: String?
    @State private var liveTranscriber: LiveTranscriber?
    @State private var liveSegments: [TranscriptSegment] = []
    @Environment(\.dismiss) private var dismiss
    private let autoStart: Bool

    public init(store: SessionStore, transcription: TranscriptionService, autoStart: Bool = false) {
        self.store = store
        self.transcription = transcription
        self.autoStart = autoStart
    }

    public var body: some View {
        VStack(spacing: 32) {
            Spacer()

            Text(Self.timeString(recorder.elapsed))
                .font(.system(size: 56, weight: .light, design: .monospaced))
                .contentTransition(.numericText())

            LevelMeterView(level: recorder.level)
                .frame(height: 24)
                .padding(.horizontal, 48)
                .opacity(recorder.isRecording && !recorder.isPaused ? 1 : 0.25)

            Spacer()

            HStack(spacing: 40) {
                if recorder.isRecording {
                    Button(action: togglePause) {
                        ZStack {
                            Circle()
                                .fill(Color.secondary.opacity(0.15))
                                .frame(width: 72, height: 72)
                            Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(recorder.isPaused ? "Resume recording" : "Pause recording")
                }

                Button(action: toggleRecording) {
                    ZStack {
                        Circle()
                            .fill(recorder.isRecording ? Color.red.opacity(0.15) : Color.red)
                            .frame(width: 96, height: 96)
                        if recorder.isRecording {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.red)
                                .frame(width: 36, height: 36)
                        } else {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(.white)
                        }
                    }
                    .overlay(
                        Circle().strokeBorder(Color.red.opacity(0.4), lineWidth: 3)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Start recording")
            }

            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if recorder.isRecording, let deviceName = recorder.inputDeviceName {
                Label("Recording from: \(deviceName)", systemImage: "mic")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if recorder.isRecording, !liveSegments.isEmpty {
                // Rolling tail of the live transcript.
                Text(liveSegments.suffix(2).map(\.text).joined(separator: " "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 32)
                    .animation(.default, value: liveSegments.count)
            }

            Spacer()
        }
        .padding()
        .navigationTitle("Record")
        .alert("Recording Error", isPresented: .init(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            // One-tap record from the session list: recording begins as soon
            // as this screen appears. AudioRecorder.start() awaits the mic
            // permission prompt first, so a first-run grant flows straight
            // into recording without a second tap.
            if autoStart && !recorder.isRecording {
                await startRecording()
            }
        }
        .onChange(of: recorder.interruptionMessage) { _, message in
            // The recorder stopped itself (unrecoverable route change).
            // Finalize the partial recording so no audio is lost, then
            // explain why it ended.
            guard let message else { return }
            if !recorder.isRecording, recorder.currentFileURL != nil {
                finishRecording()
            }
            errorMessage = message
        }
        .onDisappear {
            if recorder.isRecording {
                finishRecording()
            }
        }
    }

    private var statusText: String {
        if recorder.isPaused { return "Paused — tap play to continue" }
        if recorder.isRecording { return "Recording… tap to stop" }
        return "Tap to record"
    }

    private func toggleRecording() {
        if recorder.isRecording {
            finishRecording()
            dismiss()
        } else {
            Task { await startRecording() }
        }
    }

    private func togglePause() {
        if recorder.isPaused {
            do {
                try recorder.resume()
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            recorder.pause()
        }
    }

    private func startRecording() async {
        do {
            let url = try store.newRecordingURL()
            // Live transcription only when the model is already on disk —
            // otherwise buffering would race a large download; the post-hoc
            // path (which triggers the download) handles that recording.
            if TranscriptionModel.selected.isDownloaded {
                let transcription = transcription
                let live = LiveTranscriber(
                    kitProvider: { try await transcription.warmedKit() },
                    onUpdate: { liveSegments = $0 }
                )
                liveTranscriber = live
                recorder.liveTranscriber = live
                // Start the model load now so the first chunk doesn't wait.
                Task { _ = try? await transcription.warmedKit() }
            }
            try await recorder.start(writingTo: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finishRecording() {
        let duration = recorder.stop()
        guard let url = recorder.currentFileURL else { return }
        var session = RecordingSession(
            title: Self.defaultTitle(for: .now),
            duration: duration,
            audioFileName: url.lastPathComponent
        )
        let live = liveTranscriber
        liveTranscriber = nil
        recorder.liveTranscriber = nil
        liveSegments = []

        Task {
            let liveTranscript = await live?.finish() ?? []
            if !liveTranscript.isEmpty {
                session.transcript = liveTranscript
                if let title = TitleSuggester.suggestedTitle(from: liveTranscript) {
                    session.title = title
                }
                store.add(session)
                if SpeakerDetector.isEnabled {
                    transcription.detectSpeakers(for: session, in: store)
                }
            } else {
                // Live transcription unavailable or failed mid-way — the
                // classic full-file path still covers the recording.
                store.add(session)
                transcription.transcribe(session, in: store)
            }
        }
    }

    private static func timeString(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private static func defaultTitle(for date: Date) -> String {
        "\(TitleSuggester.defaultTitlePrefix)\(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

struct LevelMeterView: View {
    let level: Float

    private let segmentCount = 24

    var body: some View {
        GeometryReader { geo in
            let segmentWidth = geo.size.width / CGFloat(segmentCount)
            let litCount = Int(Float(segmentCount) * min(max(level, 0), 1))
            HStack(spacing: segmentWidth * 0.35) {
                ForEach(0..<segmentCount, id: \.self) { index in
                    Capsule()
                        .fill(index < litCount ? color(for: index) : Color.secondary.opacity(0.2))
                }
            }
        }
        .animation(.linear(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }

    private func color(for index: Int) -> Color {
        let fraction = Float(index) / Float(segmentCount)
        if fraction > 0.85 { return .red }
        if fraction > 0.6 { return .yellow }
        return .green
    }
}
