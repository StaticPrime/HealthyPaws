import CoreGraphics
import Foundation
import HealthyPawsKit
import IOKit.ps

/// What the Mac says about whether to hold a scan, and what HealthyPaws may read.
nonisolated enum MacState {
    /// Why a scan should wait, if it should.
    static func reasonToWait() -> PauseReason? {
        let process = ProcessInfo.processInfo
        if process.isLowPowerModeEnabled { return .lowPowerMode }
        if process.thermalState == .serious || process.thermalState == .critical { return .hot }
        if isBatteryLow() { return .lowBattery }
        return nil
    }

    /// How long since the keyboard, mouse or trackpad was last touched.
    static func idleTime() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// On battery, with less than a fifth left.
    private static func isBatteryLow() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return sources.contains { source in
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                  let now = values[kIOPSCurrentCapacityKey] as? Int, let full = values[kIOPSMaxCapacityKey] as? Int,
                  full > 0 else { return false }
            return now * 100 / full < 20
        }
    }

    /// Whether macOS lets HealthyPaws Helper read everything: only then can it open files that macOS keeps from apps.
    /// Anyone may read these by their permissions, so only that stands in the way. Any one opening is enough, as not
    /// every Mac has every one of them.
    static func hasFullDiskAccess() -> Bool {
        ["/Library/Application Support/com.apple.TCC/TCC.db", "/Library/Preferences/com.apple.TimeMachine.plist",
         NSHomeDirectory() + "/Library/Safari/Bookmarks.plist"].contains { path in
            let descriptor = open(path, O_RDONLY)
            if descriptor >= 0 { close(descriptor) }
            return descriptor >= 0
        }
    }

    /// About how many files the startup disk holds, to say how far a first scan is.
    static func filesOnStartupDisk() -> Int? {
        var info = statfs()
        guard statfs(TreeWalker.dataVolume, &info) == 0, info.f_files > info.f_ffree else { return nil }
        return Int(info.f_files - info.f_ffree)
    }
}
