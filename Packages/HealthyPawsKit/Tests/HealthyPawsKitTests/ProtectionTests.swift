import Foundation
import Testing
@testable import HealthyPawsKit
import PawsWire

@Suite("What automatic protection looks at")
struct ProtectionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A pretend home folder, kept apart from the temporary folders that are watched in earnest.
    private func home() throws -> (TemporaryFolder, String) {
        let folder = try TemporaryFolder()
        return (folder, TreeWalker.usualPath(folder.url.resolvingSymlinksInPath().path))
    }

    private func info(_ path: String) -> stat {
        var info = stat()
        #expect(lstat(path, &info) == 0)
        return info
    }

    private func filter(_ home: String, excluded: [String] = [], fullDiskAccess: Bool = true) -> ProtectionFilter {
        ProtectionFilter(.init(home: home, temporary: ["/private/var/folders/xx/yy/T"], excluded: excluded,
                               own: [home + "/Library/Application Support/HealthyPaws"],
                               hasFullDiskAccess: fullDiskAccess))
    }

    @Test("Watched places are looked at; elsewhere in the home folder only what was downloaded or can be run")
    func places() throws {
        let (folder, home) = try home()
        let filter = filter(home)
        #expect(filter.group(of: home + "/Downloads/a.pkg") == .downloads)
        #expect(filter.group(of: home + "/Library/LaunchAgents/a.plist") == .startup)
        #expect(filter.group(of: home + "/.helper") == .hiding)
        #expect(filter.group(of: "/private/tmp/x") == .temporary)
        #expect(filter.group(of: "/Applications/A.app/Contents/MacOS/A") == .applications)
        #expect(filter.group(of: home + "/Projects/a.sh") == nil)
        #expect(filter.roots.contains(home) && filter.roots.contains("/private/tmp") && filter.roots.contains("/Applications"))
        // What's inside the home folder is covered by watching it.
        #expect(!filter.roots.contains(home + "/Downloads"))

        let plain = try folder.write("Projects/plain.sh", "#!/bin/sh")
        let runs = try folder.write("Projects/runs.sh", "#!/bin/sh", mode: 0o755)
        let marked = try folder.write("Projects/marked.sh", "#!/bin/sh")
        #expect(setxattr(marked, "com.apple.quarantine", "0081;0;Safari;", 14, 0, 0) == 0)
        let download = try folder.write("Downloads/a.sh", "#!/bin/sh")
        func wants(_ path: String) -> Bool {
            let usual = TreeWalker.usualPath(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
            return filter.wants(usual, info(usual))
        }
        #expect(!wants(plain))
        #expect(wants(runs))
        #expect(wants(marked))
        #expect(wants(download))
        // A database is left alone, unless it can be run.
        #expect(!wants(try folder.write("Library/Application Support/App/data.sqlite", "x")))
        #expect(wants(try folder.write("Library/Application Support/App/evil.log", "#!/bin/sh", mode: 0o755)))
    }

    @Test("Partial downloads, HealthyPaws' own folders, build folders and exclusions are left alone")
    func ignored() throws {
        let (_, home) = try home()
        let filter = filter(home, excluded: [home + "/Keep"])
        for path in ["/Downloads/a.dmg.crdownload", "/Downloads/a.part", "/Downloads/a.dmg.download/a.dmg",
                     "/Library/Application Support/HealthyPaws/Dog House.noindex/x",
                     "/Library/Containers/com.pugglesoft.HealthyPaws.Scanner/Data/tmp/x",
                     "/Library/Developer/Xcode/DerivedData/A/Build/a", "/GitHub/A/build/DerivedData/a",
                     "/GitHub/A/.build/debug/a", "/Keep/a.sh"] {
            #expect(filter.isIgnored(home + path), "\(path)")
        }
        #expect(!filter.isIgnored(home + "/Keeper/a.sh"))
        #expect(!filter.isIgnored(home + "/Downloads/a.dmg"))
        // Other apps' folders are only looked into with Full Disk Access.
        let inContainer = home + "/Library/Containers/com.example.app/Data/x"
        #expect(!filter.isIgnored(inContainer))
        #expect(self.filter(home, fullDiskAccess: false).isIgnored(inContainer))
    }

    @Test("A file waits until it's left alone; an app's files wait together")
    func waiting() throws {
        let (folder, home) = try home()
        let queue = ChangeQueue(filter: filter(home))
        let download = home + "/Downloads/a.sh"
        try folder.write("Downloads/a.sh", "#!/bin/sh")
        try folder.write("Downloads/b.dmg.crdownload", "x")
        var added = queue.take([FileEvent(path: download), FileEvent(path: home + "/Downloads/b.dmg.crdownload"),
                                FileEvent(path: home + "/Downloads/gone"), FileEvent(path: home + "/Downloads", isFolder: true)],
                               now: now)
        #expect(added.count == 1 && added.sawDownloadStarting)
        #expect(queue.ready(now: now + 0.5).isEmpty)
        // It changes again: the wait starts over.
        _ = queue.take([FileEvent(path: download)], now: now + 0.8)
        #expect(queue.ready(now: now + 1.2).isEmpty)
        #expect(queue.ready(now: now + 1.9) == [download])
        #expect(queue.isEmpty)

        // A file that never stops changing is read after a minute.
        for second in 0 ... 60 { _ = queue.take([FileEvent(path: download)], now: now + Double(second)) }
        #expect(queue.ready(now: now + 60.1) == [download])

        try folder.write("Applications/A.app/Contents/MacOS/A", "#!/bin/sh")
        try folder.write("Applications/A.app/Contents/Resources/b.sh", "#!/bin/sh")
        _ = queue.take([FileEvent(path: home + "/Applications/A.app/Contents/MacOS/A")], now: now)
        _ = queue.take([FileEvent(path: home + "/Applications/A.app/Contents/Resources/b.sh")], now: now + 2)
        #expect(queue.ready(now: now + 4).isEmpty)
        #expect(queue.ready(now: now + 5.1).count == 2)

        // A folder moved here whole is gone through.
        try folder.write("Downloads/Folder/c.sh", "#!/bin/sh")
        added = queue.take([FileEvent(path: home + "/Downloads/Folder", isFolder: true, isRenamed: true)], now: now)
        #expect(added.count == 1 && queue.ready(now: now + 3) == [home + "/Downloads/Folder"])
    }

    @Test("Changes macOS lost track of are reported, and only what changed since is read")
    func lost() throws {
        let (folder, home) = try home()
        let queue = ChangeQueue(filter: filter(home), now: now)
        _ = queue.take([], now: now + 5)
        let gap = [FileEvent(path: home, isFolder: true, needsRescan: true)]
        var added = queue.take(gap, now: now + 9)
        #expect(added.lost == [home] && added.lostSince == now + 5 && added.count == 0 && queue.isEmpty)
        // Said again while the changes keep coming: still counted from the last time nothing was missing.
        added = queue.take(gap, now: now + 12)
        #expect(added.lostSince == now + 5)

        let file = info(try folder.write("Downloads/a.sh", "#!/bin/sh"))
        #expect(ChangeQueue.changed(file, since: Date()))
        #expect(ChangeQueue.changed(file, since: Date() + 30))
        #expect(!ChangeQueue.changed(file, since: Date() + 120))
    }

    @Test("A browser found by its app keeps its history and cookies unread")
    func privacy() throws {
        let (_, home) = try home()
        let browser = Browser(id: "com.example.browser", name: "New", appPath: "/Applications/New.app",
                              folders: [home + "/Library/Application Support/Example/Browser"])
        let filter = ProtectionFilter(.init(home: home, browsers: [browser]))
        let profile = home + "/Library/Application Support/Example/Browser/Default"
        #expect(filter.isIgnored(profile + "/Cookies") && filter.isIgnored(profile + "/History"))
        #expect(filter.isIgnored(profile + "/Sessions/Tabs_1"))
        #expect(!filter.isIgnored(profile + "/Extensions/abc/script.js"))
        #expect(!filter.isIgnored(home + "/Documents/History"))
    }

    @Test("A Chromium cache entry's content is taken from inside it, when it's something that can carry a threat")
    func cache() throws {
        let folder = try TemporaryFolder()
        func little(_ value: UInt64, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        func entry(_ content: [UInt8], key: String = "https://example.com/get", digest: Bool = true) -> Data {
            let headers = Array("HTTP/1.1 200 OK".utf8)
            var bytes = little(0xfcfb6d1ba7725c30, 8) + little(5, 4) + little(UInt64(key.utf8.count), 4) + little(0, 8)
            bytes += Array(key.utf8) + content
            bytes += little(0xf4fa6f45970d41d8, 8) + little(1, 4) + little(0, 4) + little(UInt64(content.count), 8)
            bytes += headers + (digest ? [UInt8](repeating: 7, count: 32) : [])
            bytes += little(0xf4fa6f45970d41d8, 8) + little(digest ? 3 : 1, 4) + little(0, 4)
                + little(UInt64(headers.count), 8)
            return Data(bytes)
        }
        let script = Array("#!/bin/sh\necho from the web\n".utf8)
        /// What's checked of the entry in a file: its content, when that's a kind that's read.
        func content(_ path: String, types: Set<SignatureType>) throws -> Data? {
            let file = try #require(FileHandle(forReadingAtPath: path))
            let size = try #require(try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64)
            guard let range = CacheEntry.content(of: file.fileDescriptor, size: size),
                  CacheEntry.isChecked(range, of: file.fileDescriptor, types: types) else { return nil }
            return try CacheEntry.copy(range, of: file.fileDescriptor)?.readToEnd()
        }
        for (number, digest) in [true, false].enumerated() {
            let path = try folder.write("Cache/Cache_Data/0123456789abcde\(number)_0", "")
            try entry(script, digest: digest).write(to: URL(fileURLWithPath: path))
            #expect(CacheEntry.isWrapped(path))
            #expect(try content(path, types: [.mac]) == Data(script))
            #expect(ScanRun.reads(path, types: [.mac], everyFileType: false))
        }
        let page = try folder.write("Cache/Cache_Data/fedcba9876543210_0", "")
        try entry(Array("<html><body>hello".utf8)).write(to: URL(fileURLWithPath: page))
        #expect(try content(page, types: [.mac]) == nil && !ScanRun.reads(page, types: [.mac], everyFileType: false))
        #expect(try content(page, types: [.mac, .web]) != nil)
        #expect(!CacheEntry.isWrapped("/a/Cache/index") && !CacheEntry.isWrapped("/a/Cache/f_000012"))
        // A file named like an entry that isn't one is read as it is.
        let other = try folder.write("Cache/Cache_Data/aaaaaaaaaaaaaaaa_0", "#!/bin/sh\necho plain")
        #expect(try content(other, types: [.mac]) == nil && ScanRun.reads(other, types: [.mac], everyFileType: false))
    }

    @Test("A Quick Scan goes through the watched places that are there and the hidden things in the home folder, once")
    func quick() throws {
        let (folder, home) = try home()
        for path in ["Downloads/a", "Library/Application Support/App/a", "Library/Application Support/Example/Browser/a",
                     "Applications/x", ".helper", ".config/a", ".Trash/a"] {
            try folder.write(path, "x")
        }
        let browser = Browser(id: "com.example.browser", name: "New", appPath: "/Applications/New.app",
                              folders: [home + "/Library/Application Support/Example/Browser"])
        let places = ProtectionFilter(.init(home: home, browsers: [browser], added: [home + "/Downloads/sub"]))
            .scanPlaces().filter { $0.path.hasPrefix(home) }
        var mac = ScanPlan.Mac(home: home, startupItems: [], runningPrograms: [], volumes: [])
        mac.places = places
        let plan = ScanPlan.make(ScanRequest(kind: .quick, deep: true), settings: PawsSettings(), mac: mac)
        #expect(plan.steps.map(\.step) == [.startupItems, .runningPrograms, .applications, .browsers, .files])
        func roots(_ step: ScanStep) -> Set<String> {
            Set(plan.steps.first { $0.step == step }?.roots.map { String($0.dropFirst(home.count + 1)) } ?? [])
        }
        #expect(roots(.applications) == ["Applications"])
        #expect(roots(.browsers) == ["Library/Application Support/Example/Browser"])
        #expect(roots(.files) == ["Downloads", "Library/Application Support", ".helper", ".config"])
        #expect(plan.steps.last?.skipping.count == 2)
        #expect(!ScanRequest(kind: .quick, deep: true).deep)
    }

    @Test("A browser built on Chromium is found by what its app says, and its download folder by its settings")
    func browsers() throws {
        let (folder, home) = try home()
        func app(_ name: String, _ keys: [String: Any]) throws {
            let path = try folder.write("Apps/\(name).app/Contents/Info.plist", "")
            try PropertyListSerialization.data(fromPropertyList: keys, format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: path))
        }
        let web = [["CFBundleURLSchemes": ["http", "https"]]]
        try app("New Browser", ["CFBundleIdentifier": "com.example.browser", "CFBundleName": "New Browser",
                                "CrProductDirName": "Example/Browser", "CFBundleURLTypes": web])
        // A chat app built on Chromium isn't a browser.
        try app("Chat", ["CFBundleIdentifier": "com.example.chat", "CrProductDirName": "Chat"])
        try app("Editor", ["CFBundleIdentifier": "com.example.editor"])
        try folder.write("Library/Application Support/Example/Browser/Default/Preferences",
                         #"{"download":{"default_directory":"\#(home)/Saved"},"other":1}"#)
        try folder.write("Library/Caches/Example/Browser/Default/x", "")
        let found = Browsers.installed(home: home, applications: [home + "/Apps"]).filter { $0.id != "com.apple.Safari" }
        #expect(found.map(\.name) == ["New Browser"])
        #expect(found.first?.folders == [home + "/Library/Application Support/Example/Browser",
                                         home + "/Library/Caches/Example/Browser"])
        #expect(found.first?.downloads == [home + "/Saved"])

        try folder.write("Library/Application Support/Firefox/Profiles/a.default/prefs.js",
                         "user_pref(\"browser.download.dir\", \"\(home)/Fox\");\n")
        #expect(Browsers.firefoxDownloads(profile: home + "/Library/Application Support/Firefox") == [home + "/Fox"])
    }
}

