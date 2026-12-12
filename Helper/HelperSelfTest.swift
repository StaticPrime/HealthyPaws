#if DEBUG
import Foundation
import HealthyPawsKit
import PawsWire
import PuggleLink

/// `HealthyPaws Helper -HPSelfTest <folder>` scans files it makes in that folder with the real engines and services,
/// moves what's flagged to a Dog House there, restores it, and exits with 1 if anything isn't as it should be. It
/// touches nothing outside the folder but the definitions, which it updates as the Helper would. Give it a folder in your
/// home folder: under /tmp, which protection takes for a temporary folder, some of its checks fail. An installed
/// HealthyPaws would move the test files to its own Dog House, so pause its Helper while this runs.
@MainActor
enum HelperSelfTest {
    private static var failures = 0

    static func run() -> Bool {
        guard let path = UserDefaults.standard.string(forKey: "HPSelfTest") else { return false }
        Task {
            do {
                try await test(URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath())
            } catch {
                print("failed: \(error.localizedDescription)")
                failures += 1
            }
            print(failures == 0 ? "Self-test passed." : "Self-test FAILED: \(failures) checks.")
            exit(failures == 0 ? 0 : 1)
        }
        return true
    }

    private static func check(_ condition: Bool, _ what: String) {
        print("\(condition ? "  ok " : "  NOT") \(what)")
        if !condition { failures += 1 }
    }

