import Foundation
import Testing
@testable import HealthyPawsKit
import PawsWire

@Suite("What Home says first")
struct HealthTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var healthy: HelperSnapshot {
        HelperSnapshot(hasFullDiskAccess: true,
                       definitions: DefinitionsStatus(versions: DefinitionVersions(daily: 1, main: 1, bytecode: 1)),
                       lastSystemScan: now.addingTimeInterval(-3600), lastFullScan: now.addingTimeInterval(-3600))
    }

    @Test("Threats come first, then what's missing, then updates, then what's due")
    func order() {
        var snapshot = healthy
        #expect(Health.of(snapshot, now: now) == .healthy)
        snapshot.lastFullScan = now.addingTimeInterval(-31 * Health.day)
        #expect(Health.of(snapshot, now: now) == .scanDue(.init(.fullSystem, days: 31)))
        // Wanted daily, an eight-day gap is overdue.
        snapshot.lastSystemScan = now.addingTimeInterval(-8 * Health.day)
        snapshot.lastQuickScan = now.addingTimeInterval(-3600)
        snapshot.settings.systemTiming.every = .day
        #expect(Health.of(snapshot, now: now) == .scanDue(.init(.system, days: 8, overdue: true)))
        #expect(Health.of(snapshot, now: now).mood == .overdue)
        snapshot.updateAvailable = "1.1"
        #expect(Health.of(snapshot, now: now) == .appUpdate("1.1"))
        snapshot.definitions.error = "offline"
        snapshot.definitions.lastChecked = now
        snapshot.definitions.lastUpdated = now.addingTimeInterval(-4 * Health.day)
        #expect(Health.of(snapshot, now: now) == .oldDefinitions(days: 4))
        snapshot.definitions.isUpdating = true
        #expect(Health.of(snapshot, now: now) == .updatingDefinitions)
        snapshot.hasFullDiskAccess = false
        #expect(Health.of(snapshot, now: now) == .needsFullDiskAccess)
        snapshot.definitions.versions = nil
        #expect(Health.of(snapshot, now: now) == .needsDefinitions)
        snapshot.openFindings = [Finding(scanID: UUID(), path: "/a", name: "n", source: .definitions, date: now)]
        #expect(Health.of(snapshot, now: now) == .threats(1))
        #expect(Health.of(snapshot, now: now).mood == .alarm)
    }

    @Test("A type's count takes in Apple's rules for the Mac and the community's of that type: catches either going missing, or into the wrong type")
    func countedByType() {
        var definitions = DefinitionsStatus(counts: ["mac": 100, "windows": 200], appleRules: 5)
        #expect(definitions.count(of: .mac) == 105)
        #expect(definitions.count(of: .windows) == 200)
        #expect(definitions.count(of: .linux) == nil)
        definitions.communityCounts = ["mac": 10, "windows": 20]
        #expect(definitions.count(of: .mac) == 115)
        #expect(definitions.count(of: .windows) == 220)
    }

    @Test("The definitions' server isn't asked again within a day of answering: catches a failed check, or definitions gone missing, holding Update Now back")
    func freshForADay() {
        var definitions = healthy.definitions
        #expect(!definitions.isFresh(now: now))
        // A check that got no answer leaves nothing to wait for.
        (definitions.lastChecked, definitions.error) = (now, "offline")
        #expect(!definitions.isFresh(now: now))
        definitions.lastSucceeded = now.addingTimeInterval(-86_399)
        #expect(definitions.isFresh(now: now))
        definitions.lastSucceeded = now.addingTimeInterval(-86_400)
        #expect(!definitions.isFresh(now: now))
        definitions.lastSucceeded = now
        definitions.versions = nil
        #expect(!definitions.isFresh(now: now))
    }

    @Test("One scan is asked for at a time, Quick before System before Deep: catches three being listed at once")
    func oneAtATime() {
        var snapshot = healthy
        (snapshot.lastSystemScan, snapshot.lastFullScan) = (nil, nil)
        #expect(Health.nextScan(snapshot, now: now) == .init(.quick, days: nil))
        snapshot.lastQuickScan = now.addingTimeInterval(-23 * 3600)
        #expect(Health.nextScan(snapshot, now: now) == .init(.system, days: nil))
        snapshot.lastQuickScan = now.addingTimeInterval(-25 * 3600)
        #expect(Health.nextScan(snapshot, now: now) == .init(.quick, days: 1))
        // A longer scan counts as the shorter ones.
        snapshot.lastSystemScan = now.addingTimeInterval(-3600)
        #expect(Health.nextScan(snapshot, now: now) == .init(.fullSystem, days: nil))
        snapshot.lastFullScan = snapshot.lastSystemScan
        #expect(Health.nextScan(snapshot, now: now) == nil)
    }

    @Test("The menu-bar panel always offers a Quick Scan, and the longer scans when they're due")
    func offered() {
        func offered(_ snapshot: HelperSnapshot) -> [ScanKind] {
            [ScanKind.quick, .system, .fullSystem].filter { Health.offers($0, snapshot, now: now) }
        }
        var snapshot = healthy
        #expect(offered(snapshot) == [.quick])
        snapshot.lastSystemScan = now.addingTimeInterval(-7 * Health.day)
        #expect(offered(snapshot) == [.quick, .system])
        snapshot.lastFullScan = now.addingTimeInterval(-30 * Health.day)
        #expect(offered(snapshot) == [.quick, .system, .fullSystem])
        (snapshot.lastSystemScan, snapshot.lastFullScan) = (nil, nil)
        #expect(offered(snapshot) == [.quick, .system, .fullSystem])
    }
}

