import Foundation

/// The one thing to say about how the Mac stands: what Home and the menu-bar panel lead with.
public enum Health: Equatable, Sendable {
    case threats(Int)
    case scanning(ScanKind)
    /// The definitions haven't downloaded yet.
    case needsDefinitions
    case needsFullDiskAccess
    /// New definitions are being fetched.
    case updatingDefinitions
    /// No successful check for definitions in some days.
    case oldDefinitions(days: Int)
    /// A newer version of HealthyPaws is ready to install.
    case appUpdate(String)
    /// The scan wanted now. Of several, the quickest is asked for first.
    case scanDue(DueScan)
    /// Automatic protection has been turned off.
    case protectionOff
    case healthy

    public static let day: TimeInterval = 24 * 60 * 60

    public struct DueScan: Equatable, Sendable {
        public var kind: ScanKind
        /// Days since it was last done; nil when it never has been.
        public var days: Int?
        public var overdue: Bool

        public init(_ kind: ScanKind, days: Int?, overdue: Bool = false) {
            self.kind = kind
            self.days = days
            self.overdue = overdue
        }
    }

    public static func of(_ snapshot: HelperSnapshot, now: Date = Date()) -> Health {
        // Other systems' malware can't harm this Mac, so it doesn't change how the Mac stands.
        let threats = snapshot.openFindings.threats.count
        if threats > 0 { return .threats(threats) }
        if let scan = snapshot.scan { return .scanning(scan.kind) }
        if !snapshot.definitions.isReady { return .needsDefinitions }
        if !snapshot.hasFullDiskAccess { return .needsFullDiskAccess }
        if snapshot.definitions.isUpdating { return .updatingDefinitions }
        if let checked = snapshot.definitions.lastChecked, snapshot.definitions.error != nil {
            let reference = snapshot.definitions.lastUpdated ?? checked
            let days = Int(now.timeIntervalSince(reference) / day)
            if days >= 3 { return .oldDefinitions(days: days) }
        }
        if let version = snapshot.updateAvailable { return .appUpdate(version) }
        if let scan = nextScan(snapshot, now: now) { return .scanDue(scan) }
        return snapshot.settings.protectsAutomatically ? .healthy : .protectionOff
    }

    /// The one scan to ask for now: a Quick Scan before a System Scan, and that before a Deep Scan. A Quick Scan is
    /// wanted daily, the others as often as they're set to be. A longer scan counts as the shorter ones it takes in.
    public static func nextScan(_ snapshot: HelperSnapshot, now: Date = Date()) -> DueScan? {
        func days(_ date: Date?) -> Int? { date.map { Int(now.timeIntervalSince($0) / day) } }
        let quick = [snapshot.lastQuickScan, snapshot.lastSystemScan, snapshot.lastFullScan].compactMap { $0 }.max()
        if quick.map({ now.timeIntervalSince($0) >= day }) ?? true { return DueScan(.quick, days: days(quick)) }
        for kind in [ScanKind.system, .fullSystem] {
            let urgency = urgency(kind, snapshot, now: now)
            guard urgency != Urgency.none else { continue }
            let last = kind == .fullSystem ? snapshot.lastFullScan : snapshot.lastSystemScan
            return DueScan(kind, days: days(last), overdue: urgency == .overdue)
        }
        return nil
    }

    /// How far behind the System Scan or Deep Scan is; nil when it has never been done.
    private static func urgency(_ kind: ScanKind, _ snapshot: HelperSnapshot, now: Date) -> Urgency? {
        let deep = kind == .fullSystem
        let last = deep ? snapshot.lastFullScan : snapshot.lastSystemScan
        let timing = deep ? snapshot.settings.deepTiming : snapshot.settings.systemTiming
        return last.map { (deep ? ReminderSubject.fullScan : .systemScan).urgency(since: $0, now: now, every: timing.every) }
    }

    /// Whether the menu-bar panel offers a scan. A Quick Scan always is; a System Scan or Deep Scan only when it's due:
    /// never done, or not for as long as it's wanted.
    public static func offers(_ kind: ScanKind, _ snapshot: HelperSnapshot, now: Date = Date()) -> Bool {
        guard kind == .system || kind == .fullSystem else { return true }
        return urgency(kind, snapshot, now: now) != Urgency.none
    }

    public var headline: String {
        switch self {
        case .threats(1): "1 threat needs your attention"
        case let .threats(count): "\(count) threats need your attention"
        case let .scanning(kind): "\(kind.title) is running"
        case .needsDefinitions: "Getting the virus definitions"
        case .needsFullDiskAccess: "HealthyPaws needs Full Disk Access"
        case .updatingDefinitions: "Updating the virus definitions"
        case .oldDefinitions: "The virus definitions are out of date"
        case let .appUpdate(version): "HealthyPaws \(version) is available"
        case let .scanDue(scan): scan.days == nil ? "Run your first \(scan.kind.title)" : "A \(scan.kind.title) is due"
        case .protectionOff: "Automatic protection is off"
        case .healthy: "Everything is healthy!"
        }
    }

    public var detail: String {
        switch self {
        case .threats: "Move what was found to the Dog House, or say it’s fine."
        case .scanning: "Sniffing through your files…"
        case .needsDefinitions: "This takes a minute or two the first time."
        case .needsFullDiskAccess: "Without it, macOS keeps parts of your Mac from being checked."
        case .updatingDefinitions: "HealthyPaws is getting the latest ones. You can carry on while it does."
        case let .oldDefinitions(days): "The last successful update was \(days) days ago."
        case .appUpdate: "macOS asks for your password to install it."
        case let .scanDue(scan): Self.account(of: scan)
        case .protectionOff: "New files are only checked when you scan."
        case .healthy: "Nothing needs doing. Good dog."
        }
    }

    /// When it was last done, or what it's for when it never has been.
    private static func account(of scan: DueScan) -> String {
        if let days = scan.days {
            return days == 1 ? "The last one was yesterday." : "The last one was \(days) days ago."
        }
        return switch scan.kind {
        case .quick: "It checks where malware usually lands."
        case .system: "It checks your whole Mac and attached disks."
        default: "It’s the most thorough check of your whole Mac."
        }
    }

    public enum Mood: Equatable, Sendable { case good, caution, overdue, alarm }

    public var mood: Mood {
        switch self {
        case .threats: .alarm
        case .healthy, .scanning, .updatingDefinitions: .good
        case let .scanDue(scan) where scan.overdue: .overdue
        default: .caution
        }
    }
}
