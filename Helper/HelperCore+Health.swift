import AppKit
import HealthyPawsKit

/// The Mac health checks. They run here because the Helper is what has Full Disk Access.
extension HelperCore {
    var healthSummary: HealthSummary {
        HealthSummary(checkedAt: healthReport?.checkedAt, warnings: healthReport?.count(.warning) ?? 0,
                      notices: healthReport?.count(.notice) ?? 0, isChecking: isCheckingHealth,
                      appsCheckedAt: healthReport?.appsCheckedAt)
    }

    /// Looks over what starts by itself and who can watch the Mac and, with `apps`, every app too, which takes longer.
    /// One look runs at a time.
    func checkHealth(apps: Bool) {
        guard beginHealthCheck(apps: apps) else { return }
        Task { await look(apps: apps, priority: .utility) }
    }

    /// Looks at what starts by itself again after a change the person asked for, and answers once that's done, so the
    /// page shows what the Mac holds now. A look already under way may have read it before the change, so another
    /// follows that.
    func checkHealthNow() async {
        guard beginHealthCheck(apps: false) else {
            wantsAppCheck = true
            return
        }
        await look(apps: false, priority: .userInitiated)
    }

    /// Whether a look may begin now. One at a time: a look asked for meanwhile follows the one under way.
    private func beginHealthCheck(apps: Bool) -> Bool {
        if isCheckingHealth {
            wantsAppCheck = wantsAppCheck || apps
            return false
        }
        isCheckingHealth = true
        changed()
        return true
    }

    private func look(apps: Bool, priority: TaskPriority) async {
        let places = HealthPlaces(home: surroundings.home, applications: surroundings.applications)
        let previous = healthReport
        let access = hasFullDiskAccess
        let kept = folder.appendingPathComponent("AppSignatures.json")
        let report = await Task.detached(priority: priority) {
            MacChecks.report(places, apps: apps, previous: previous, fullAccess: access, signatures: kept)
        }.value
        finishHealthCheck(report)
    }

    private func finishHealthCheck(_ report: HealthReport) {
        let old = healthReport
        healthReport = report
        isCheckingHealth = false
        write(report, to: "MacHealth.json")
        log.notice("Mac health: \(report.startup.count) startup, \(report.apps.count) apps, \(report.privacy.count) grants, \(report.count(.warning)) to look at, \(report.unread.count) not read")
        changed()
        // Only between two looks that could see everything: what was merely hidden before isn't new.
        if let old, old.fullAccess, report.fullAccess {
            let new = report.appeared(since: old)
            if !new.isEmpty { onNotice(.appeared(new)) }
        }
        if wantsAppCheck {
            wantsAppCheck = false
            checkHealth(apps: true)
        }
    }

    /// Takes back a permission an app that's gone still holds, then reads macOS's records again, so the answer is what
    /// macOS holds now. Only what the last look showed as left over.
    func removePermission(_ access: PrivacyGrant.Access, from client: String) async -> String? {
        guard hasFullDiskAccess, healthReport?.privacy.contains(where: {
            $0.access == access && $0.client == client && LeftoverPermission.canRemove($0)
        }) == true else { return "That isn’t listed as left over any more. Press Check Now and try again." }
        let folder = folder
        let places = HealthPlaces(home: surroundings.home, applications: surroundings.applications)
        let (problem, privacy) = await Task.detached(priority: .userInitiated) {
            let problem = LeftoverPermission.remove(access, from: client, in: folder, locate: MacChecks.locate,
                                                    register: MacChecks.register, reset: MacChecks.reset)
            return (problem, MacChecks.privacy(places))
        }.value
        log.notice("Removing a left-over permission: \(problem ?? "asked macOS", privacy: .public)")
        guard var report = healthReport, privacy.unread.isEmpty else {
            return problem ?? "HealthyPaws couldn’t check that it’s gone. Press Check Now."
        }
        report.privacy = privacy.grants
        MacChecks.finish(&report)
        healthReport = report
        write(report, to: "MacHealth.json")
        // A look already under way may have read the records before this.
        if isCheckingHealth { wantsAppCheck = true }
        changed()
        if let problem { return problem }
        return privacy.grants.contains { $0.access == access && $0.client == client }
            ? "macOS still holds this permission, so it wasn’t removed." : nil
    }

    /// Once a day, what starts by itself and who can watch are looked at again, and as soon as more can be seen.
    func checkHealthIfOld() {
        let couldSeeMore = healthReport?.fullAccess == false && hasFullDiskAccess
        guard couldSeeMore || Date().timeIntervalSince(healthReport?.checkedAt ?? .distantPast) > 24 * 60 * 60 else { return }
        checkHealth(apps: false)
    }

    /// Something changed where things start by themselves: looked at once it's been quiet for a moment.
    func startupChanged() {
        startupCheck?.cancel()
        startupCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { self?.checkHealth(apps: false) }
        }
    }
}

