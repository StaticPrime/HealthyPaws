import AppKit
import HealthyPawsKit
import PawsWire
import PuggleLink

/// What GuardDog, PMail, TidyPaws and the `healthypaws` command ask of HealthyPaws, and what it asks GuardDog.
extension HelperCore {
    /// A threat found in a file another app had checked, kept so it can be moved if that's asked.
    nonisolated struct LinkFound: Sendable {
        var caller: LinkCaller
        var path: String
        var hash: String
        var name: String
        var source: DetectionSource
        var severity: Severity
        var system: OtherSystem?
    }

    /// What findings from a report are recorded under: there's no scan in History for each.
    private static let reportID = UUID(uuidString: "50415753-0000-0000-0000-000000000004")!
    private static let mostRemembered = 100

    /// Asked often, so it's made of what's already at hand: the last scan and what's open are read as History changes.
    var linkStatus: HealthyPawsStatus {
        HealthyPawsStatus(version: version, protectionOn: settings.protectsAutomatically && protector?.isOn == true,
                          isReady: saved.definitions.isReady, definitionsDate: saved.definitions.versions?.built,
                          definitionsCheckedAt: saved.definitions.lastSucceeded, fullDiskAccess: hasFullDiskAccess,
                          canQuickScan: true, isScanning: isScanning,
                          lastScan: lastScan.map {
                              LinkScanSummary(name: $0.title, finished: $0.finishedAt - Self.clockShift, threats: $0.threats)
                          },
                          openThreats: openFindings.threats.count)
    }

    // MARK: Working together

    /// Where HealthyPaws stands with another app.
    func consent(with partner: LinkCaller) -> LinkConsent {
        var consent = saved.links?[partner.rawValue] ?? LinkConsent()
        consent.isAsking = asking.contains(partner)
        return consent
    }