@Suite("What's done with what's found")
struct AutomaticMovesTests {
    private func finding(_ path: String, _ name: String = "Osx.Trojan.Test-1", _ severity: Severity = .threat) -> Finding {
        let app = ScanRun.app(holding: path)
        var finding = Finding(scanID: UUID(), path: path, name: name, source: .definitions, severity: severity,
                              date: Date(), appPath: app)
        finding.hash = FileHash.of(path: path)
        return finding
    }

    private func house(_ folder: TemporaryFolder) throws -> (DogHouse, PawsStore) {
        let store = try PawsStore(file: nil)
        return (DogHouse(folder: folder.url.appendingPathComponent("Dog House"), store: store, administrator: nil), store)
    }

    @Test("Only the very file that was checked is moved, not what has since taken its place")
    func changed() throws {
        let folder = try TemporaryFolder()
        let (dogHouse, store) = try house(folder)
        let replaced = try folder.write("c/replaced.sh", "#!/bin/sh\nbad")
        let grown = try folder.write("c/folder.sh", "#!/bin/sh\nbad too")
        let findings = [finding(replaced), finding(grown)]
        for finding in findings { try store.record(finding) }
        try folder.write("c/replaced.sh", "#!/bin/sh\necho rebuilt")
        try FileManager.default.removeItem(atPath: grown)
        try folder.write("c/folder.sh/keep.txt", "Keep me.")

        let outcome = AutomaticMoves.move(findings, dogHouse: dogHouse, store: store, limit: 5)
        #expect(outcome.moved.isEmpty)
        #expect(FileManager.default.fileExists(atPath: replaced))
        #expect(FileManager.default.fileExists(atPath: grown + "/keep.txt"))
        #expect(try store.findings().first { $0.path == replaced }?.state == .gone)
    }

