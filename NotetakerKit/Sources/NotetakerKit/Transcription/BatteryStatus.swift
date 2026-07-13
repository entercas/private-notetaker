import Foundation
#if os(iOS)
import UIKit
#else
import IOKit.ps
#endif

enum BatteryStatus {
    /// Battery charge as 0...1 when the device is actively running on
    /// battery power. nil when charging, on AC, or without a battery
    /// (desktop Macs) — no low-battery advice applies then.
    @MainActor
    static func dischargingLevel() -> Double? {
        #if os(iOS)
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        guard device.batteryState == .unplugged, device.batteryLevel >= 0 else { return nil }
        return Double(device.batteryLevel)
        #else
        guard
            let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard
                let description = IOPSGetPowerSourceDescription(blob, source)?
                    .takeUnretainedValue() as? [String: Any],
                description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                let current = description[kIOPSCurrentCapacityKey] as? Int,
                let max = description[kIOPSMaxCapacityKey] as? Int,
                max > 0
            else { continue }
            return Double(current) / Double(max)
        }
        return nil
        #endif
    }
}