    private static func finished(_ core: HelperCore) async throws -> ScanRecord {
        for _ in 0 ..< 3000 {
            if !core.isScanning, let result = core.result { return result }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CocoaError(.userCancelled)
    }

    private static func test(_ folder: URL) async throws {
        let files = FileManager.default
        let samples = folder.appendingPathComponent("samples", isDirectory: true)
        // The last run's Dog House holds folders locked against everyone, this included.
        if files.fileExists(atPath: folder.path) { try run("/bin/chmod", ["-R", "u+rwX", folder.path]) }
        try? files.removeItem(at: folder.appendingPathComponent("records"))
        try? files.removeItem(at: samples)
        try files.createDirectory(at: samples.appendingPathComponent("Marked.app/Contents/MacOS"),
                                  withIntermediateDirectories: true)
        // The standard antivirus test file, in two halves so this source isn't taken for it.
        let eicar = #"X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-"# + #"ANTIVIRUS-TEST-FILE!$H+H*"#
        let marked = "#!/bin/sh\n# HEALTHYPAWS-HARMLESS-TEST-MARKER\necho harmless\n"
        func write(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: samples.appendingPathComponent(name))
        }
        try write("eicar.com", eicar)
        try write("marked.sh", marked)
        try write("Marked.app/Contents/MacOS/Marked", marked)
        try write("Marked.app/Contents/Info.plist", "<plist version=\"1.0\"><dict></dict></plist>")
        try write("clean.sh", "#!/bin/sh\necho clean\n")
        try write("notes.txt", "Just notes.\n")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = samples
        zip.arguments = ["-q", "eicar.zip", "eicar.com"]
        try zip.run()
        zip.waitUntilExit()

        let core = try HelperCore(folder: folder.appendingPathComponent("records", isDirectory: true))
        print("Updating the definitions…")
        var start = Date()
        // What an earlier run or the installed HealthyPaws fetched of the community rules may still be there.
        let held = communityFetched
        await withCheckedContinuation { done in core.updateDefinitions { done.resume() } }
        let definitions = core.saved.definitions
        check(definitions.isReady, "definitions \(definitions.versions.map { "daily \($0.daily), main \($0.main)" } ?? "missing") "
              + "in \(Words.duration(-start.timeIntervalSinceNow))\(definitions.error.map { ": \($0)" } ?? "")")
        guard definitions.isReady else { return }
        // Community rules are an extra: off at first, with nothing of theirs fetched or counted until they're turned on.
        check(!core.settings.usesCommunityRules && definitions.communityRules == nil && communityFetched == held,
              "no community rules unless they're turned on")
        let asked = core.saved.definitions.lastChecked
        await turnOnCommunityRules(core)
        check((core.saved.definitions.communityRules ?? 0) > 100,
              "turned on, they're fetched (\(core.saved.definitions.communityRules ?? 0))")
        await withCheckedContinuation { done in core.updateDefinitions { done.resume() } }
        check(core.saved.definitions.lastChecked == asked, "and the definitions aren't asked for twice in a day")

        print("Scanning…")
        start = Date()
        let request = ScanRequest(kind: .files, paths: [samples.path])
        check(core.startScan(request) == nil, "the scan starts")
        let first = try await finished(core)
        check(first.outcome == .completed, "it completes (\(first.outcome.rawValue) \(first.message ?? ""))")
        let found = core.openFindings.map { "\($0.fileName): \($0.name) [\($0.source.rawValue)]" }.sorted()
        found.forEach { print("     \($0)") }
        check(first.threats == 4 && found.count == 4, "four threats (\(first.threats)), in \(Words.duration(-start.timeIntervalSinceNow))")
        check(first.checked == 6, "six files checked, the notes left alone (\(first.checked))")
        check(core.saved.definitions.appleRules > 500, "Apple's rules compiled (\(core.saved.definitions.appleRules))")
        check(core.saved.definitions.counts[SignatureType.mac.rawValue, default: 0] > 1000,
              "Mac definitions counted (\(core.saved.definitions.counts[SignatureType.mac.rawValue] ?? 0))")
        check(core.openFindings.contains { $0.appPath?.hasSuffix("/Marked.app") == true }, "the app is named")

        _ = core.startScan(request)
        let second = try await finished(core)
        check(second.unchanged == 2 && second.threats == 4, "a second scan skips the clean files (\(second.unchanged)) and finds the rest")
        check(core.openFindings.count == 4, "and lists each once (\(core.openFindings.count))")

        _ = core.startScan(ScanRequest(kind: .files, paths: [samples.path], deep: true))
        let deep = try await finished(core)
        check(deep.outcome == .completed && deep.threats == 4,
              "a Deep scan loads every type and finds the same (\(deep.outcome.rawValue), \(deep.threats), \(deep.message ?? ""))")

        let moved = await core.handle(.moveToDogHouse(findings: core.openFindings.map(\.id)))
        check(moved.error == nil, "moved to the Dog House \(moved.error ?? "")")
        let items = (await core.handle(.dogHouse)).dogHouse ?? []
        check(items.count == 4 && core.openFindings.isEmpty, "four in the Dog House (\(items.count)), none open")
        check(!files.fileExists(atPath: samples.appendingPathComponent("Marked.app").path), "the whole app went")
        check(files.fileExists(atPath: samples.appendingPathComponent("clean.sh").path), "the clean file stayed")

        let restored = await core.handle(.restore(items: items.map(\.id), alwaysAllow: true))
        check(restored.error == nil, "restored \(restored.error ?? "")")
        check((try? String(contentsOf: samples.appendingPathComponent("eicar.com"), encoding: .utf8)) == eicar, "as it was")
        _ = core.startScan(request)
        let after = try await finished(core)
        check(after.threats == 0 && core.openFindings.isEmpty, "and always allowed from now on (\(after.threats))")

        // Pause and Stop work from the first moment, while the scan is still being got ready.
        _ = core.startScan(request)
        core.pauseScan()
        check(core.progress?.pause == .asked && !core.isWorking, "Pause takes at once")
        try await Task.sleep(for: .seconds(2))
        check(core.isScanning && core.progress?.pause == .asked && core.progress?.checked == 0, "and nothing is checked while paused")
        core.resumeScan()
        let resumed = try await finished(core)
        check(resumed.outcome == .completed, "it goes on when asked (\(resumed.outcome.rawValue))")

        _ = core.startScan(request)
        core.stopScan()
        check(!core.isScanning && !core.isWorking && core.progress == nil && core.result?.outcome == .stopped,
              "Stop ends it at once")
        try await Task.sleep(for: .seconds(2))
        check(!core.isScanning && core.result?.outcome == .stopped, "and nothing comes of it afterwards")
        _ = core.startScan(request)
        let last = try await finished(core)
        check(last.outcome == .completed, "the next scan runs as usual (\(last.outcome.rawValue))")

        // Records of its own: the files above have since been allowed, which protection rightly leaves alone.
        let fresh = try HelperCore(folder: folder.appendingPathComponent("records/protection", isDirectory: true))
        await turnOnCommunityRules(fresh)
        try await protection(folder, core: fresh, eicar: eicar, marked: marked)

        let linked = try HelperCore(folder: folder.appendingPathComponent("records/link", isDirectory: true))
        await turnOnCommunityRules(linked)
        try await link(folder, core: linked, eicar: eicar, marked: marked)

        core.scanner.close()
        core.engine.close()
    }