    @Test("What couldn't be moved isn't tried again")
    func refused() throws {
        let folder = try TemporaryFolder()
        let (dogHouse, store) = try house(folder)
        let stuck = try folder.write("d/kept/stuck.sh", "#!/bin/sh\nstuck")
        #expect(chflags(stuck, UInt32(UF_IMMUTABLE)) == 0)
        #expect(chmod(folder.path("d/kept"), 0o500) == 0)
        defer {
            chmod(folder.path("d/kept"), 0o700)
            chflags(stuck, 0)
        }
        let findings = [finding(stuck)]
        for finding in findings { try store.record(finding) }
        let first = AutomaticMoves.move(findings, dogHouse: dogHouse, store: store, limit: 5)
        #expect(first.moved.isEmpty && first.refused.count == 1 && first.reason != nil)
        let second = AutomaticMoves.move(findings, dogHouse: dogHouse, store: store, limit: 5, skipping: first.refused)
        #expect(second.refused.isEmpty && second.left.count == 1)
        var info = stat()
        #expect(lstat(stuck, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0)
    }

    @Test("An app taken out of the Dog House isn't moved again for something else in it; a new one in its place is")
    func restoredApp() throws {
        let folder = try TemporaryFolder()
        let (dogHouse, store) = try house(folder)
        try folder.write("e/Tool.app/Contents/Info.plist", "<plist/>")
        let first = try folder.write("e/Tool.app/Contents/MacOS/Tool", "#!/bin/sh\nfirst")
        let second = try folder.write("e/Tool.app/Contents/Resources/second.sh", "#!/bin/sh\nsecond")
        let outcome = AutomaticMoves.move([finding(first)], dogHouse: dogHouse, store: store, limit: 5)
        let item = try #require(outcome.moved.first)
        try dogHouse.restore(item.id)
        try store.rememberRestored(folder: item.originalPath, date: Date())

        let again = AutomaticMoves.move([finding(second)], dogHouse: dogHouse, store: store, limit: 5)
        #expect(again.moved.isEmpty && again.left.count == 1)

        try FileManager.default.moveItem(atPath: item.originalPath, toPath: folder.path("e/old"))
        try folder.write("e/Tool.app/Contents/Info.plist", "<plist/>")
        let new = try folder.write("e/Tool.app/Contents/MacOS/Tool", "#!/bin/sh\nnew")
        #expect(AutomaticMoves.move([finding(new)], dogHouse: dogHouse, store: store, limit: 5).moved.count == 1)
    }

