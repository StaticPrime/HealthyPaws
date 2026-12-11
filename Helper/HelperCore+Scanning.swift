import AppKit
import HealthyPawsKit
import os
import PawsWire

extension HelperCore {
    /// Whether a scan is being got ready or running.
    var isScanning: Bool { scanTask != nil || run != nil }

    /// Whether a scan is getting on, as opposed to paused or being stopped.
    var isWorking: Bool { isScanning && progress?.pause == nil && progress?.stopping != true }

    /// HealthyPaws' app and its own folders: automatic protection and Quick Scan leave them be.
    var ownFolders: [String] {
        let definitions = PawsIdentifiers.definitionsFolder()?.deletingLastPathComponent().path
        return [HelperDelegate.app.path, folder.path, DogHouse.administratorFolder] + [definitions].compactMap { $0 }
    }

    /// Where the sandboxed services keep their own files, the scanner's unpacked archives among them.
    var serviceFolders: [String] {
        [PawsIdentifiers.scanner, PawsIdentifiers.engine, PawsIdentifiers.updater]
            .map { NSHomeDirectory() + "/Library/Containers/" + $0 }
    }

    /// What no scan reads: what was excluded, and HealthyPaws' own records, definitions, working files and Dog Houses.
    var excludedFromScans: [String] {
        let definitions = PawsIdentifiers.definitionsFolder()?.deletingLastPathComponent().path
        return settings.exclusions + serviceFolders + [folder.path, DogHouse.administratorFolder]
            + [definitions].compactMap { $0 }
    }

    /// Starts a scan. Returns why it can't, if it can't.
    func startScan(_ asked: ScanRequest) -> String? {
        var request = asked
        guard !isScanning else { return "A scan is running already." }
        if request.kind == .files && request.paths.isEmpty { return "Choose something to scan." }
        if request.kind == .profile {
            guard let profile = settings.profile(request.profile) else { return "That profile isn’t there any more." }
            if profile.target == .chosen && profile.paths.isEmpty { return "Choose something for “\(profile.name)” to scan." }
            request.name = profile.name
            request.deep = !profile.types.isEmpty
        }
        refreshAccess()
        refreshRules()
        closing?.cancel()
        result = nil
        preparing = request
        pausedEarly = false
        let id = UUID()
        var waiting = ScanProgress(id: id, kind: request.kind, deep: request.deep,
                                   steps: request.kind == .files ? [.definitions, .files] : [.definitions], startedAt: Date())
        waiting.name = request.name
        waiting.note = "Getting ready…"
        progress = waiting
        scanTask = Task { [weak self] in await self?.scan(request, id: id) }
        return nil
    }

    /// Whether this scan is still the one wanted: not stopped, and not followed by another.
    private func isCurrent(_ id: UUID) -> Bool { !Task.isCancelled && progress?.id == id }