@Suite("What past scans add up to")
struct StatisticsTests {
    @Test("Totals, a step for each day or month, and a line for each kind of scan")
    func totals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = try Date("2027-03-10T15:00:00Z", strategy: .iso8601)
        func scan(_ kind: ScanKind, daysAgo: Double, took: TimeInterval, checked: Int, threats: Int = 0,
                  outcome: ScanOutcome = .completed, name: String? = nil) -> ScanRecord {
            let end = now - daysAgo * 86400
            var record = ScanRecord(id: UUID(), kind: kind, deep: false, startedAt: end - took, finishedAt: end,
                                    outcome: outcome, checked: checked, threats: threats)
            record.name = name
            return record
        }
        let scans = [scan(.system, daysAgo: 0, took: 100, checked: 50, threats: 1),
                     scan(.system, daysAgo: 1, took: 300, checked: 70),
                     scan(.system, daysAgo: 1, took: 10, checked: 5, outcome: .stopped),
                     scan(.profile, daysAgo: 40, took: 60, checked: 9, name: "Post")]
        var caught = Finding(scanID: UUID(), path: "/a", name: "n", source: .definitions, date: now - 86400)
        caught.automatic = true

        let month = ScanStatistics(scans: scans, findings: [caught], period: .month, now: now, calendar: calendar)
        #expect(month.scans == 3 && month.checked == 125 && month.time == 410)
        #expect(month.foundByScans == 1 && month.foundByProtection == 1 && month.found == 2)
        #expect(month.isDaily && month.steps.count == 30)
        #expect(month.steps.suffix(2).map(\.checked) == [75, 50] && month.steps.suffix(2).map(\.threats) == [1, 1])
        let system = try #require(month.kinds.first)
        #expect(system.title == "System Scan" && system.scans == 3 && system.completed == 2 && system.averageTime == 200)

        let all = ScanStatistics(scans: scans, findings: [caught], period: .all, now: now, calendar: calendar)
        #expect(all.scans == 4 && !all.isDaily && all.steps.count == 3)
        #expect(all.kinds.map(\.title) == ["System Scan", "Post"])
        #expect(ScanStatistics(scans: [], findings: [], period: .all, now: now, calendar: calendar).steps.isEmpty)
    }
}
