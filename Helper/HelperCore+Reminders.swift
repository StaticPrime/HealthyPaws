import Foundation
import HealthyPawsKit

extension HelperCore {
    /// Debug builds can pretend everything happened some days ago, to try each reminder:
    /// `defaults write com.pugglesoft.HealthyPaws.Helper HPDaysAhead -int 8`, and delete it afterwards.
    nonisolated static var clockShift: TimeInterval {
        #if DEBUG
        Double(UserDefaults.standard.integer(forKey: "HPDaysAhead")) * Health.day
        #else
        0
        #endif
    }

    /// Colours the paw for what's falling behind and, when `telling`, gives the reminders that are due. What was never
    /// done counts from HealthyPaws' first run.
    func remind(telling: Bool = true) {
        let now = Date() + Self.clockShift
        let first = saved.firstRun ?? Date()
        let since: [ReminderSubject: Date] = [.systemScan: lastSystemScan ?? first, .fullScan: lastFullScan ?? first,
                                              .definitions: saved.definitions.lastSucceeded ?? first]
        // Each scan is wanted as often as its schedule says.
        let every: [ReminderSubject: ScanTiming.Frequency] = [.systemScan: settings.systemTiming.every,
                                                              .fullScan: settings.deepTiming.every]
        let urgency = since.map { subject, date in subject.urgency(since: date, now: now, every: every[subject]) }.max()
            ?? Urgency.none
        let state = snapshot
        let dueScans = [ScanKind.system, .fullSystem].filter { Health.offers($0, state) }
        if urgency != self.urgency || dueScans != self.dueScans {
            self.urgency = urgency
            self.dueScans = dueScans
            changed()
        }
        guard telling, !isScanning else { return }
        var clock = saved.reminders ?? ReminderClock()
        let due = clock.reminders(since: since, now: now, every: every, notifications: settings.remindsWithNotifications,
                                  popUps: settings.remindsWithPopUps)
        guard clock != saved.reminders else { return }
        saved.reminders = clock
        save()
        due.forEach { onNotice(.reminder($0)) }
    }

    /// What can be scheduled: the Deep Scan first, as it's the bigger of two that fall together.
    private func schedules(in settings: PawsSettings) -> [(key: String, timing: ScanTiming, request: ScanRequest)] {
        [("deep", settings.deepTiming, ScanRequest(kind: .fullSystem)),
         ("system", settings.systemTiming, ScanRequest(kind: .system))]
            + settings.profiles.map { ($0.id.uuidString, $0.timing, ScanRequest(kind: .profile, profile: $0.id)) }
    }

    /// Starts a scheduled scan whose time has just come. One that falls while another scan runs waits for it, for up to
    /// an hour; one missed with the Mac off isn't made up for, and shows as due instead.
    func runSchedules() {
        guard !isScanning else { return }
        let now = Date()
        for schedule in schedules(in: settings) {
            guard let seen = saved.scheduled?[schedule.key], schedule.timing.isTime(since: seen, now: now) else { continue }
            saved.scheduled?[schedule.key] = now
            // A Deep Scan that checks all a System Scan would stands in for one that falls at the same time.
            if schedule.key == "deep", settings.systemTypes.isSubset(of: settings.deepTypes) {
                saved.scheduled?["system"] = now
            }
            save()
            if startScan(schedule.request) == nil { return }
        }
    }

    /// A schedule counts from when it's set up or changed: a time already gone by that day isn't made up for.
    func markSchedules(was old: PawsSettings? = nil) {
        let before = old.map { Dictionary(schedules(in: $0).map { ($0.key, $0.timing) }) { first, _ in first } } ?? [:]
        var marked: [String: Date] = [:]
        for schedule in schedules(in: settings) where schedule.timing.isOn {
            let changed = old != nil && before[schedule.key] != schedule.timing
            marked[schedule.key] = changed ? Date() : saved.scheduled?[schedule.key] ?? Date()
        }
        guard marked != saved.scheduled else { return }
        saved.scheduled = marked
        save()
    }
}
