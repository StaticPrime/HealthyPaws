import Foundation

/// What past scans add up to.
public struct ScanStatistics: Sendable, Equatable {
    /// How far back to look, and the size of each step along the way.
    public enum Period: String, CaseIterable, Sendable {
        case month, year, all
    }

    /// One day or one month of scanning.
    public struct Step: Sendable, Equatable, Identifiable {
        public var date: Date
        public var scans = 0
        public var checked = 0
        public var threats = 0
        public var id: Date { date }
    }

    /// One kind of scan, or one profile.
    public struct Kind: Sendable, Equatable, Identifiable {
        public var title: String
        public var scans = 0
        public var completed = 0
        public var checked = 0
        public var threats = 0
        /// The time its finished scans took, added up.
        public var completedTime: TimeInterval = 0
        public var last: Date

        public var id: String { title }
        public var averageTime: TimeInterval? { completed > 0 ? completedTime / Double(completed) : nil }
    }

    public var scans = 0
    public var checked = 0
    public var time: TimeInterval = 0
    /// What scans found, and what automatic protection found as files arrived.
    public var foundByScans = 0
    public var foundByProtection = 0
    /// Oldest first, with the quiet days or months between.
    public var steps: [Step] = []
    /// The most recently run first.
    public var kinds: [Kind] = []
    /// Whether each step is a day rather than a month.
    public var isDaily = true

    public var found: Int { foundByScans + foundByProtection }

    public init(scans records: [ScanRecord], findings: [Finding], period: Period, now: Date = Date(),
                calendar: Calendar = .current) {
        isDaily = period == .month
        let unit: Calendar.Component = isDaily ? .day : .month
        func start(of date: Date) -> Date { calendar.dateInterval(of: unit, for: date)?.start ?? date }
        let from: Date? = switch period {
        case .month: calendar.date(byAdding: .day, value: -29, to: start(of: now))
        case .year: calendar.date(byAdding: .month, value: -11, to: start(of: now))
        case .all: nil
        }
        let wanted = records.filter { from == nil || $0.finishedAt >= from! }
        let automatic = findings.filter { $0.automatic == true && (from == nil || $0.date >= from!) }

        var byStep: [Date: Step] = [:]
        var byKind: [String: Kind] = [:]
        for scan in wanted {
            let took = max(0, scan.finishedAt.timeIntervalSince(scan.startedAt))
            scans += 1
            checked += scan.checked
            time += took
            foundByScans += scan.threats

            let date = start(of: scan.finishedAt)
            var step = byStep[date] ?? Step(date: date)
            step.scans += 1
            step.checked += scan.checked
            step.threats += scan.threats
            byStep[date] = step

            var kind = byKind[scan.title] ?? Kind(title: scan.title, last: scan.finishedAt)
            kind.scans += 1
            kind.checked += scan.checked
            kind.threats += scan.threats
            kind.last = max(kind.last, scan.finishedAt)
            if scan.outcome == .completed {
                kind.completed += 1
                kind.completedTime += took
            }
            byKind[scan.title] = kind
        }
        foundByProtection = automatic.count
        for finding in automatic {
            let date = start(of: finding.date)
            var step = byStep[date] ?? Step(date: date)
            step.threats += 1
            byStep[date] = step
        }

        if let first = from ?? byStep.keys.min() {
            var date = start(of: first)
            while date <= now {
                steps.append(byStep[date] ?? Step(date: date))
                guard let next = calendar.date(byAdding: unit, value: 1, to: date), next > date else { break }
                date = next
            }
        }
        kinds = byKind.values.sorted { $0.last > $1.last }
    }
}
