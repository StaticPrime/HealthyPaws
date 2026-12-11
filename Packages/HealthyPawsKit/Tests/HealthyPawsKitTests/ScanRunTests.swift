import Foundation
import Testing
@testable import HealthyPawsKit
import PawsWire

/// Flags files holding a marker, and counts what it was asked about.
private final class FakeChecker: FileChecker, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var asked: [String] = []
    var failing = false

    func checkDefinitions(_ file: FileHandle, name: String, answer: @escaping @Sendable (ScanReply) -> Void) {
        lock.withLock { asked.append(name) }
        let text = Self.text(file)
        let failing = failing
        DispatchQueue.global().async {
            if failing { return answer(ScanReply(.failed, error: "no")) }
            answer(text.contains("BAD-DEFINITION") ? ScanReply(.threat, name: "Osx.Test-1") : ScanReply(.clean))
        }
    }

    func checkRules(_ file: FileHandle, answer: @escaping @Sendable (EngineScanReply) -> Void) {
        let text = Self.text(file)
        DispatchQueue.global().async {
            answer(text.contains("BAD-RULE")
                ? EngineScanReply(matches: [.init(rule: "XProtect_MACOS_x", description: "MACOS.X")])
                : EngineScanReply())
        }
    }

    private static func text(_ file: FileHandle) -> String {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let read = pread(file.fileDescriptor, &buffer, buffer.count, 0)
        return String(decoding: buffer.prefix(max(0, read)), as: UTF8.self)
    }
}

private final class Findings: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Finding] = []
    var all: [Finding] { lock.withLock { stored.sorted { $0.path < $1.path } } }
    func add(_ finding: Finding) { lock.withLock { stored.append(finding) } }
}

@Suite("A scan")
struct ScanRunTests {
    private func scan(_ folder: TemporaryFolder, checker: FakeChecker, cache: ScanCache, keys: ScanCache.Keys = ["mac": "1"],
                      allowed: Set<String> = [], types: Set<SignatureType> = [.mac]) -> (ScanRun.Result, [Finding]) {
        let root = folder.url.resolvingSymlinksInPath().path
        let request = ScanRequest(kind: .files, paths: [root])
        let findings = Findings()
        var setup = ScanRun.Setup(request: request, plan: ScanPlan(steps: [.init(step: .files, roots: [root])]),
                                  types: types, keys: keys)
        setup.maximumSize = 200
        let run = ScanRun(setup: setup, checker: checker, cache: cache, isAllowed: { allowed.contains($0) },
                          found: { findings.add($0) })
        return (run.run(), findings.all)
    }

    @Test("Finds what the engines flag, checks only the kinds that matter, and remembers the clean")
    func scanning() throws {
        let folder = try TemporaryFolder()
        try folder.write("clean.sh", "#!/bin/sh\necho clean")
        try folder.write("definition.sh", "#!/bin/sh\n# BAD-DEFINITION")
        try folder.write("Thing.app/Contents/MacOS/rule", "#!/bin/sh\n# BAD-RULE", mode: 0o755)
        // What makes it an app. It's too small to be read.
        try folder.write("Thing.app/Contents/Info.plist", "x")
        try folder.write("notes.txt", "BAD-DEFINITION in a note is not read")
        try folder.write("large.sh", "#!/bin/sh\n" + String(repeating: "#", count: 300))
        let checker = FakeChecker(), cache = try ScanCache(file: nil)

        let (first, found) = scan(folder, checker: checker, cache: cache)
        #expect(first.record.outcome == .completed)
        #expect(first.record.checked == 3 && first.record.threats == 2 && first.record.tooLarge == 1)
        #expect(first.visited == 6)
        #expect(found.map(\.name) == ["MACOS.X", "Osx.Test-1"])
        #expect(found.first?.appPath?.hasSuffix("/Thing.app") == true)
        #expect(found.first?.source == .appleRules)
        #expect(Set(checker.asked) == ["clean.sh", "definition.sh", "rule"])

        // Nothing changed: only what was flagged is checked again.
        let (second, again) = scan(folder, checker: checker, cache: cache)
        #expect(second.record.unchanged == 1 && second.record.checked == 2 && again.count == 2)
        // New definitions: the clean file is checked once more.
        let (third, _) = scan(folder, checker: checker, cache: cache, keys: ["mac": "2"])
        #expect(third.record.unchanged == 0 && third.record.checked == 3)
    }

    @Test("A file of no kind that's read is remembered, until it or what's read changes")
    func passedOver() throws {
        let folder = try TemporaryFolder()
        try folder.write("page.html", "<html>BAD-DEFINITION</html>")
        let checker = FakeChecker(), cache = try ScanCache(file: nil)
        let root = folder.url.resolvingSymlinksInPath().path
        var info = stat()
        #expect(lstat(root + "/page.html", &info) == 0)
        let identity = ScanCache.Identity(info)

        #expect(scan(folder, checker: checker, cache: cache).0.record.checked == 0)
        cache.flush()
        let (again, _) = scan(folder, checker: checker, cache: cache)
        #expect(again.record.checked == 0 && again.record.unchanged == 0 && again.visited == 1)
        // It was passed over, not found clean.
        #expect(!cache.isClean(identity, keys: ["mac": "1"]))
        // With web pages among the definition types, it's read.
        #expect(scan(folder, checker: checker, cache: cache, types: [.mac, .web]).0.record.checked == 1)
        // Under a name that says it's a script, it's read.
        try FileManager.default.moveItem(atPath: root + "/page.html", toPath: root + "/page.sh")
        #expect(scan(folder, checker: checker, cache: cache).0.record.checked == 1)
    }