/// Gathers a report, off the main thread.
private nonisolated enum MacChecks {
    /// An app's signature as it was last read, and what the app looked like then.
    struct Kept: Codable {
        var stamp: String
        var date: Date
        var signature: CodeSignature
    }

    static func report(_ places: HealthPlaces, apps: Bool, previous: HealthReport?, fullAccess: Bool,
                       signatures: URL) -> HealthReport {
        var report = HealthReport(checkedAt: Date(), apps: previous?.apps ?? [], fullAccess: fullAccess)
        let browsers = Browsers.installed(home: places.home, applications: places.applications)
        report.startup = StartupCheck.entries(places, answers: answers())
        if fullAccess {
            report.startup += BrowserAddOns.entries(browsers, places: places)
            // macOS 27 moved each person's own record, which holds these two, to where no app may look.
            if !FileManager.default.isReadableFile(atPath: ownRecord(places)) { report.unlisted = [.camera, .microphone] }
            let privacy = privacy(places)
            report.privacy = privacy.grants
            if !privacy.unread.isEmpty { report.unread.append("Some of macOS’s records of permissions couldn’t be read.") }
        } else {
            report.unread.append("Without Full Disk Access, HealthyPaws can’t see who may watch your Mac, or what’s been added to browsers.")
        }
        report.appsCheckedAt = previous?.appsCheckedAt
        if apps {
            report.apps = appRecords(places, signatures: signatures)
            report.appsCheckedAt = Date()
        }
        finish(&report)
        return report
    }

    static func finish(_ report: inout HealthReport) {
        report.crossReference()
        // A build that Apple hasn't checked would otherwise warn about itself.
        if let end = Bundle.main.bundlePath.range(of: ".app/") {
            report.spare(String(Bundle.main.bundlePath[..<end.lowerBound]) + ".app")
        }
    }

    // MARK: macOS's records of permissions

    private static func ownRecord(_ places: HealthPlaces) -> String {
        places.home + "/Library/Application Support/com.apple.TCC/TCC.db"
    }

    static func privacy(_ places: HealthPlaces) -> (grants: [PrivacyGrant], unread: [String]) {
        PrivacyCheck.grants(databases: [ownRecord(places), places.library + "/Application Support/com.apple.TCC/TCC.db"],
                            locate: locate)
    }

    static func locate(_ identifier: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)?.path
    }

    static func register(_ app: URL) {
        _ = LSRegisterURL(app as CFURL, true)
    }

    /// Has macOS reset one permission for one app, which it never does without the app being named.
    static func reset(_ service: String, _ client: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, client]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Reading everything in a large app takes seconds, so it's done again only when the app has changed, or after a
    /// week.
    private static func appRecords(_ places: HealthPlaces, signatures: URL) -> [AppRecord] {
        var kept = (try? Data(contentsOf: signatures)).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
        var seen: [String: Kept] = [:]
        let records = AppTrust.apps(in: places.applications).map { app in
            AppTrust.record(of: app) { path in
                let stamp = stamp(of: path)
                if let known = kept[path], known.stamp == stamp, Date().timeIntervalSince(known.date) < 7 * 24 * 60 * 60 {
                    seen[path] = known
                    return known.signature
                }
                var signature = CodeSignature.read(path)
                // macOS looks after Apple's and the App Store's; the others are read through for changes.
                if ![.apple, .appStore, .unsigned, .broken, .revoked, .missing, .unreadable].contains(signature.signer) {
                    signature = CodeSignature.read(path, thorough: true)
                }
                seen[path] = Kept(stamp: stamp, date: Date(), signature: signature)
                return signature
            }
        }
        kept = seen
        try? JSONEncoder().encode(kept).write(to: signatures, options: .atomic)
        return records
    }

    private static func stamp(of app: String) -> String {
        let program = (NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleExecutable"] as? String)
            .map { "/Contents/MacOS/" + $0 }
        return ["", "/Contents/Info.plist", "/Contents/_CodeSignature/CodeResources", program ?? ""].map { part in
            var info = stat()
            return stat(app + part, &info) == 0 ? "\(info.st_ino):\(info.st_ctimespec.tv_sec)" : "-"
        }.joined(separator: ",")
    }

    // MARK: Asking macOS

    private static func answers() -> SystemAnswers {
        var answers = SystemAnswers(crontab: String(decoding: run("/usr/bin/crontab", ["-l"]), as: UTF8.self))
        for domain in ["gui/\(getuid())", "system"] {
            // Lines like `"com.example.agent" => disabled`.
            for line in text("/bin/launchctl", ["print-disabled", domain]).split(separator: "\n") {
                let parts = line.split(separator: "\"")
                guard parts.count >= 2 else { continue }
                let label = String(parts[1])
                if line.hasSuffix("disabled") || line.hasSuffix("true") {
                    answers.disabled.insert(label)
                } else {
                    answers.enabled.insert(label)
                }
            }
        }
        for line in text("/bin/launchctl", ["list"]).split(separator: "\n").dropFirst() {
            if let label = line.split(separator: "\t").last, !label.hasPrefix("application.") {
                answers.enabled.insert(String(label))
            }
        }
        answers.profiles = run("/usr/sbin/system_profiler", ["SPConfigurationProfileDataType", "-xml"])
        return answers
    }

    private static func text(_ program: String, _ arguments: [String]) -> String {
        String(decoding: run(program, arguments), as: UTF8.self)
    }

    private static func run(_ program: String, _ arguments: [String]) -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return Data() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }
}