    @Test("Certain matches are moved; guesses and suspicions stay; a restored file is left alone")
    func moves() throws {
        let folder = try TemporaryFolder()
        let store = try PawsStore(file: nil)
        let dogHouse = DogHouse(folder: folder.url.appendingPathComponent("Dog House"), store: store, administrator: nil)
        let threat = try folder.write("a/threat.sh", "#!/bin/sh\nthreat")
        let inApp = try folder.write("a/Bad.app/Contents/MacOS/Bad", "#!/bin/sh\nbad")
        let also = try folder.write("a/Bad.app/Contents/Resources/also.sh", "#!/bin/sh\nalso")
        let guess = try folder.write("a/guess.sh", "#!/bin/sh\nguess")
        let maybe = try folder.write("a/maybe.sh", "#!/bin/sh\nmaybe")
        let findings = [finding(maybe, "PUA.Osx.Tool-1", .suspicious), finding(inApp), finding(threat),
                        finding(also, "PUA.Osx.Tool-1", .suspicious), finding(guess, "Heuristics.Broken.Executable")]
        for finding in findings { try store.record(finding) }

        let outcome = AutomaticMoves.move(findings, dogHouse: dogHouse, store: store, limit: 5)
        #expect(outcome.moved.map(\.fileName).sorted() == ["Bad.app", "threat.sh"])
        #expect(outcome.left.map(\.fileName).sorted() == ["guess.sh", "maybe.sh"])
        #expect(try store.openFindings().map(\.fileName).sorted() == ["guess.sh", "maybe.sh"])
        #expect(!FileManager.default.fileExists(atPath: threat) && FileManager.default.fileExists(atPath: guess))

        let item = try #require(outcome.moved.first { $0.fileName == "threat.sh" })
        let restored = try dogHouse.restore(item.id)
        #expect(!AutomaticMoves.isSettled(threat, store: store))
        try store.rememberRestored(hash: try #require(restored.hash), date: Date())
        #expect(AutomaticMoves.isSettled(threat, store: store))
        #expect(!AutomaticMoves.isSettled(guess, store: store))
    }

    @Test("Only a real app goes whole; a folder merely named like one doesn't")
    func bundles() throws {
        let folder = try TemporaryFolder()
        let site = try folder.write("sites/mysite.app/index.sh", "#!/bin/sh")
        try folder.write("Apps/Real.app/Contents/Info.plist", "<plist/>")
        let real = try folder.write("Apps/Real.app/Contents/MacOS/Real", "#!/bin/sh")
        #expect(ScanRun.appBundle(holding: site) == nil)
        #expect(ScanRun.appBundle(holding: real)?.hasSuffix("/Apps/Real.app") == true)
        #expect(ScanRun.reads(real, types: [.mac], everyFileType: false))
        #expect(!ScanRun.reads(try folder.write("notes.txt", "Just notes."), types: [.mac], everyFileType: false))
    }

    @Test("A flood of matches stops at the limit")
    func limit() throws {
        let folder = try TemporaryFolder()
        let store = try PawsStore(file: nil)
        let dogHouse = DogHouse(folder: folder.url.appendingPathComponent("Dog House"), store: store, administrator: nil)
        let findings = try (0 ..< 5).map { finding(try folder.write("b/\($0).sh", "#!/bin/sh\n\($0)")) }
        let outcome = AutomaticMoves.move(findings, dogHouse: dogHouse, store: store, limit: 3)
        #expect(outcome.moved.count == 3 && outcome.left.count == 2 && outcome.reason != nil)
    }
}

@Suite("Reminders and schedules")
struct ReminderTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    @Test("Each threshold tells once; pop-ups come at most daily, and a Deep Scan is asked about first")
    func thresholds() {
        var clock = ReminderClock()
        let since: [ReminderSubject: Date] = [.systemScan: start, .fullScan: start, .definitions: start]
        let every: [ReminderSubject: ScanTiming.Frequency] = [.systemScan: .day, .fullScan: .week]
        func after(_ days: Double) -> [Reminder] { clock.reminders(since: since, now: start + days * day, every: every) }
        func told(_ reminders: [Reminder]) -> [String] {
            reminders.map { "\($0.subject.rawValue) \($0.urgency) \($0.form)" }
        }
        #expect(after(0.9).isEmpty)
        #expect(told(after(1)) == ["systemScan due notification"])
        #expect(after(2).isEmpty)
        #expect(told(after(3)) == ["definitions due notification"])
        #expect(told(after(7)) == ["systemScan overdue notification", "fullScan due notification"])
        #expect(told(after(8)) == ["systemScan overdue popUp"])
        #expect(after(8.5).isEmpty)
        #expect(told(after(9)) == ["systemScan overdue popUp"])
        #expect(told(after(30)) == ["fullScan overdue notification", "systemScan overdue popUp"])
        #expect(told(after(35)) == ["fullScan overdue popUp"])
        // Scanned since: the clock starts over, and so do the notifications.
        let again = clock.reminders(since: [.systemScan: start + 36 * day], now: start + 37 * day, every: every)
        #expect(told(again) == ["systemScan due notification"])
    }

