import Foundation
import Testing
@testable import HealthyPawsKit
import PawsWire

@Suite("Walking, remembering and planning")
struct WalkerAndStoreTests {
    private func files(_ walker: TreeWalker, _ root: String) -> [String] {
        var found: [String] = []
        walker.walk(root) { path, _ in
            found.append(String(path.dropFirst(root.count + 1)))
            return true
        }
        return found.sorted()
    }

    @Test("A folder moved away mid-walk, as to the Dog House, doesn't end the walk")
    func movedMidWalk() throws {
        let folder = try TemporaryFolder()
        for name in ["a/one", "a/inner/two", "b/three", "c/four"] { try folder.write("tree/" + name, "x") }
        var seen: [String] = []
        let finished = TreeWalker().walk(folder.path("tree")) { path, _ in
            seen.append((path as NSString).lastPathComponent)
            if path.hasSuffix("/a/one") || path.hasSuffix("/a/inner/two") {
                try? FileManager.default.moveItem(atPath: folder.path("tree/a"), toPath: folder.path("moved"))
            }
            return true
        }
        #expect(finished && seen.contains("three") && seen.contains("four"))
    }

    @Test("Links aren't followed, and exclusions and private browser data are skipped")
    func walking() throws {
        let folder = try TemporaryFolder()
        let root = folder.url.resolvingSymlinksInPath().path
        try folder.write("a.sh", "#!/bin/sh")
        try folder.write("kept/b.txt", "b")
        try folder.write("skipped/c.txt", "c")
        try folder.write("Library/Application Support/Google/Chrome/Default/History", "private")
        try folder.write("Library/Application Support/Google/Chrome/Default/Cookies", "private")
        try folder.write("Library/Application Support/Google/Chrome/Default/Sessions/s", "private")
        try folder.write("Library/Application Support/Google/Chrome/Default/Extensions/x.js", "code")
        try folder.write("History", "an ordinary file with that name")
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: root + "/kept")
        let found = files(TreeWalker(excluded: [root + "/skipped"]), root)
        #expect(found == ["History", "Library/Application Support/Google/Chrome/Default/Extensions/x.js", "a.sh",
                          "kept/b.txt"])
    }

    @Test("The data volume's paths are shown as the usual ones")
    func paths() {
        #expect(TreeWalker.usualPath("/System/Volumes/Data/Users/ann/a") == "/Users/ann/a")
        #expect(TreeWalker.usualPath("/Applications/") == "/Applications")
        #expect(TreeWalker(excluded: ["/Users/ann/x"]).isExcluded("/Users/ann/x/y"))
        #expect(!TreeWalker(excluded: ["/Users/ann/x"]).isExcluded("/Users/ann/xy"))
    }

    @Test("A slash on the end of a folder changes nothing, and names that aren't private are read anywhere")
    func trailingSlash() throws {
        let folder = try TemporaryFolder()
        let root = folder.url.resolvingSymlinksInPath().path
        try folder.write("Library/Safari/Extensions/y.js", "code")
        try folder.write("Library/Safari/History.db", "private")
        var found: [String] = []
        TreeWalker().walk(root + "/") { path, _ in
            found.append(path)
            return true
        }
        #expect(found == [root + "/Library/Safari/Extensions/y.js"])
    }

    @Test("A file is clean only while it and the definitions are the same")
    func cache() throws {
        let cache = try ScanCache(file: nil)
        let file = ScanCache.Identity(device: 1, inode: 2, size: 3, modified: 4, changed: 5)
        cache.markClean(file, keys: ["mac": "a", "apple": "1"])
        cache.flush()
        #expect(cache.isClean(file, keys: ["mac": "a"]))
        #expect(!cache.isClean(file, keys: ["mac": "b"]))
        #expect(!cache.isClean(file, keys: ["mac": "a", "windows": "w"]))
        // A Standard scan after a Deep one keeps what the Deep one found.
        cache.markClean(file, keys: ["windows": "w"])
        cache.markClean(file, keys: ["mac": "a"])
        cache.flush()
        #expect(cache.isClean(file, keys: ["mac": "a", "windows": "w", "apple": "1"]))
        var changed = file
        changed.modified += 1
        #expect(!cache.isClean(changed, keys: ["mac": "a"]))
        cache.markClean(changed, keys: ["mac": "a"])
        cache.flush()
        #expect(!cache.isClean(changed, keys: ["windows": "w"]))
    }

    @Test("What was passed over is forgotten when too much of it piles up; what was found clean is kept")
    func limit() throws {
        let folder = try TemporaryFolder()
        let database = folder.url.appendingPathComponent("cache.sqlite")
        let passed = ScanCache.Identity(device: 1, inode: 1, size: 10, modified: 1, changed: 1)
        let clean = ScanCache.Identity(device: 1, inode: 2, size: 10, modified: 1, changed: 1)
        let mark = ["passed-mac": "1"]
        var cache = try ScanCache(file: database)
        cache.markPassedOver(passed, as: mark)
        cache.markClean(clean, keys: ["mac": "a"])
        cache.flush()
        cache = try ScanCache(file: database, limit: 2)
        #expect(cache.verdict(passed, keys: ["mac": "a"], passing: mark) == .passedOver)
        cache = try ScanCache(file: database, limit: 1)
        #expect(cache.verdict(passed, keys: ["mac": "a"], passing: mark) == .unknown)
        #expect(cache.verdict(clean, keys: ["mac": "a"], passing: mark) == .clean)
    }

    private func finding(_ path: String, scan: UUID = UUID()) -> Finding {
        Finding(scanID: scan, path: path, name: "Osx.Test-1", source: .definitions, date: Date())
    }

    @Test("A file found twice is one finding; a finished Full System Scan counts as a System Scan")
    func store() throws {
        let store = try PawsStore(file: nil)
        let first = try store.record(finding("/tmp/a"))
        let again = try store.record(finding("/tmp/a"))
        #expect(first.id == again.id)
        #expect(try store.openFindings().count == 1)

        let now = Date()
        try store.save(ScanRecord(id: UUID(), kind: .fullSystem, deep: true, startedAt: now, finishedAt: now,
                                  outcome: .completed))
        try store.save(ScanRecord(id: UUID(), kind: .system, deep: false, startedAt: now,
                                  finishedAt: now.addingTimeInterval(10), outcome: .stopped))
        #expect(try store.lastCompleted([.system, .fullSystem])?.kind == .fullSystem)
        #expect(try store.lastCompleted([.system]) == nil)
        try store.clearHistory()
        #expect(try store.scans().map(\.kind) == [.fullSystem])
        #expect(try store.openFindings().count == 1)

        try store.allow(path: "/tmp/a", hash: "abc", name: "x", date: now)
        #expect(try store.isAllowed(hash: "abc"))
        try store.removeAllowed(ids: try store.allowed().map(\.id))
        #expect(try !store.isAllowed(hash: "abc"))
    }

    @Test("A System Scan looks where things start first, then everywhere, once each")
    func plan() {
        let mac = ScanPlan.Mac(home: "/Users/ann", startupItems: ["/Library/LaunchDaemons/a.plist"],
                               runningPrograms: ["/Applications/X.app/Contents/MacOS/X"],
                               volumes: [.init(path: "/Volumes/USB", isNetwork: false),
                                         .init(path: "/Volumes/Share", isNetwork: true)])
        let plan = ScanPlan.make(ScanRequest(kind: .system), settings: PawsSettings(), mac: mac)
        #expect(plan.steps.map(\.step) == [.startupItems, .runningPrograms, .applications, .browsers, .files, .disks])
        #expect(plan.steps.last?.roots == ["/Volumes/USB"])
        #expect(plan.steps[4].skipping.contains("/Applications"))
        var settings = PawsSettings()
        settings.scansNetworkDisks = true
        #expect(ScanPlan.make(ScanRequest(kind: .system), settings: settings, mac: mac).steps.last?.roots.count == 2)
        let chosen = ScanPlan.make(ScanRequest(kind: .files, paths: ["/System/Volumes/Data/Users/ann/a"]),
                                   settings: PawsSettings(), mac: mac)
        #expect(chosen.steps == [.init(step: .files, roots: ["/Users/ann/a"])])
    }

    @Test("A request's depth follows its kind")
    func requests() {
        #expect(ScanRequest(kind: .fullSystem).deep)
        #expect(!ScanRequest(kind: .system, deep: true).deep)
        #expect(ScanRequest(kind: .files, deep: true).deep)
    }
}
