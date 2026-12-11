import Foundation

/// How often a scan is wanted, and at what time. It's never more often than once a day.
public struct ScanTiming: Codable, Sendable, Equatable {
    public enum Frequency: String, Codable, Sendable, CaseIterable {
        case day, week, month
    }

    /// Whether HealthyPaws starts the scan itself at that time. How often counts for reminders either way.
    public var isOn: Bool
    public var every: Frequency
    public var hour: Int
    public var minute: Int
    /// For a weekly one, 1 being Sunday.
    public var weekday: Int
    /// For a monthly one, from 1 to 28, so that every month has it.
    public var day: Int

    public init(isOn: Bool = true, every: Frequency, hour: Int = 12, minute: Int = 0, weekday: Int = 2, day: Int = 1) {
        self.isOn = isOn
        self.every = every
        self.hour = hour
        self.minute = minute
        self.weekday = weekday
        self.day = day
    }

    /// How long after its time a scan still starts, when the Mac was asleep or busy with another at the moment.
    public static let grace: TimeInterval = 60 * 60

    private var parts: DateComponents {
        var parts = DateComponents()
        parts.hour = hour
        parts.minute = minute
        if every == .week { parts.weekday = weekday }
        if every == .month { parts.day = day }
        return parts
    }

    /// The latest time at or before `now` that it falls on. It's looked for forwards, from a while back: Foundation's
    /// own search backwards passes over a monthly time on the day itself.
    public func latest(before now: Date, calendar: Calendar = .current) -> Date? {
        let unit: Calendar.Component = switch every {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        guard var from = calendar.date(byAdding: unit, value: -2, to: now) else { return nil }
        var latest: Date?
        while let time = next(after: from, calendar: calendar), time <= now {
            latest = time
            from = time
        }
        return latest
    }

    /// The next time after `now`.
    public func next(after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }

    /// Whether to start it now: it's on, and its time has just come, since it was last seen to. A time that passed while
    /// the Mac was off isn't made up for: the scan shows as due instead.
    public func isTime(since handled: Date, now: Date, calendar: Calendar = .current) -> Bool {
        guard isOn, let latest = latest(before: now, calendar: calendar) else { return false }
        return latest > handled && now.timeIntervalSince(latest) <= Self.grace
    }
}