    private func scan(_ request: ScanRequest, id: UUID) async {
        // Where to look is quick to work out, and shows every step from the start.
        let settings = settings
        let (surroundings, own, access) = (surroundings, ownFolders, hasFullDiskAccess)
        let reach = ScanPlan.reach(of: request, settings: settings)
        // Other systems' malware is looked for where files arrive, unless the whole Mac is asked for.
        let arrivals: ArrivalPlaces? = settings.looksOnlyAtArrivals(request)
            ? await Task.detached(priority: .utility) { Protector.arrivalPlaces(surroundings) }.value : nil
        let plan = await Task.detached(priority: .utility) {
            let whole = reach == .wholeMac || reach == .highRisk
            // The self-test's pretend Mac has no startup items or programs of its own, and only its own folder.
            let real = surroundings.confinedTo == nil
            func inside(_ path: String) -> Bool { surroundings.confinedTo.map { path.hasPrefix($0 + "/") } ?? true }
            var mac = ScanPlan.Mac(home: surroundings.home,
                                   startupItems: whole && real ? StartupItems.paths(home: surroundings.home) : [],
                                   runningPrograms: whole && real ? StartupItems.runningPrograms() : [],
                                   volumes: whole ? Volumes.attached().filter { inside($0.path) } : [])
            if reach == .highRisk {
                // Of the disks, a Quick Scan takes the disk images: a drive that's plugged in is for a System Scan.
                mac.volumes = mac.volumes.filter { Mounts.isDiskImage($0.path) }
                let filter = ProtectionFilter(Protector.filterSetup(surroundings, settings: settings, own: own,
                                                                    hasFullDiskAccess: access))
                mac.places = filter.scanPlaces().filter { inside($0.path) }
            }
            return ScanPlan.make(request, settings: settings, mac: mac)
        }.value
        guard isCurrent(id) else { return }
        progress?.steps = [.definitions] + plan.steps.map(\.step)

        if !saved.definitions.isReady {
            progress?.note = "Downloading the virus definitions…"
            await withCheckedContinuation { done in updateDefinitions { done.resume() } }
        }
        guard isCurrent(id) else { return }
        guard saved.definitions.versions != nil else {
            return endEarly(request, id: id, outcome: .failed,
                            message: "The virus definitions couldn’t be downloaded. \(saved.definitions.error ?? "")")
        }

        progress?.note = "Loading the definitions…"
        let types = settings.types(for: request)
        // Definitions automatic protection is checking with, or loading, aren't taken from under it.
        while [protector?.holds, loadingForProtection, linkHolds]
            .contains(where: { $0.map { !$0.isSubset(of: types) } == true }),
              isCurrent(id) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard isCurrent(id) else { return }
        let (loaded, problem) = await loadEngines(types)
        guard isCurrent(id) else { return }
        guard let loaded else { return endEarly(request, id: id, outcome: .failed, message: problem) }

        // What was chosen is counted as it's scanned; the whole Mac is judged by the last time.
        let counted: String? = switch reach {
        case .chosen: nil
        case .highRisk, .wholeMac: request.profile?.uuidString ?? request.kind.rawValue
        }
        let expected = counted.flatMap { saved.expectedFiles[$0] ?? (reach == .wholeMac ? MacState.filesOnStartupDisk() : nil) }
        var setup = ScanRun.Setup(request: request, plan: plan, types: Set(types),
                                  everyFileType: settings.scansEveryFileType, excluded: excludedFromScans,
                                  keys: loaded.keys, expectedFiles: expected)
        setup.id = id
        setup.browsers = protector?.browserFolders ?? []
        setup.otherSystemsIn = arrivals
        let store = store
        let new = ScanRun(setup: setup, checker: Engines(scanner: scanner, engine: engine), cache: cache,
                          isAllowed: { (try? store.isAllowed(hash: $0)) ?? false },
                          found: { [weak self] finding in
                              _ = try? store.record(finding)
                              Task { @MainActor in self?.reload(counting: false) }
                          })
        // The time the scan took counts from when it was asked for, loading the definitions included.
        let began = progress?.startedAt
        if pausedEarly { new.pause() }
        run = new
        preparing = nil
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Scanning for threats")
        let watching = Task { [weak self] in
            var held = Date.distantPast
            while !Task.isCancelled {
                if Date().timeIntervalSince(held) > 5 {
                    held = Date()
                    new.hold(MacState.reasonToWait())
                }
                self?.progress = new.progress
                // Each one redraws the window and the panel. This is as often as the counts can be followed.
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        let ended = await withCheckedContinuation { done in new.start { done.resume(returning: $0) } }
        watching.cancel()
        ProcessInfo.processInfo.endActivity(activity)
        if ended.record.outcome == .completed, let counted {
            saved.expectedFiles[counted] = ended.visited
            save()
        }
        var record = ended.record
        record.startedAt = began ?? record.startedAt
        finish(record)
    }

    private func endEarly(_ request: ScanRequest, id: UUID, outcome: ScanOutcome, message: String? = nil) {
        var record = ScanRecord(id: id, kind: request.kind, deep: request.deep, startedAt: progress?.startedAt ?? Date(),
                                finishedAt: Date(), outcome: outcome, message: message)
        record.name = request.name
        finish(record)
    }

    private func finish(_ record: ScanRecord) {
        // The scan is over before anything is told of it, or the paw would go on beating.
        run = nil
        scanTask = nil
        preparing = nil
        do {
            try store.save(record)
        } catch {
            log.error("Saving the scan failed: \(error.localizedDescription, privacy: .public)")
        }
        result = record
        progress = nil
        reload()
        // The paw's colour catches up at once.
        remind(telling: false)
        // Only what's still waiting: some may have been dealt with while the scan went on.
        let waiting = openFindings.filter { $0.scanID == record.id }
        if !waiting.threats.isEmpty {
            onNotice(.threats(waiting.threats.count))
        } else if !waiting.isEmpty {
            onNotice(.otherSystems(waiting.count))
        }
        protector?.scanEnded()
        unloadLater()
        // The health checks are part of every System Scan, and so of a Deep Scan.
        if record.outcome == .completed, [.system, .fullSystem].contains(record.kind) { checkHealth(apps: true) }
    }

    func pauseScan() {
        if let run {
            run.pause()
            progress = run.progress
        } else if isScanning {
            pausedEarly = true
            progress?.pause = .asked
        }
    }

    func resumeScan() {
        if let run {
            run.resume()
            progress = run.progress
        } else if isScanning {
            pausedEarly = false
            progress?.pause = nil
        }
    }

    func stopScan() {
        if let run {
            // The files being checked are finished first.
            run.stop()
            progress = run.progress
        } else if let request = preparing, let id = progress?.id {
            // Nothing has been checked: it ends here and now, whatever it was waiting for.
            scanTask?.cancel()
            scanTask = nil
            preparing = nil
            endEarly(request, id: id, outcome: .stopped)
        }
    }
}
