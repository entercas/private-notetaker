import SwiftUI

public struct ContentView: View {
    @StateObject private var appLock = AppLock()
    @Environment(\.scenePhase) private var scenePhase
    /// Session content is never built before the first unlock. After that it
    /// stays in the hierarchy across re-locks (so in-flight transcription and
    /// note requests survive), hidden behind the opaque lock screen.
    @State private var hasUnlockedOnce = false

    public init() {}

    public var body: some View {
        ZStack {
            if hasUnlockedOnce {
                SessionListView()
                    .redacted(reason: appLock.isLocked ? .placeholder : [])
                    .blur(radius: appLock.isLocked ? 24 : 0)
                    .allowsHitTesting(!appLock.isLocked)
            }
            if appLock.isLocked {
                LockScreenView(appLock: appLock)
            }
        }
        .frame(minWidth: 320, minHeight: 400)
        .task {
            if appLock.isLocked {
                appLock.authenticate()
            } else {
                hasUnlockedOnce = true
            }
        }
        .onChange(of: appLock.isLocked) { _, locked in
            if !locked {
                hasUnlockedOnce = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                appLock.didEnterBackground()
            case .active:
                appLock.didBecomeActive()
            default:
                break
            }
        }
        #if os(iOS)
        // iOS captures an app-switcher screenshot during the .inactive
        // transition, before .background fires. Cover the window with an
        // opaque layer so the snapshot never contains session content.
        .overlay {
            if scenePhase != .active {
                Rectangle()
                    .fill(.background)
                    .ignoresSafeArea()
            }
        }
        #endif
    }
}
