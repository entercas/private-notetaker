#if os(iOS)
import ActivityKit
import Foundation
import NotetakerActivityKit

/// Drives the Lock Screen / Dynamic Island Live Activity while recording.
/// Pure presentation: it publishes only elapsed time and paused state —
/// no audio, no transcript content.
@MainActor
final class RecordingActivityController {
    private var activity: Activity<RecordingActivityAttributes>?

    func recordingStarted() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RecordingActivityAttributes.ContentState(
            timerStart: .now, isPaused: false, pausedElapsed: 0
        )
        activity = try? Activity.request(
            attributes: RecordingActivityAttributes(),
            content: .init(state: state, staleDate: nil)
        )
    }

    func recordingPaused(elapsed: TimeInterval) {
        update(.init(timerStart: .now, isPaused: true, pausedElapsed: elapsed))
    }

    func recordingResumed(elapsed: TimeInterval) {
        update(.init(timerStart: Date.now.addingTimeInterval(-elapsed), isPaused: false, pausedElapsed: 0))
    }

    func recordingStopped() {
        let activity = activity
        self.activity = nil
        Task {
            await activity?.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func update(_ state: RecordingActivityAttributes.ContentState) {
        let activity = activity
        Task {
            await activity?.update(.init(state: state, staleDate: nil))
        }
    }
}
#endif