    @Test("What's inside a browser's cache entry is checked, and reported as the entry; allowing the entry holds")
    func cacheEntry() throws {
        let folder = try TemporaryFolder()
        func little(_ value: UInt64, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        let content = Array("#!/bin/sh\n# BAD-DEFINITION".utf8)
        var bytes = little(0xfcfb6d1ba7725c30, 8) + little(5, 4) + little(1, 4) + little(0, 8) + Array("k".utf8) + content
        bytes += little(0xf4fa6f45970d41d8, 8) + little(1, 4) + little(0, 4) + little(UInt64(content.count), 8)
        bytes += little(0xf4fa6f45970d41d8, 8) + little(1, 4) + little(0, 4) + little(0, 8)
        let path = try folder.write("Cache/0123456789abcdef_0", "")
        try Data(bytes).write(to: URL(fileURLWithPath: path))
        let checker = FakeChecker(), cache = try ScanCache(file: nil)
        let (result, found) = scan(folder, checker: checker, cache: cache)
        #expect(result.record.threats == 1)
        #expect(found.first?.path.hasSuffix("/Cache/0123456789abcdef_0") == true)
        let hash = try #require(FileHash.of(path: path))
        #expect(scan(folder, checker: checker, cache: cache, allowed: [hash]).1.isEmpty)
    }

    @Test("What's always allowed isn't reported, and a failed check isn't remembered as clean")
    func allowedAndFailed() throws {
        let folder = try TemporaryFolder()
        let path = try folder.write("definition.sh", "#!/bin/sh\n# BAD-DEFINITION")
        let hash = try #require(FileHash.of(path: path))
        let checker = FakeChecker(), cache = try ScanCache(file: nil)
        let (result, found) = scan(folder, checker: checker, cache: cache, allowed: [hash])
        #expect(found.isEmpty && result.record.threats == 0 && result.record.checked == 1)

        try folder.write("other.sh", "#!/bin/sh\necho other")
        checker.failing = true
        let (failed, _) = scan(folder, checker: checker, cache: cache, keys: ["mac": "9"], allowed: [hash])
        #expect(failed.record.unreadable == 2)
        checker.failing = false
        let (after, _) = scan(folder, checker: checker, cache: cache, keys: ["mac": "9"], allowed: [hash])
        #expect(after.record.unchanged == 0)
    }

    @Test("With no estimate, the files are counted alongside, so the scan can say how far it is")
    func counting() async throws {
        let folder = try TemporaryFolder()
        for number in 0 ..< 600 { try folder.write("\(number).sh", "#!/bin/sh\necho \(number)") }
        let root = folder.url.resolvingSymlinksInPath().path
        let setup = ScanRun.Setup(request: ScanRequest(kind: .files, paths: [root]),
                                  plan: ScanPlan(steps: [.init(step: .files, roots: [root])]), types: [.mac], keys: [:])
        let run = ScanRun(setup: setup, checker: FakeChecker(), cache: try ScanCache(file: nil),
                          isAllowed: { _ in false }, found: { _ in })
        #expect(run.progress.fraction == nil)
        // Paused from the start: nothing is read until it goes on, and then both finish.
        run.pause()
        let done = DispatchSemaphore(value: 0)
        run.start { _ in done.signal() }
        try await Task.sleep(for: .milliseconds(200))
        #expect(run.progress.checked == 0 && run.progress.pause == .asked)
        run.resume()
        #expect(await finishes(done))
    }

    private func finishes(_ done: DispatchSemaphore) async -> Bool {
        await withCheckedContinuation { answer in
            DispatchQueue.global().async { answer.resume(returning: done.wait(timeout: .now() + 20) == .success) }
        }
    }

    @Test("Stopping ends it, and a stopped scan says so")
    func stopping() throws {
        let folder = try TemporaryFolder()
        for number in 0 ..< 20 { try folder.write("\(number).sh", "#!/bin/sh\necho \(number)") }
        let root = folder.url.resolvingSymlinksInPath().path
        let setup = ScanRun.Setup(request: ScanRequest(kind: .files, paths: [root]),
                                  plan: ScanPlan(steps: [.init(step: .files, roots: [root])]), types: [.mac], keys: [:])
        let run = ScanRun(setup: setup, checker: FakeChecker(), cache: try ScanCache(file: nil),
                          isAllowed: { _ in false }, found: { _ in })
        run.stop()
        #expect(run.progress.stopping)
        let result = run.run()
        #expect(result.record.outcome == .stopped && result.record.checked == 0)
        #expect(ScanRun.app(holding: "/Applications/A.app/Contents/B.app/x") == "/Applications/A.app")
        #expect(ScanRun.app(holding: "/Users/a/x.app") == nil)
    }
}
