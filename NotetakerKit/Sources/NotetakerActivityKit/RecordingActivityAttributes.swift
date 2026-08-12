// ActivityKit exists in the macOS SDK but its API is unavailable there,
// so gate on platform rather than canImport.
#if os(iOS)
import ActivityKit
import Foundation

/// Shared between the app (which starts/updates the Live Activity) and the
/// widget extension (which renders it). Contains only presentation state —
/// no recording content.
public struct RecordingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Anchor such that `now - timerStart == elapsed recording time`,
        /// letting the system timer text tick without pushed updates.
        public var timerStart: Date
        public var isPaused: Bool
        /// Elapsed seconds frozen at the moment of pausing, for static
        /// display while paused.
        public var pausedElapsed: TimeInterval

        public init(timerStart: Date, isPaused: Bool, pausedElapsed: TimeInterval) {
            self.timerStart = timerStart
            self.isPaused = isPaused
            self.pausedElapsed = pausedElapsed
        }
    }

    public init() {}
}
#endif
