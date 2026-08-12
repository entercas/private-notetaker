import ActivityKit
import NotetakerActivityKit
import SwiftUI
import WidgetKit

@main
struct RecorderWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RecordingLiveActivity()
    }
}

/// Lock Screen banner + Dynamic Island for an in-progress recording.
/// Shows only elapsed time and paused state — never any content.
struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            // Lock Screen / banner presentation.
            HStack(spacing: 12) {
                statusIcon(context.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.isPaused ? "Recording paused" : "Recording")
                        .font(.headline)
                    Text("PrivateNotetaker · on-device only")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                timerText(context.state)
                    .font(.title2.monospacedDigit())
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.6))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    statusIcon(context.state)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.isPaused ? "Recording paused" : "Recording")
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    timerText(context.state)
                        .font(.title3.monospacedDigit())
                        .padding(.trailing, 4)
                }
            } compactLeading: {
                statusIcon(context.state)
            } compactTrailing: {
                timerText(context.state)
                    .font(.caption.monospacedDigit())
                    .frame(maxWidth: 44)
            } minimal: {
                statusIcon(context.state)
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ state: RecordingActivityAttributes.ContentState) -> some View {
        Image(systemName: state.isPaused ? "pause.circle.fill" : "record.circle")
            .foregroundStyle(state.isPaused ? .orange : .red)
    }

    @ViewBuilder
    private func timerText(_ state: RecordingActivityAttributes.ContentState) -> some View {
        if state.isPaused {
            Text(Duration.seconds(state.pausedElapsed).formatted(.time(pattern: .minuteSecond)))
        } else {
            // System-driven timer: ticks on its own with no activity updates.
            Text(
                timerInterval: state.timerStart...Date(timeIntervalSinceNow: 60 * 60 * 24),
                countsDown: false
            )
        }
    }
}
