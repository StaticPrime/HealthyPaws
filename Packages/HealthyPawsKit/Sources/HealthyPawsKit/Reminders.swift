import Foundation

/// How pressing a reminder is: the paw turns yellow when something is due, and orange when it's overdue.
public enum Urgency: Int, Codable, Sendable, Comparable {
    case none, due, overdue

    public static func < (left: Urgency, right: Urgency) -> Bool { left.rawValue < right.rawValue }
}

/// What a reminder is about.
public enum ReminderSubject: String, Codable, Sendable, CaseIterable {
    case systemScan, fullScan, definitions

    private static let day: TimeInterval = 24 * 60 * 60

    /// How often it's wanted when nothing else is said.
    public var usual: ScanTiming.Frequency { self == .fullScan ? .month : .week }

    /// Days without it after which it's due, overdue, and asked about in a pop-up. A scan's follow how often it's wanted.
    private func days(_ every: ScanTiming.Frequency) -> (due: Double, overdue: Double?, popUp: Double?) {
        guard self != .definitions else { return (3, nil, nil) }
        return switch every {
        case .day: (1, 7, 8)
        case .week: (7, 30, 35)
        case .month: (30, 60, 65)
        }
    }

    /// `since` is when it was last done, or when HealthyPaws was first run.
    public func urgency(since: Date, now: Date, every: ScanTiming.Frequency? = nil) -> Urgency {
        let days = days(every ?? usual)
        let age = now.timeIntervalSince(since) / Self.day
        if let overdue = days.overdue, age >= overdue { return .overdue }
        return age >= days.due ? .due : .none
    }

    public func asks(since: Date, now: Date, every: ScanTiming.Frequency? = nil) -> Bool {
        days(every ?? usual).popUp.map { now.timeIntervalSince(since) / Self.day >= $0 } ?? false
    }
}

public struct Reminder: Equatable, Sendable {
    public enum Form: Sendable { case notification, popUp }

    public var form: Form
    public var subject: ReminderSubject
    public var urgency: Urgency
    public var days: Int
}

/// Says which reminders to give now. Each notification is given once for each time a scan falls behind, and there's at
/// most one pop-up a day.
public struct ReminderClock: Codable, Sendable, Equatable {
    /// For each notification given, the last-done date it was given about.
    var told: [String: Date] = [:]
    var lastPopUp: Date?

    public init() {}

    public static let popUpGap: TimeInterval = 24 * 60 * 60

    public mutating func reminders(since: [ReminderSubject: Date], now: Date,
                                   every: [ReminderSubject: ScanTiming.Frequency] = [:], notifications: Bool = true,
                                   popUps: Bool = true) -> [Reminder] {
        var found: [Reminder] = []
        for subject in ReminderSubject.allCases {
            guard notifications, let date = since[subject] else { continue }
            let urgency = subject.urgency(since: date, now: now, every: every[subject])
            guard urgency != .none, told["\(subject.rawValue).\(urgency.rawValue)"] != date else { continue }
            // The less pressing ones are passed over once a more pressing one is given.
            for passed in 1 ... urgency.rawValue { told["\(subject.rawValue).\(passed)"] = date }
            found.append(Reminder(form: .notification, subject: subject, urgency: urgency,
                                  days: Int(now.timeIntervalSince(date) / (24 * 60 * 60))))
        }
        // A Deep Scan covers a System Scan, so it's asked about first.
        if popUps, lastPopUp.map({ now.timeIntervalSince($0) >= Self.popUpGap }) ?? true {
            for subject in [ReminderSubject.fullScan, .systemScan] {
                guard let date = since[subject], subject.asks(since: date, now: now, every: every[subject]) else { continue }
                lastPopUp = now
                found.append(Reminder(form: .popUp, subject: subject,
                                      urgency: subject.urgency(since: date, now: now, every: every[subject]),
                                      days: Int(now.timeIntervalSince(date) / (24 * 60 * 60))))
                break
            }
        }
        return found
    }
}