    /// When the community rules were last downloaded.
    private static var communityFetched: Date? {
        PawsIdentifiers.rulesFolder().map(CommunityRules.summary)?.updated
    }

    /// Turns the community rules on, and waits for them to arrive.
    private static func turnOnCommunityRules(_ core: HelperCore) async {
        var settings = core.settings
        settings.usesCommunityRules = true
        core.change(settings)
        await withCheckedContinuation { done in core.updateDefinitions { done.resume() } }
    }

    // MARK: What other apps ask

    private static func link(_ folder: URL, core: HelperCore, eicar: String, marked: String) async throws {
        print("HealthyPaws Link…")
        // The scanner the last checks let go of takes a moment to leave: it mustn't take this one with it.
        try await Task.sleep(for: .seconds(4))
        let files = FileManager.default
        let area = folder.appendingPathComponent("link", isDirectory: true)
        if files.fileExists(atPath: area.path) { try run("/bin/chmod", ["-R", "u+rwX", area.path]) }
        try? files.removeItem(at: area)
        let contents = area.appendingPathComponent("Reported.app/Contents")
        try files.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        func write(_ url: URL, _ text: String) throws { try Data(text.utf8).write(to: url) }
        let attachment = area.appendingPathComponent("attachment.com"), clean = area.appendingPathComponent("clean.sh")
        let script = area.appendingPathComponent("script.sh")
        try write(attachment, eicar)
        try write(clean, "#!/bin/sh\necho clean\n")
        try write(script, marked)
        let program = contents.appendingPathComponent("MacOS/Reported")
        try write(program, marked)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try write(contents.appendingPathComponent("Info.plist"), "<plist version=\"1.0\"><dict></dict></plist>")

        func scan(_ url: URL) async throws -> LinkVerdict {
            await core.linkScan(try FileHandle(forReadingFrom: url), ScanFileRequest(name: url.lastPathComponent, caller: .pMail))
        }
        // The person's own GuardDog is left out of it.
        core.guardDog = GuardDogClient(service: "com.pugglesoft.HealthyPaws.selftest.nobody")
        check(core.linkStatus.isReady, "it says it's ready")
        let unasked = try await scan(clean)
        check(unasked.result == .failed && unasked.error?.contains("turned off") == true,
              "nothing is checked for an app nobody has said yes to")
        for app in [LinkCaller.pMail, .guardDog] {
            _ = core.linkConsent(ConsentRequest(consent: LinkConsent(isOn: true, date: Date()), caller: app))
        }
        check(core.snapshot.workingWith == [.guardDog, .pMail], "a yes given in the other app counts here")
        let flagged = try await scan(attachment)
        check(flagged.result == .threat && flagged.canMove && flagged.threats.first?.reason.isEmpty == false,
              "an attachment is flagged, with a reason (\(flagged.result.rawValue) \(flagged.error ?? ""))")
        let fine = try await scan(clean)
        check(fine.result == .clean && fine.checked == 1, "a clean one isn't (\(fine.result.rawValue) \(fine.error ?? ""))")
        let ruled = try await scan(script)
        check(ruled.result == .threat && ruled.threats.first?.type == "mac", "Apple's rules are used too (\(ruled.result.rawValue))")
        let asked = await core.integrations()
        check(asked.pMailAsked != nil && core.openFindings.isEmpty, "asking is noted, and nothing is left to decide here")

        let moved = await core.linkMove(flagged.id)
        check(moved.error == nil && !files.fileExists(atPath: attachment.path),
              "the attachment goes to the Dog House when asked \(moved.error ?? "")")
        check((try? core.dogHouse.items().count) == 1, "and is there")
        let again = await core.linkMove(flagged.id)
        check(again.error != nil, "once")

        let report = ReportRequest(path: program.path, evidence: [LinkEvidence(kind: .blocklisted, detail: "bad.example")],
                                   caller: .guardDog)
        let verdict = await core.linkReport(report)
        check(verdict.result == .threat && verdict.threats.count == 1,
              "a reported program is checked (\(verdict.result.rawValue) \(verdict.error ?? ""))")
        check(core.openFindings.first?.evidence == ["GuardDog saw it try to reach bad.example, which is on a blocklist."]
              && core.openFindings.first?.appPath?.hasSuffix("/Reported.app") == true, "and kept with what was seen of it")
        check(files.fileExists(atPath: program.path), "and left where it is, for the person to decide")
        let nothing = await core.linkReport(ReportRequest(path: area.path + "/nothing", evidence: [], caller: .tool))
        check(nothing.result == .failed, "a program that isn't there is said so")

        print("Malware for another system…")
        let windows = area.appendingPathComponent("setup.exe")
        try write(windows, windowsSample)
        let foreign = try await scan(windows)
        check(foreign.result == .suspicious && foreign.threats.first?.system == "windows",
              "PMail is told it's for Windows (\(foreign.result.rawValue) \(foreign.threats.first?.system ?? "no system"))")
        let marked = await core.linkMarkSafe(try FileHandle(forReadingFrom: windows),
                                             MarkSafeRequest(name: "setup.exe", threat: "Test", caller: .pMail))
        check(marked.error == nil, "and can say it's safe \(marked.error ?? "")")
        check(try await scan(windows).result == .clean, "after which it isn't flagged")
        let store = core.store
        try store.removeAllowed(ids: try store.allowed().map(\.id))
        check(try await scan(windows).result == .suspicious, "until that's undone")
        for finding in try store.openFindings() { var old = finding; old.state = .gone; try store.update(old) }
        core.reload()
        _ = core.startScan(ScanRequest(kind: .files, paths: [windows.path], deep: true))
        let chosen = try await finished(core)
        check(chosen.threats == 0 && chosen.otherSystems == 1,
              "a scan counts it apart from threats (\(chosen.threats), \(chosen.otherSystems ?? 0))")
        let listed = core.openFindings.first
        check(listed?.system == .windows && listed.map(AutomaticMoves.isCertain) == false && core.openFindings.threats.isEmpty,
              "and lists it as nothing that moves by itself")
        let fetched = communityFetched
        var settings = core.settings
        settings.usesCommunityRules = false
        core.change(settings)
        check(core.saved.definitions.communityRules == nil, "community rules turned off aren't counted")
        check(try await scan(windows).result == .clean, "and nothing is checked by them")
        await turnOnCommunityRules(core)
        check(communityFetched == fetched && core.saved.definitions.communityRules != nil,
              "turned on again within the day, nothing is downloaded")
        core.scanner.close()
        core.engine.close()
    }