    private func keep(_ consent: LinkConsent, with partner: LinkCaller) {
        var kept = consent
        kept.isAsking = false
        let before = saved.links?[partner.rawValue]
        saved.links = (saved.links ?? [:]).merging([partner.rawValue: kept]) { _, new in new }
        save()
        // An answer given anywhere settles the question here.
        if kept.isOn != nil, asking.remove(partner) != nil { onNotice(.linkAnswered(partner)) }
        // HealthyPaws never connects to PMail: it's told to come and ask.
        if partner == .pMail, before?.isOn != kept.isOn {
            DistributedNotificationCenter.default().postNotificationName(.init(PuggleLink.healthyPawsChanged), object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
        }
        changed()
    }

    /// Another app says where it stands, and hears where HealthyPaws does.
    func linkConsent(_ request: ConsentRequest) -> LinkConsent {
        guard request.caller != .tool else { return LinkConsent() }
        if request.caller == .pMail {
            saved.pMailLinks = true
            // PMail can't be asked what's on its screen, so what it last said is remembered for a while.
            pMailAskedAt = request.consent.isAsking ? Date() : nil
        }
        keep(consent(with: request.caller).merged(with: request.consent), with: request.caller)
        return consent(with: request.caller)
    }

    /// The person's own answer, which the other app is told.
    func setIntegration(_ partner: LinkCaller, _ on: Bool) {
        keep(LinkConsent(isOn: on, date: Date()), with: partner)
        if partner == .guardDog { Task { await syncWithGuardDog(mayAsk: false) } }
    }

    /// As HealthyPaws starts, which it does after every update, and each time it's opened: finds the apps it can work
    /// with, takes an answer given there, and asks about any nobody has answered for. TidyPaws asks in its own window, and
    /// its answer comes through `linkConsent`: HealthyPaws never asks about it.
    func lookForPartners() {
        Task { await syncWithGuardDog(mayAsk: true) }
        // Not while PMail is asking the same thing.
        if pMailCanLink, Date().timeIntervalSince(pMailAskedAt ?? .distantPast) > 10 * 60 { ask(.pMail) }
    }

    /// Tells GuardDog where HealthyPaws stands, and takes its answer if that's the later one. Returns whether this
    /// GuardDog can work with HealthyPaws.
    @discardableResult
    private func syncWithGuardDog(mayAsk: Bool) async -> Bool {
        guard installed(PuggleLink.guardDogApp), let theirs = await guardDog.consent(consent(with: .guardDog)) else {
            return false
        }
        keep(consent(with: .guardDog).merged(with: theirs), with: .guardDog)
        if mayAsk, !theirs.isAsking { ask(.guardDog) }
        return true
    }

    private func ask(_ partner: LinkCaller) {
        guard consent(with: partner).isOn == nil, asking.insert(partner).inserted else { return }
        onNotice(.askToLink(partner))
    }

    /// A PMail that says in its Info.plist that it can, or one that has been in touch.
    private var pMailCanLink: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: PuggleLink.pMailApp) else { return false }
        return saved.pMailLinks == true || Bundle(url: app)?.object(forInfoDictionaryKey: "PuggleLink") != nil
    }

    private func installed(_ identifier: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil
    }

    /// Why HealthyPaws won't do something for an app; nil when it will.
    private func refusal(for caller: LinkCaller) -> String? {
        LinkChecks.refusal(for: caller, consent: consent(with: caller))
    }

    // MARK: Checking for another app

    /// Checks one open file with the definition types chosen for whoever sent it.
    func linkScan(_ file: FileHandle, _ request: ScanFileRequest) async -> LinkVerdict {
        if let why = refusal(for: request.caller) { return failed(why) }
        heard(from: request.caller)
        let name = String((request.name as NSString).lastPathComponent.prefix(255))
        return await inTurn { await self.check(file, name: name, for: request.caller, purpose: request.purpose ?? .file) }
    }

    /// Checks a program and what starts it, and keeps what was seen of it with anything found.
    func linkReport(_ request: ReportRequest) async -> LinkVerdict {
        if let why = refusal(for: request.caller) { return failed(why) }
        heard(from: request.caller)
        return await inTurn { await self.check(request) }
    }

    /// Moves the file a `linkScan` found a threat in, if it's still the file that was checked.
    func linkMove(_ id: UUID) async -> LinkAnswer {
        guard let found = linkFound[id] else {
            return LinkAnswer(error: "HealthyPaws no longer has that check. Have the file checked again.")
        }
        if let why = refusal(for: found.caller) { return LinkAnswer(error: why) }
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
            finding.system = found.system
            _ = try? store.record(finding)
            return nil
        }.value
        if problem == nil { linkFound[id] = nil }
        reload()
        return LinkAnswer(error: problem)
    }

    /// Remembers a file as fine, because the person said so in another app.
    func linkMarkSafe(_ file: FileHandle, _ request: MarkSafeRequest) async -> LinkAnswer {
        if let why = refusal(for: request.caller) { return LinkAnswer(error: why) }
        heard(from: request.caller)
        let name = String((request.name as NSString).lastPathComponent.prefix(255))
        let threat = String(request.threat.filter { !$0.isNewline }.prefix(200))
        let store = store
        let problem = await Task.detached(priority: .userInitiated) { () -> String? in
            guard let hash = FileHash.of(descriptor: file.fileDescriptor) else { return "HealthyPaws couldn’t read it." }
            do {
                try store.allow(path: name, hash: hash, name: threat, date: Date())
            } catch {
                return error.localizedDescription
            }
            // The same file waiting to be decided about is settled too.
            for var finding in (try? store.openFindings()) ?? [] where finding.hash == hash {
                finding.state = .allowed
                try? store.update(finding)
            }
            return nil
        }.value
        reload()
        return LinkAnswer(error: problem)
    }

    // MARK: Scanning for another app

    /// Starts the Quick Scan the window and the menu bar start, so it's shown, kept in History and told of as if it had
    /// been started here, for Mac threats alone. Answered as it starts. With a scan of any kind under way, nothing more
    /// is started, and that's no problem: there's one going.
    func linkQuickScan(_ request: QuickScanRequest) -> LinkAnswer {
        if let why = refusal(for: request.caller) { return LinkAnswer(error: why) }
        heard(from: request.caller)
        guard !isScanning else { return LinkAnswer() }
        return LinkAnswer(error: startScan(ScanRequest(kind: .quick)))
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

    /// Loads these definition types for one check, and keeps anything else from loading fewer until it's done. With
    /// `keepsMore`, definitions already loaded that include these will do, rather than loading again.
    private func withTypes(_ chosen: [SignatureType], keepsMore: Bool = false,
                           _ check: (Loaded) async -> LinkVerdict) async -> LinkVerdict {
        if !saved.definitions.isReady {
            await withCheckedContinuation { done in updateDefinitions { done.resume() } }
        }
        guard saved.definitions.versions != nil else { return failed("The virus definitions couldn’t be downloaded.") }
        refreshRules()
        // A load already under way finishes first.
        while preparing != nil || loadingForProtection != nil { try? await Task.sleep(for: .milliseconds(200)) }
        closing?.cancel()
        // Never fewer than a scan or automatic protection is checking with.
        var types = Set(chosen)
        if let engines, run != nil || protector?.holds != nil || (keepsMore && engines.types.isSuperset(of: types)) {
            types.formUnion(engines.types)
        }
        linkHolds = types
        defer { linkHolds = nil }
        isLoadingForLink = true
        let (loaded, problem) = await loadEngines(SignatureType.allCases.filter(types.contains))
        isLoadingForLink = false
        guard let loaded else { return failed(problem ?? "The virus definitions couldn’t be loaded.") }
        return await check(loaded)
    }

    private func check(_ file: FileHandle, name: String, for caller: LinkCaller, purpose: LinkPurpose) async -> LinkVerdict {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return failed("That isn’t a file HealthyPaws can check.")
        }
        guard info.st_size <= LinkChecks.largestFile else { return failed("The file is too large to check.") }
        // Emails come in batches, between other checks: whatever is loaded that can check them is left loaded.
        return await withTypes(settings.types(for: caller, purpose: purpose), keepsMore: purpose == .phishing) { _ in
            let engines = Engines(scanner: scanner, engine: engine)
            let definitions: ScanReply = await withCheckedContinuation { done in
                engines.checkDefinitions(file, name: name) { done.resume(returning: $0) }
            }
            let rules: EngineScanReply = await withCheckedContinuation { done in
                engines.checkRules(file) { done.resume(returning: $0) }
            }
            var verdict = LinkVerdict(result: .clean, checked: 1)
            let kind = ScanRun.kind(of: file.fileDescriptor, path: name)
            guard let found = ScanRun.detection(definitions: definitions, rules: rules, kind: kind) else {
                if definitions.verdict == .failed || rules.error != nil {
                    return failed(definitions.error ?? rules.error ?? "The file couldn’t be checked.")
                }
                return verdict
            }
            let hash = await Task.detached { FileHash.of(descriptor: file.fileDescriptor) }.value
            if let hash, (try? store.isAllowed(hash: hash)) == true { return verdict }
            verdict.threats = [LinkChecks.threat(name: found.name, source: found.source, severity: found.severity,
                                                 system: found.system)]
            verdict.result = LinkChecks.result(of: verdict.threats)
            // It can be moved only if it's on disk where it says it is.
            if let hash, let path = Self.path(of: file), FileHash.of(path: path) == hash {
                remember(LinkFound(caller: caller, path: path, hash: hash, name: found.name, source: found.source,
                                   severity: found.severity, system: found.system), as: verdict.id)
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
        return await withTypes(settings.types(for: request.caller)) { engines in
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
            LinkChecks.threat(name: $0.name, source: $0.source, severity: $0.severity, system: $0.system, path: $0.path)
        }
        var verdict = LinkVerdict(result: LinkChecks.result(of: threats), threats: threats,
                                  checked: record.checked + record.unchanged)
        if threats.isEmpty, verdict.checked == 0 {
            verdict.result = .failed
            verdict.error = record.unreadable > 0 ? "HealthyPaws couldn’t read it."
                : "There was nothing there for HealthyPaws to check."
        }
        guard !findings.isEmpty else { return verdict }
        reload()
        remind(telling: false)
        let harmful = findings.threats
        guard let first = harmful.first(where: AutomaticMoves.isCertain) ?? harmful.first else {
            onNotice(.otherSystems(findings.count))
            return verdict
        }
        let reason = [Threats.summary(name: first.name, source: first.source), evidence].compactMap { $0 }
        onNotice(.attention(harmful, reason: reason.joined(separator: " ")))
        askGuardDogToWatch(harmful)
        return verdict
    }

    // MARK: Asking GuardDog

    /// A suspicion about a program is worth watching before anyone decides.
    func askGuardDogToWatch(_ findings: [Finding]) {
        let programs = Set(findings.filter { !AutomaticMoves.isCertain($0) }.map { $0.appPath ?? $0.path }
            .filter(LinkChecks.isProgram))
        guard !programs.isEmpty, consent(with: .guardDog).isOn == true else { return }
        let guardDog = guardDog
        Task { for path in programs { await guardDog.watch(path, until: Date() + 24 * 60 * 60) } }
    }

    func networkSummary(_ id: UUID) async -> NetworkSummary? {
        guard consent(with: .guardDog).isOn == true, let finding = try? store.findings(ids: [id]).first else { return nil }
        return await guardDog.networkSummary(finding.appPath ?? finding.path)
    }

    /// Has GuardDog deny these findings' programs every connection. Asked for by the person, and only then.
    func cutOff(_ ids: [UUID]) async -> String? {
        if let why = refusal(for: .guardDog) { return why }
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
        var status = IntegrationsStatus(guardDogInstalled: installed(PuggleLink.guardDogApp),
                                        pMailInstalled: installed(PuggleLink.pMailApp),
                                        guardDogAsked: saved.linkAsked?[LinkCaller.guardDog.rawValue],
                                        pMailAsked: saved.linkAsked?[LinkCaller.pMail.rawValue])
        status.guardDogLinked = await syncWithGuardDog(mayAsk: false)
        status.pMailLinked = pMailCanLink
        status.tidyPawsInstalled = installed(PuggleLink.tidyPawsApp)
        status.tidyPawsAsked = saved.linkAsked?[LinkCaller.tidyPaws.rawValue]
        return status
    }
}
