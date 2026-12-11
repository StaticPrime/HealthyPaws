import AppKit
import HealthyPawsKit
import PawsWire
import PuggleLink

/// What GuardDog, PMail and the `healthypaws` command ask of HealthyPaws, and what it asks GuardDog.
extension HelperCore {
    /// A threat found in a file another app had checked, kept so it can be moved if that's asked.
    nonisolated struct LinkFound: Sendable {
        var path: String
        var hash: String
        var name: String
        var source: DetectionSource
        var severity: Severity
    }

    /// What findings from a report are recorded under: there's no scan in History for each.
    private static let reportID = UUID(uuidString: "50415753-0000-0000-0000-000000000004")!
    private static let mostRemembered = 100

    var linkStatus: HealthyPawsStatus {
        HealthyPawsStatus(version: version, protectionOn: settings.protectsAutomatically && protector?.isOn == true,
                          isReady: saved.definitions.isReady, definitionsDate: saved.definitions.versions?.built,
                          definitionsCheckedAt: saved.definitions.lastSucceeded, fullDiskAccess: hasFullDiskAccess)
    }

    // MARK: Checking for another app

    /// Checks one open file with every definition type.
    func linkScan(_ file: FileHandle, _ request: ScanFileRequest) async -> LinkVerdict {
        heard(from: request.caller)
        let name = String((request.name as NSString).lastPathComponent.prefix(255))
        return await inTurn { await self.check(file, name: name) }
    }

    /// Checks a program and what starts it, and keeps what was seen of it with anything found.
    func linkReport(_ request: ReportRequest) async -> LinkVerdict {
        heard(from: request.caller)
        return await inTurn { await self.check(request) }
    }

    /// Moves the file a `linkScan` found a threat in, if it's still the file that was checked.
    func linkMove(_ id: UUID) async -> LinkAnswer {
        guard let found = linkFound[id] else {
            return LinkAnswer(error: "HealthyPaws no longer has that check. Have the file checked again.")
        }
        let (store, dogHouse, scanID) = (store, dogHouse, Self.reportID)
        let problem = await Task.detached(priority: .userInitiated) { () -> String? in
            guard FileHash.of(path: found.path) == found.hash else { return "The file has changed or gone since it was checked." }
            var info = stat()
            let size = lstat(found.path, &info) == 0 ? Int64(info.st_size) : 0
            do {
                _ = try dogHouse.take(found.path, name: found.name, source: found.source, mayAsk: false)
            } catch {
                return error.localizedDescription
            }
            var finding = Finding(scanID: scanID, path: found.path, name: found.name, source: found.source,
                                  severity: found.severity, state: .quarantined, date: Date(), size: size)
            finding.hash = found.hash
            _ = try? store.record(finding)
            return nil
        }.value
        if problem == nil { linkFound[id] = nil }
        reload()
        return LinkAnswer(error: problem)
    }

    private func heard(from caller: LinkCaller) {
        saved.linkAsked = (saved.linkAsked ?? [:]).merging([caller.rawValue: Date()]) { _, new in new }
        save()
    }

    /// One check for another app at a time, in the order they were asked.
    private func inTurn(_ check: @escaping @MainActor () async -> LinkVerdict) async -> LinkVerdict {
        linkChecks += 1
        changed()
        let before = linkTurn
        let turn = Task {
            await before?.value
            return await check()
        }
        linkTurn = Task { _ = await turn.value }
        let verdict = await turn.value
        linkChecks -= 1
        if linkChecks == 0 { unloadLater() }
        changed()
        return verdict
    }

    private func failed(_ why: String) -> LinkVerdict { LinkVerdict(result: .failed, error: why) }

    /// Loads every definition type for one check, and keeps anything else from loading fewer until it's done.
    private func withEveryType(_ check: (Loaded) async -> LinkVerdict) async -> LinkVerdict {
        if !saved.definitions.isReady {
            await withCheckedContinuation { done in updateDefinitions { done.resume() } }
        }
        guard saved.definitions.versions != nil else { return failed("The virus definitions couldn’t be downloaded.") }
        refreshRules()
        // A load already under way finishes first.
        while preparing != nil || loadingForProtection != nil { try? await Task.sleep(for: .milliseconds(200)) }
        closing?.cancel()
        linkHolds = Set(SignatureType.allCases)
        defer { linkHolds = nil }
        isLoadingForLink = true
        let (loaded, problem) = await loadEngines(SignatureType.allCases)
        isLoadingForLink = false
        guard let loaded else { return failed(problem ?? "The virus definitions couldn’t be loaded.") }
        return await check(loaded)
    }

