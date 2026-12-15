import AppKit
import HealthyPawsKit
import PawsWire

extension HelperCore {
    /// Does what the window or the panel asks.
    func handle(_ command: HelperCommand) async -> HelperReply {
        switch command {
        case .watch:
            refreshAccess()
            reload(counting: false)
            return HelperReply(snapshot: snapshot)
        case let .startScan(request):
            return HelperReply(error: startScan(request))
        case .pauseScan: pauseScan()
        case .resumeScan: resumeScan()
        case .stopScan: stopScan()
        case let .change(settings): change(settings)
        case .dogHouse:
            return HelperReply(dogHouse: (try? dogHouse.items()) ?? [])
        case .history:
            // Enough for the statistics to cover years of daily scans.
            return HelperReply(history: HistoryPage(scans: (try? store.scans(limit: 2000)) ?? [],
                                                    findings: (try? store.findings(limit: 2000)) ?? [],
                                                    allowed: (try? store.allowed()) ?? []))
        case let .moveToDogHouse(ids): return await HelperReply(error: moveToDogHouse(ids))
        case let .alwaysAllow(ids): return await HelperReply(error: alwaysAllow(ids))
        case .dismissResults:
            result = nil
            changed()
        case let .restore(items, alwaysAllow): return await HelperReply(error: restore(items, alwaysAllow: alwaysAllow))
        case let .delete(items): return await HelperReply(error: delete(items))
        case let .removeAllowed(ids):
            try? store.removeAllowed(ids: ids)
            reload()
        // Answered once the check is over: Update Now then goes on to HealthyPaws itself.
        case .updateDefinitions:
            await withCheckedContinuation { done in updateDefinitions { done.resume() } }
        case .macHealth: return HelperReply(health: healthReport)
        case let .removePermission(client, access):
            return await HelperReply(error: removePermission(access, from: client))
        case let .changeStartup(id, change): return await HelperReply(error: changeStartup(id, change))
        case .integrations: return await HelperReply(integrations: integrations())
        case let .setIntegration(partner, on): setIntegration(partner, on)
        case let .networkSummary(finding): return await HelperReply(network: networkSummary(finding))
        case let .cutOff(ids): return await HelperReply(error: cutOff(ids))
        case .checkHealth: checkHealth(apps: true)
        case .checkForUpdates: checkForAppUpdates()
        case .clearHistory:
            try? store.clearHistory()
            reload()
        case .quit:
            guard !isScanning else { return HelperReply(error: "Wait for the scan to finish, or stop it.") }
            // A moment later, so the answer gets back first.
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                NSApp.terminate(nil)
            }
        }
        return HelperReply()
    }

    private func moveToDogHouse(_ ids: [UUID]) async -> String? {
        guard let findings = try? store.findings(ids: ids) else { return "The records couldn’t be read." }
        let (store, dogHouse) = (store, dogHouse)
        // An administrator's password may be asked for, so this stays off the main thread.
        let problems = await Task.detached {
            var problems: [String] = []
            var moved: Set<String> = []
            for finding in findings where finding.state == .open {
                let target = finding.appPath ?? finding.path
                if !moved.contains(target) {
                    do {
                        try dogHouse.take(target, name: finding.name, source: finding.source)
                        moved.insert(target)
                    } catch {
                        problems.append(error.localizedDescription)
                        continue
                    }
                }
            }
            // Everything flagged inside an app goes with the app.
            for var finding in (try? store.openFindings()) ?? [] where moved.contains(finding.appPath ?? finding.path) {
                finding.state = .quarantined
                try? store.update(finding)
            }
            return problems
        }.value
        reload()
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    private func alwaysAllow(_ ids: [UUID]) async -> String? {
        guard let findings = try? store.findings(ids: ids) else { return "The records couldn’t be read." }
        let store = store
        let problems = await Task.detached {
            var problems: [String] = []
            for var finding in findings {
                guard let hash = FileHash.of(path: finding.path) else {
                    problems.append("\(finding.fileName) couldn’t be read.")
                    continue
                }
                try? store.allow(path: finding.path, hash: hash, name: finding.name, date: Date())
                finding.state = .allowed
                try? store.update(finding)
            }
            return problems
        }.value
        reload()
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    private func restore(_ items: [UUID], alwaysAllow: Bool) async -> String? {
        let (store, dogHouse) = (store, dogHouse)
        let problems = await Task.detached {
            var problems: [String] = []
            for id in items {
                do {
                    let restored = try dogHouse.restore(id)
                    // Taken out on purpose: automatic protection doesn't put it straight back.
                    if let hash = restored.hash { try? store.rememberRestored(hash: hash, date: Date()) }
                    if restored.item.isFolder {
                        try? store.rememberRestored(folder: restored.item.originalPath, date: Date())
                    }
                    let findings = ((try? store.findings(limit: 5000)) ?? []).filter {
                        $0.state == .quarantined && ($0.appPath ?? $0.path) == restored.item.originalPath
                    }
                    for var finding in findings {
                        finding.state = .restored
                        if let hash = FileHash.of(path: finding.path) {
                            try? store.rememberRestored(hash: hash, date: Date())
                            if alwaysAllow { try? store.allow(path: finding.path, hash: hash, name: finding.name, date: Date()) }
                        }
                        try? store.update(finding)
                    }
                } catch {
                    problems.append(error.localizedDescription)
                }
            }
            return problems
        }.value
        reload()
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    private func delete(_ items: [UUID]) async -> String? {
        let (store, dogHouse) = (store, dogHouse)
        let problems = await Task.detached {
            var problems: [String] = []
            for id in items {
                do {
                    let path = try dogHouse.items().first { $0.id == id }?.originalPath
                    try dogHouse.delete(id)
                    for var finding in (try? store.findings(limit: 5000)) ?? []
                    where finding.state == .quarantined && (finding.appPath ?? finding.path) == path {
                        finding.state = .deleted
                        try? store.update(finding)
                    }
                } catch {
                    problems.append(error.localizedDescription)
                }
            }
            return problems
        }.value
        reload()
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }
}