    // MARK: Automatic protection

    private static func until(_ seconds: Double, _ condition: () -> Bool) async throws -> Bool {
        let end = Date() + seconds
        while Date() < end {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// A Chromium cache entry holding `content`.
    private static func cacheEntry(_ content: String) -> Data {
        func little(_ value: UInt64, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        let key = Array("https://example.com/get".utf8), content = Array(content.utf8), headers = Array("HTTP/1.1 200 OK".utf8)
        var bytes = little(0xfcfb6d1ba7725c30, 8) + little(5, 4) + little(UInt64(key.count), 4) + little(0, 8)
        bytes += key + content
        bytes += little(0xf4fa6f45970d41d8, 8) + little(1, 4) + little(0, 4) + little(UInt64(content.count), 8)
        bytes += headers
        bytes += little(0xf4fa6f45970d41d8, 8) + little(1, 4) + little(0, 4) + little(UInt64(headers.count), 8)
        return Data(bytes)
    }

    /// The start of a Windows program, and the marker the debug build's Windows rule looks for.
    private static let windowsSample = "MZ\u{90}\u{0}\u{3}\u{0}\u{0}\u{0}\u{4}\u{0} HEALTHYPAWS-HARMLESS-WINDOWS-MARKER\n"

    /// Drops files into a pretend home folder, and sees what automatic protection does with them.
    private static func protection(_ folder: URL, core: HelperCore, eicar: String, marked: String) async throws {
        print("Automatic protection…")
        let files = FileManager.default
        let area = folder.appendingPathComponent("protected", isDirectory: true)
        let staging = folder.appendingPathComponent("staging", isDirectory: true)
        let mount = area.appendingPathComponent("mnt").path
        _ = try? run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount])
        try? files.removeItem(at: area)
        try? files.removeItem(at: staging)
        func path(_ name: String) -> String { area.appendingPathComponent(name).path }
        func write(_ name: String, _ data: Data) throws {
            try files.createDirectory(atPath: (path(name) as NSString).deletingLastPathComponent,
                                      withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: path(name)))
        }
        func write(_ name: String, _ text: String) throws { try write(name, Data(text.utf8)) }
        func exists(_ name: String) -> Bool { files.fileExists(atPath: path(name)) }
        for name in ["home/Downloads", "home/Documents", "home/Projects", "home/Elsewhere", "home/Applications", "tmp", "mnt",
                     "home/Library/Caches/Google/Chrome/Default/Cache/Cache_Data"] {
            try files.createDirectory(atPath: path(name), withIntermediateDirectories: true)
        }

        var moved: [DogHouseItem] = []
        var left: [Finding] = []
        var disks = 0
        var told = 0
        core.onNotice = { notice in
            switch notice {
            case let .moved(items): moved += items
            case let .attention(findings, _): left += findings
            case .disk: disks += 1
            case let .threats(count): told += count
            default: break
            }
        }
        core.surroundings = .init(home: path("home"), temporary: [path("tmp")], applications: [path("home/Applications")],
                                  confinedTo: area.path)
        let protector = Protector(core: core, surroundings: core.surroundings)
        core.protector = protector
        protector.configure()
        check(try await until(10) { core.protection.isOn }, "protection starts")
        // The new folders' own events go by first.
        try await Task.sleep(for: .seconds(2))

        /// Waits for a file to be moved away, and says how long that took.
        func goes(_ name: String, _ what: String, within seconds: Double = 8) async throws {
            let start = Date()
            let went = try await until(seconds) { !exists(name) }
            check(went, "\(what) goes to the Dog House (\(String(format: "%.1f", -start.timeIntervalSinceNow)) s)")
        }

        try write("home/Downloads/eicar.com", eicar)
        try await goes("home/Downloads/eicar.com", "a download", within: 20)
        try write("home/Downloads/second.sh", marked)
        try await goes("home/Downloads/second.sh", "with the engines loaded, the next", within: 3)
        try write("tmp/dropper.sh", marked)
        try await goes("tmp/dropper.sh", "a script in a temporary folder", within: 2)

        try write("home/Downloads/tool.sh.crdownload", marked)
        try await Task.sleep(for: .seconds(3))
        check(exists("home/Downloads/tool.sh.crdownload"), "a download still arriving is left alone")
        try files.moveItem(atPath: path("home/Downloads/tool.sh.crdownload"), toPath: path("home/Downloads/tool.sh"))
        try await goes("home/Downloads/tool.sh", "and checked once it has its name")

        // Another system's malware: listed where files arrive, never moved, and not looked for elsewhere.
        var settings = core.settings
        settings.protectionIsDeep = true
        core.change(settings)
        try await Task.sleep(for: .seconds(2))
        try write("home/Downloads/setup.exe", windowsSample)
        let arrived = path("home/Downloads/setup.exe")
        check(try await until(60) { core.openFindings.contains { $0.path == arrived } },
              "a Windows file that arrives is listed")
        check(exists("home/Downloads/setup.exe") && core.openFindings.first { $0.path == arrived }?.system == .windows,
              "and left where it is")
        try write("home/Elsewhere/tool.exe", windowsSample)
        chmod(path("home/Elsewhere/tool.exe"), 0o755)
        try await Task.sleep(for: .seconds(5))
        check(!core.openFindings.contains { $0.path == path("home/Elsewhere/tool.exe") },
              "one outside the places files arrive isn't looked at for that")
        try files.removeItem(atPath: arrived)
        try files.removeItem(atPath: path("home/Elsewhere/tool.exe"))
        core.reload()
        settings.protectionIsDeep = false
        core.change(settings)
        try await Task.sleep(for: .seconds(2))

        try write("home/Projects/run.sh", marked)
        try write("home/Elsewhere/plain.sh", marked)
        try write("home/Downloads/mysite.app/index.sh", marked)
        try write("home/Downloads/mysite.app/keep.txt", "Keep me.\n")
        try write("home/Documents/clean.sh", "#!/bin/sh\necho clean\n")
        try await Task.sleep(for: .seconds(3))
        check(exists("home/Projects/run.sh"), "an ordinary file outside the watched places isn't read")
        chmod(path("home/Projects/run.sh"), 0o755)
        try await goes("home/Projects/run.sh", "one made executable")
        try write("home/Elsewhere/saved.sh", marked)
        setxattr(path("home/Elsewhere/saved.sh"), "com.apple.quarantine", "0081;0;Safari;", 14, 0, 0)
        try await goes("home/Elsewhere/saved.sh", "one marked as downloaded")
        check(exists("home/Elsewhere/plain.sh") && exists("home/Documents/clean.sh"), "the rest stay")

        let cached = "home/Library/Caches/Google/Chrome/Default/Cache/Cache_Data/0123456789abcdef_0"
        try write(cached, cacheEntry(marked))
        try await goes(cached, "what a browser only cached")

        try files.createDirectory(at: staging.appendingPathComponent("Bad.app/Contents/MacOS"),
                                  withIntermediateDirectories: true)
        try Data(marked.utf8).write(to: staging.appendingPathComponent("Bad.app/Contents/MacOS/Bad"))
        try Data("<plist version=\"1.0\"><dict></dict></plist>".utf8)
            .write(to: staging.appendingPathComponent("Bad.app/Contents/Info.plist"))
        try files.moveItem(atPath: staging.appendingPathComponent("Bad.app").path, toPath: path("home/Applications/Bad.app"))
        try await goes("home/Applications/Bad.app", "an app moved into Applications, whole")

        check(!exists("home/Downloads/mysite.app/index.sh") && exists("home/Downloads/mysite.app/keep.txt"),
              "a folder only named like an app loses just the threat")
        check(moved.count == 9 && core.openFindings.isEmpty, "each is told of (\(moved.count)), none left open (\(core.openFindings.count))")
        let history = (try? core.store.findings()) ?? []
        check(history.filter { $0.automatic == true && $0.state == .quarantined }.count >= 9, "History says it was automatic")

        // A disk image, mounted out of sight as some malware does.
        try files.createDirectory(at: staging.appendingPathComponent("disk"), withIntermediateDirectories: true)
        try Data(eicar.utf8).write(to: staging.appendingPathComponent("disk/eicar.com"))
        let image = staging.appendingPathComponent("test.dmg").path
        try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "5m", "-fs", "HFS+", "-volname", "HPSelfTest",
                                     "-srcfolder", staging.appendingPathComponent("disk").path, image])
        try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount, image])
        let seen = try await until(20) { left.contains { $0.path == mount + "/eicar.com" } }
        check(seen, "a hidden disk image is checked as it's mounted")
        check(core.openFindings.contains { $0.path == mount + "/eicar.com" } && disks == 0,
              "what can't be moved off it stays listed")
        try run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount])
        core.reload()
        check(core.openFindings.isEmpty, "and clears once it's ejected")

        let item = moved.first { $0.originalPath == path("home/Downloads/eicar.com") }
        let restored = await core.handle(.restore(items: [item?.id ?? UUID()], alwaysAllow: false))
        check(restored.error == nil && exists("home/Downloads/eicar.com"), "restored \(restored.error ?? "")")
        try await Task.sleep(for: .seconds(4))
        check(exists("home/Downloads/eicar.com") && core.openFindings.isEmpty, "and not taken straight back")

        settings = core.settings
        settings.protectsAutomatically = false
        core.change(settings)
        check(!core.protection.isOn, "turned off, it stops")
        try write("home/Downloads/after.com", eicar)
        try await Task.sleep(for: .seconds(3))
        check(exists("home/Downloads/after.com"), "and nothing more is touched")

        print("Quick Scan…")
        try write("home/.helper", marked)
        try write("home/Library/LaunchAgents/agent.sh", marked)
        let unread = "home/Library/Caches/Google/Chrome/Default/Cache/Cache_Data/fedcba9876543210_0"
        try write(unread, cacheEntry(marked))
        try write("home/Projects/elsewhere.sh", marked)
        // Started as TidyPaws starts it, on this pretend Mac: never before someone says yes, and then the window's own.
        let tidyPaws = QuickScanRequest(caller: .tidyPaws)
        let refused = core.linkQuickScan(tidyPaws)
        check(refused.error == "Working with TidyPaws is turned off in HealthyPaws." && !core.isScanning,
              "TidyPaws can't start one until someone says yes (\(refused.error ?? "started"))")
        _ = core.linkConsent(ConsentRequest(consent: LinkConsent(isOn: true, date: Date()), caller: .tidyPaws))
        let stale = core.linkConsent(ConsentRequest(consent: LinkConsent(isOn: false, date: Date() - 60), caller: .tidyPaws))
        check(stale.isOn == true && core.snapshot.workingWith == [.tidyPaws],
              "a yes given in TidyPaws counts here, and an earlier no doesn't undo it")
        let state = try JSONDecoder().decode(HelperCore.Saved.self,
                                             from: Data(contentsOf: core.folder.appendingPathComponent("State.json")))
        check(state.links?[LinkCaller.tidyPaws.rawValue]?.isOn == true, "and it's kept")
        let started = core.linkQuickScan(tidyPaws)
        check(started.error == nil && core.isScanning && core.progress?.kind == .quick && core.linkStatus.isScanning == true,
              "it starts when TidyPaws asks \(started.error ?? "")")
        let running = core.progress?.id
        let again = core.linkQuickScan(tidyPaws)
        check(again.error == nil && core.progress?.id == running, "asked again, the scan under way goes on")
        check(core.saved.linkAsked?[LinkCaller.tidyPaws.rawValue] != nil, "and asking is noted")
        let quick = try await finished(core)
        let flagged = Set(core.openFindings.map { String($0.path.dropFirst(area.path.count + 1)) })
        check(quick.outcome == .completed, "it completes (\(quick.outcome.rawValue) \(quick.message ?? ""))")
        for name in ["home/Downloads/after.com", "home/.helper", "home/Library/LaunchAgents/agent.sh", unread] {
            check(flagged.contains(name), "it finds \((name as NSString).lastPathComponent)")
        }
        check(!flagged.contains("home/Projects/elsewhere.sh"), "and leaves what's outside the high-risk places")
        check(exists("home/.helper"), "a scan asks before moving anything")
        check(quick.kind == .quick && !quick.deep && (try? core.store.lastCompleted([.quick]))?.id == quick.id
              && told == quick.threats, "it's kept in History and told of as one started here (\(told) told)")
        let status = core.linkStatus
        check(status.canQuickScan == true && status.isScanning == false
              && status.lastScan == LinkScanSummary(name: "Quick Scan", finished: quick.finishedAt - HelperCore.clockShift,
                                                    threats: quick.threats)
              && status.openThreats == core.openFindings.threats.count,
              "TidyPaws is told how it went (\(status.lastScan?.threats ?? -1) threats, \(status.openThreats ?? -1) open)")

        print("A scheduled scan profile…")
        let time = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let profile = ScanProfile(name: "Elsewhere", paths: [path("home/Elsewhere")], types: [.windows],
                                  timing: ScanTiming(every: .day, hour: time.hour ?? 0, minute: time.minute ?? 0))
        (settings.systemTiming.isOn, settings.deepTiming.isOn, settings.profiles) = (false, false, [profile])
        core.change(settings)
        core.runSchedules()
        check(!core.isScanning, "a time already gone by isn't made up for")
        core.saved.scheduled?[profile.id.uuidString] = Date() - 2 * 60 * 60
        core.runSchedules()
        check(core.isScanning, "its scan starts when its time comes")
        let scheduled = try await finished(core)
        check(scheduled.title == "Elsewhere" && scheduled.kind == .profile && scheduled.deep && scheduled.outcome == .completed,
              "it's recorded by its name (\(scheduled.title), \(scheduled.outcome.rawValue) \(scheduled.message ?? ""))")
        check(core.openFindings.contains { $0.path == path("home/Elsewhere/plain.sh") }, "it finds what's there")
        core.runSchedules()
        check(!core.isScanning, "and doesn't start twice")
        settings.protectsAutomatically = true
        core.change(settings)
        protector.stop()
        core.onNotice = { _ in }
        core.scanner.close()
        core.engine.close()
    }
}
#endif