    private func check(_ file: FileHandle, name: String) async -> LinkVerdict {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return failed("That isn’t a file HealthyPaws can check.")
        }
        guard info.st_size <= LinkChecks.largestFile else { return failed("The file is too large to check.") }
        return await withEveryType { _ in
            let engines = Engines(scanner: scanner, engine: engine)
            let definitions: ScanReply = await withCheckedContinuation { done in
                engines.checkDefinitions(file, name: name) { done.resume(returning: $0) }
            }
            let rules: EngineScanReply = await withCheckedContinuation { done in
                engines.checkRules(file) { done.resume(returning: $0) }
            }
            var verdict = LinkVerdict(result: .clean, checked: 1)
            guard let found = ScanRun.detection(definitions: definitions, rules: rules) else {
                if definitions.verdict == .failed || rules.error != nil {
                    return failed(definitions.error ?? rules.error ?? "The file couldn’t be checked.")
                }
                return verdict
            }
            let hash = await Task.detached { FileHash.of(descriptor: file.fileDescriptor) }.value
            if let hash, (try? store.isAllowed(hash: hash)) == true { return verdict }
            verdict.threats = [LinkChecks.threat(name: found.name, source: found.source, severity: found.severity)]
            verdict.result = LinkChecks.result(of: verdict.threats)
            // It can be moved only if it's on disk where it says it is.
            if let hash, let path = Self.path(of: file), FileHash.of(path: path) == hash {
                remember(LinkFound(path: path, hash: hash, name: found.name, source: found.source,
                                   severity: found.severity), as: verdict.id)
                verdict.canMove = true
            }
            return verdict
        }
    }

    private func remember(_ found: LinkFound, as id: UUID) {
        linkFound[id] = found
        linkFoundOrder.append(id)
        if linkFoundOrder.count > Self.mostRemembered { linkFound[linkFoundOrder.removeFirst()] = nil }
    }

    private nonisolated static func path(of file: FileHandle) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard fcntl(file.fileDescriptor, F_GETPATH, &buffer) == 0 else { return nil }
        return TreeWalker.usualPath(String(cString: buffer))
    }

    private func check(_ request: ReportRequest) async -> LinkVerdict {
        guard request.path.hasPrefix("/"), let real = realpath(request.path, nil) else {
            return failed("There’s no program there to check.")
        }
        let path = TreeWalker.usualPath(String(cString: real))
        free(real)
        let target = ScanRun.appBundle(holding: path) ?? path
        let roots = [target] + StartupItems.starting(target, home: surroundings.home)
        let evidence = LinkChecks.sentences(request.evidence, from: request.caller)
        return await withEveryType { engines in
            var setup = ScanRun.Setup(request: ScanRequest(kind: .files, paths: roots),
                                      plan: ScanPlan(steps: [ScanPlan.Step(step: .files, roots: roots)]),
                                      types: engines.types, excluded: excludedFromScans, keys: engines.keys,
                                      expectedFiles: roots.count)
            setup.id = Self.reportID
            setup.width = 2
            setup.browsers = protector?.browserFolders ?? []
            let store = store
            let found = Protector.Collected()
            let run = ScanRun(setup: setup, checker: Engines(scanner: scanner, engine: engine), cache: cache,
                              isAllowed: { (try? store.isAllowed(hash: $0)) == true },
                              found: { finding in
                                  var finding = finding
                                  finding.evidence = evidence.isEmpty ? nil : evidence
                                  finding.severity = LinkChecks.severity(finding.severity, evidence: request.evidence)
                                  if let kept = try? store.record(finding) { found.add(kept) }
                              })
            let ended = await withCheckedContinuation { done in run.start { done.resume(returning: $0) } }
            return tell(of: found.all, evidence: evidence.first, ended.record)
        }
    }

    /// Says what a report came to: to the person, if something was found, and to whoever asked.
    private func tell(of findings: [Finding], evidence: String?, _ record: ScanRecord) -> LinkVerdict {
        let threats = findings.map {
            LinkChecks.threat(name: $0.name, source: $0.source, severity: $0.severity, path: $0.path)
        }
        var verdict = LinkVerdict(result: LinkChecks.result(of: threats), threats: threats,
                                  checked: record.checked + record.unchanged)
        if threats.isEmpty, verdict.checked == 0 {
            verdict.result = .failed
            verdict.error = record.unreadable > 0 ? "HealthyPaws couldn’t read it."
                : "There was nothing there for HealthyPaws to check."
        }
        guard let first = findings.first(where: AutomaticMoves.isCertain) ?? findings.first else { return verdict }
        reload()
        remind(telling: false)
        let reason = [Threats.summary(name: first.name, source: first.source), evidence].compactMap { $0 }
        onNotice(.attention(findings, reason: reason.joined(separator: " ")))
        askGuardDogToWatch(findings)
        return verdict
    }

    // MARK: Asking GuardDog

    /// A suspicion about a program is worth watching before anyone decides.
    func askGuardDogToWatch(_ findings: [Finding]) {
        let programs = Set(findings.filter { !AutomaticMoves.isCertain($0) }.map { $0.appPath ?? $0.path }
            .filter(LinkChecks.isProgram))
        guard !programs.isEmpty else { return }
        let guardDog = guardDog
        Task { for path in programs { await guardDog.watch(path, until: Date() + 24 * 60 * 60) } }
    }

    func networkSummary(_ id: UUID) async -> NetworkSummary? {
        guard let finding = try? store.findings(ids: [id]).first else { return nil }
        return await guardDog.networkSummary(finding.appPath ?? finding.path)
    }

    /// Has GuardDog deny these findings' programs every connection. Asked for by the person, and only then.
    func cutOff(_ ids: [UUID]) async -> String? {
        guard let findings = try? store.findings(ids: ids) else { return "The records couldn’t be read." }
        var problems: [String] = []
        var done: Set<String> = []
        for finding in findings {
            let program = finding.appPath ?? finding.path
            guard done.insert(program).inserted, LinkChecks.isProgram(program) else { continue }
            if let problem = await guardDog.block(program, reason: "HealthyPaws found \(finding.name).") {
                problems.append(problem)
            }
        }
        return problems.isEmpty ? nil : Set(problems).joined(separator: "\n")
    }

    func integrations() async -> IntegrationsStatus {
        func installed(_ identifier: String) -> Bool {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil
        }
        var status = IntegrationsStatus(guardDogInstalled: installed(PuggleLink.guardDogApp),
                                        pMailInstalled: installed(PuggleLink.pMailApp),
                                        guardDogAsked: saved.linkAsked?[LinkCaller.guardDog.rawValue],
                                        pMailAsked: saved.linkAsked?[LinkCaller.pMail.rawValue])
        if status.guardDogInstalled { status.guardDogLinked = await guardDog.status() != nil }
        return status
    }
}