    @Test("Turned off, they stay quiet; long after, only the most pressing is told")
    func quiet() {
        var clock = ReminderClock()
        let since: [ReminderSubject: Date] = [.systemScan: start]
        #expect(clock.reminders(since: since, now: start + 40 * day, notifications: false, popUps: false).isEmpty)
        #expect(clock.reminders(since: since, now: start + 40 * day, popUps: false).map(\.urgency) == [.overdue])
        #expect(clock.reminders(since: since, now: start + 41 * day, popUps: false).isEmpty)
        // Wanted weekly and monthly unless set otherwise, and reminders follow.
        #expect(ReminderSubject.systemScan.urgency(since: start, now: start + 6 * day) == .none)
        #expect(ReminderSubject.systemScan.urgency(since: start, now: start + 7 * day) == .due)
        #expect(ReminderSubject.systemScan.urgency(since: start, now: start + 6 * day, every: .day) == .due)
        #expect(ReminderSubject.fullScan.urgency(since: start, now: start + 29 * day) == .none)
        #expect(ReminderSubject.fullScan.urgency(since: start, now: start + 30 * day) == .due)
        #expect(ReminderSubject.definitions.urgency(since: start, now: start + 40 * day) == .due)
    }

    @Test("A schedule starts its scan when the time comes, each day, week or month, and not long after")
    func schedule() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
        // 2027-01-15 is a Friday.
        let morning = try date("2027-01-15T09:00:00Z")
        func starts(_ timing: ScanTiming, at text: String) throws -> Bool {
            timing.isTime(since: morning, now: try date(text), calendar: calendar)
        }
        let daily = ScanTiming(every: .day, hour: 12, minute: 30)
        #expect(try !starts(daily, at: "2027-01-15T12:29:00Z"))
        #expect(try starts(daily, at: "2027-01-15T12:30:00Z"))
        #expect(try starts(daily, at: "2027-01-15T13:29:00Z"))
        // The Mac was off at the time: it isn't made up for.
        #expect(try !starts(daily, at: "2027-01-15T14:00:00Z"))
        #expect(try starts(daily, at: "2027-01-16T12:31:00Z"))
        // Seen to already.
        #expect(!daily.isTime(since: try date("2027-01-15T12:30:30Z"), now: try date("2027-01-15T12:31:00Z"), calendar: calendar))

        let weekly = ScanTiming(every: .week, hour: 12, weekday: 1)
        #expect(try !starts(weekly, at: "2027-01-16T12:00:00Z"))
        #expect(try starts(weekly, at: "2027-01-17T12:00:00Z"))
        let monthly = ScanTiming(every: .month, hour: 12, day: 1)
        #expect(try !starts(monthly, at: "2027-01-17T12:00:00Z"))
        #expect(try starts(monthly, at: "2027-02-01T12:00:00Z"))
        #expect(monthly.next(after: morning, calendar: calendar) == (try date("2027-02-01T12:00:00Z")))
        var off = daily
        off.isOn = false
        #expect(try !starts(off, at: "2027-01-15T12:30:00Z"))
    }
}
