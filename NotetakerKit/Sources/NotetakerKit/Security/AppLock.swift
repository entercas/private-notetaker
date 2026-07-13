import Foundation
import LocalAuthentication

// Optional biometric app lock (hardening pass, docs/BUILD_PLAN.md phase 10).
//
// Uses LAPolicy.deviceOwnerAuthentication: Touch ID / Face ID / Optic ID with
// automatic fallback to the device passcode/password. Only the on/off setting
// lives in UserDefaults — it gates UI rendering, not the store's encryption,
// which is always on (see SessionStore/KeychainKeyStore).
@MainActor
public final class AppLock: ObservableObject {
    public static let enabledDefaultsKey = "appLockEnabled"
    /// How long the app may stay in the background before re-locking.
    private static let relockInterval: TimeInterval = 60

    public static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledDefaultsKey)
    }

    @Published public private(set) var isLocked: Bool
    @Published public private(set) var lastError: String?

    private var backgroundedAt: Date?
    private var isAuthenticating = false

    public init() {
        isLocked = Self.isEnabled
    }

    public func authenticate() {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        lastError = nil

        Task {
            defer { isAuthenticating = false }
            let context = LAContext()
            var policyError: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
                // No passcode/biometrics set up on this device: there is no
                // credential to check against, so locking would brick the app.
                isLocked = false
                return
            }
            do {
                let success = try await context.evaluatePolicy(
                    .deviceOwnerAuthentication,
                    localizedReason: "Unlock your recordings and notes"
                )
                if success {
                    isLocked = false
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    public func didEnterBackground() {
        backgroundedAt = .now
    }

    public func didBecomeActive() {
        guard Self.isEnabled else {
            isLocked = false
            return
        }
        if let backgroundedAt, Date.now.timeIntervalSince(backgroundedAt) > Self.relockInterval {
            isLocked = true
        }
        backgroundedAt = nil
        if isLocked {
            authenticate()
        }
    }
}
